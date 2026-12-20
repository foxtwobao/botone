import { createServer } from "node:http";
import { createAdapterContext } from "@rakazo/adapter-kit";
import { ResponseBodyTooLargeError } from "@rakazo/core";
import { startRequest } from "@rakazo/native-runtime/testing";
import { expect, it } from "vitest";
import { DockerSandboxProvider } from "../providers/computer/docker/docker-sandbox.js";

async function executionClient(port: number) {
  const provider = new DockerSandboxProvider(`http://127.0.0.1:${port}`, "fixture-provider-token");
  const client = await provider.execution(
    { kind: "docker", id: "computer", providerRef: "container", botId: "home" },
    createAdapterContext({ spaceId: "fixture-space", userId: "owner" }, "", "test"),
  );
  if (!client) throw new Error("missing_docker_execution");
  return client;
}

it("uses the existing provider path, credentials and scope, and binds the discovered service identity", async () => {
  const identity = "00000000-0000-4000-8000-000000000001";
  const calls: string[] = [];
  const server = createServer(async (req, res) => {
    calls.push(req.url!);
    expect(req.headers.authorization).toBe("Bearer fixture-provider-token");
    expect(req.headers["x-rakazo-space-id"]).toBe("fixture-space");
    expect(req.headers["x-rakazo-bot-id"]).toBe("home");
    expect(req.headers["x-execution-scope"]).toBe(
      Buffer.from(
        JSON.stringify({
          spaceId: "fixture-space",
          userId: "owner",
          computerId: "computer",
        }),
      ).toString("base64url"),
    );
    if (req.url?.endsWith("/describe")) res.end(JSON.stringify({ id: identity, profiles: [] }));
    else {
      expect(req.headers["x-execution-service-id"]).toBe(identity);
      res.end(
        JSON.stringify({
          generation: identity,
          state: "running",
          capabilities: {
            images: false,
            resume: true,
            steer: false,
            permissions: true,
            questions: true,
            tools: false,
          },
          frames: [],
          nextSequence: 0,
        }),
      );
    }
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  try {
    const address = server.address();
    if (!address || typeof address === "string") throw new Error("test_server");
    const client = await executionClient(address.port);
    expect((await client.describe()).id).toBe(identity);
    expect((await client.start(startRequest())).state).toBe("running");
    expect(calls).toEqual([
      "/computers/container/execution/describe",
      "/computers/container/execution/start",
    ]);
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
});

it("rejects redirects, oversized responses and cancellation on the trusted provider route", async () => {
  let mode: "redirect" | "large" = "redirect";
  const calls: string[] = [];
  const server = createServer((req, res) => {
    calls.push(req.url!);
    if (mode === "redirect") res.writeHead(302, { location: "/unexpected" }).end();
    else res.end("x".repeat(5 * 1024 * 1024 + 1));
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  try {
    const address = server.address();
    if (!address || typeof address === "string") throw new Error("test_server");
    const client = await executionClient(address.port);
    await expect(client.describe()).rejects.toThrow();
    expect(calls).toEqual(["/computers/container/execution/describe"]);
    mode = "large";
    await expect(client.describe()).rejects.toThrow(ResponseBodyTooLargeError);
    const abort = new AbortController();
    abort.abort(new Error("fixture-cancelled"));
    await expect(client.describe(abort.signal)).rejects.toThrow("fixture-cancelled");
    expect(calls).toHaveLength(2);
  } finally {
    server.closeAllConnections();
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
});
