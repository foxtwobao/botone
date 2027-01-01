import { createServer } from "node:http";
import type { AddressInfo } from "node:net";
import { appContract } from "@rakazo/contracts/app-contract";
import { afterAll, beforeAll, describe, expect, it } from "vitest";
import type { z } from "zod";
import { seededBot } from "../scripts/bots/fixture.mjs";
import {
  configureComputer,
  handleComputerHttp,
  handleComputerRpc,
  resetComputersFixture,
} from "../scripts/computers/fixture.mjs";
import { rules } from "./computer-port-loader";

interface ContractProcedure {
  "~orpc": {
    inputSchema?: z.ZodType;
    outputSchema?: z.ZodType;
  };
}

function procedure(path: string): ContractProcedure {
  const value: unknown = path.split(".").reduce<unknown>((current, key) => {
    if (!current || typeof current !== "object") return undefined;
    return (current as Record<string, unknown>)[key];
  }, appContract);
  expect(value, `missing appContract.${path}`).toBeDefined();
  return value as ContractProcedure;
}

const paths = [
  "computer.status",
  "computer.boot",
  "computer.keepAwake",
  "computer.takeover",
  "computer.release",
  "computer.screenUrl",
  "computer.preview",
  "computer.heartbeat",
  "computer.dismissDiskWarning",
  "bots.setComputer",
] as const;

const bots = [seededBot("bot-1", "Alpha")];
resetComputersFixture(bots);
const server = createServer((req, res) => {
  let body = "";
  req.on("data", (chunk: Buffer) => {
    body += chunk.toString("utf8");
  });
  req.on("end", () => {
    if (handleComputerHttp(req, res, body)) return;
    if (handleComputerRpc(req, res, body, () => undefined)) return;
    res.writeHead(404).end();
  });
});
let base = "";

beforeAll(async () => {
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
});

afterAll(async () => {
  await new Promise<void>((resolve, reject) =>
    server.close((error) => (error ? reject(error) : resolve())),
  );
});

async function call(path: string, input: Record<string, unknown>): Promise<unknown> {
  expect(procedure(path)["~orpc"].inputSchema?.safeParse(input).success, path).toBe(true);
  const response = await fetch(`${base}/rpc/${path.replace(".", "/")}`, {
    method: "POST",
    headers: { "content-type": "application/json", authorization: "Bearer fake-token" },
    body: JSON.stringify({ json: input }),
  });
  expect(response.status, path).toBe(200);
  const envelope = (await response.json()) as { json: unknown };
  const output = procedure(path)["~orpc"].outputSchema;
  expect(output, path).toBeDefined();
  return output!.parse(envelope.json);
}

describe("Harmony computer contract", () => {
  it("verifies every procedure and every shared payload builder against appContract", () => {
    for (const path of paths) {
      expect(procedure(path)["~orpc"].inputSchema, path).toBeDefined();
      expect(procedure(path)["~orpc"].outputSchema, path).toBeDefined();
    }
    expect(
      procedure("computer.keepAwake")["~orpc"].inputSchema?.safeParse(
        rules.computerKeepAwakeBody("bot-1", "computer-1", 4),
      ).success,
    ).toBe(true);
    expect(
      procedure("computer.keepAwake")["~orpc"].inputSchema?.safeParse(
        rules.computerKeepAwakeBody("bot-1", "computer-1", 2),
      ).success,
    ).toBe(false);
    expect(
      procedure("computer.heartbeat")["~orpc"].inputSchema?.safeParse(
        rules.computerHeartbeatBody("bot-1", "lease-1", true),
      ).success,
    ).toBe(true);
    expect(
      procedure("computer.release")["~orpc"].inputSchema?.safeParse(
        rules.computerReleaseBody("bot-1", "done", "run-1", "lease-1"),
      ).success,
    ).toBe(true);
    expect(
      procedure("computer.preview")["~orpc"].inputSchema?.safeParse(
        rules.computerPreviewBody("bot-1", "run-1"),
      ).success,
    ).toBe(true);
    expect(
      procedure("threads.send")["~orpc"].inputSchema?.safeParse(
        rules.computerCleanupBody(
          "bot-1",
          "Your computer's disk is nearly full. Free up space by removing build output and caches you no longer need.",
        ),
      ).success,
    ).toBe(true);
    expect(
      procedure("bots.setComputer")["~orpc"].inputSchema?.safeParse(
        rules.computerModeBody("bot-1", "dedicated"),
      ).success,
    ).toBe(true);
    expect(
      procedure("bots.setComputer")["~orpc"].inputSchema?.safeParse(
        rules.computerModeBody("bot-1", "invalid"),
      ).success,
    ).toBe(false);
  });

  it("feeds real schema-parsed fixture responses to every Harmony decoder", async () => {
    resetComputersFixture(bots);
    const initial = await call("computer.status", rules.computerTargetBody("bot-1"));
    expect(rules.decodeComputerStatus(initial as object)?.state).toBe("running");
    expect(rules.decodeComputerStatus(initial as object)?.awakeUntil).toBeNull();
    const booted = await call("computer.boot", rules.computerTargetBody("bot-1"));
    expect(rules.decodeComputerStatus(booted as object)?.state).toBe("running");
    const keptAwake = await call(
      "computer.keepAwake",
      rules.computerKeepAwakeBody("bot-1", "computer-bot-1", 4),
    );
    expect(rules.decodeComputerStatus(keptAwake as object)?.awakeUntil).toEqual(expect.any(String));
    const automaticSleep = await call(
      "computer.keepAwake",
      rules.computerKeepAwakeBody("bot-1", "computer-bot-1", 0),
    );
    expect(rules.decodeComputerStatus(automaticSleep as object)?.awakeUntil).toBeNull();

    const screen = await call("computer.screenUrl", rules.computerTargetBody("bot-1"));
    const decodedScreen = rules.decodeComputerScreen(screen as object);
    expect(decodedScreen?.url).toContain("/__computerScreen");
    expect(decodedScreen?.url).toContain("view_only=true");

    const lease = await call("computer.takeover", rules.computerTargetBody("bot-1"));
    expect(rules.decodeComputerLease(lease as object)?.leaseId).toBe("lease-bot-1-1");
    const controlled = rules.decodeComputerStatus(
      (await call("computer.status", rules.computerTargetBody("bot-1"))) as object,
    );
    expect(controlled?.controlLeaseId).toBe("lease-bot-1-1");
    expect(rules.computerHasControl(controlled, "bot-1")).toBe(true);

    const preview = rules.decodeComputerPreview(
      (await call("computer.preview", rules.computerPreviewBody("bot-1", "run-1"))) as object,
    );
    expect(preview?.image).toMatch(/^data:image\/png;base64,/);
    await call("computer.heartbeat", rules.computerHeartbeatBody("bot-1", "lease-bot-1-1", true));
    expect(
      await call("computer.release", rules.computerReleaseBody("bot-1", "done", "run-1")),
    ).toEqual({ ok: true });

    configureComputer({ botId: "bot-1", diskFullPercent: 90 });
    const warning = rules.decodeComputerStatus(
      (await call("computer.status", rules.computerTargetBody("bot-1"))) as object,
    );
    expect(warning?.diskFullPercent).toBe(90);
    await call("computer.dismissDiskWarning", rules.computerTargetBody("bot-1"));
    expect(
      rules.decodeComputerStatus(
        (await call("computer.status", rules.computerTargetBody("bot-1"))) as object,
      )?.diskFullPercent,
    ).toBeUndefined();

    await call("bots.setComputer", rules.computerModeBody("bot-1", "dedicated"));
    const switched = rules.decodeComputerStatus(
      (await call("computer.status", rules.computerTargetBody("bot-1"))) as object,
    );
    expect(switched?.mode).toBe("dedicated");
    expect(switched?.state).toBe("stopped");
    expect(rules.computerProfileState(switched)).toBe("");
    configureComputer({ botId: "bot-1", state: "error" });
    const broken = rules.decodeComputerStatus(
      (await call("computer.status", rules.computerTargetBody("bot-1"))) as object,
    );
    expect(rules.computerProfileState(broken)).toBe("Error");
  });

  it("serves a real ArkWeb desktop and records its keyboard bridge commands", async () => {
    resetComputersFixture(bots);
    const screen = rules.decodeComputerScreen(
      (await call("computer.screenUrl", rules.computerTargetBody("bot-1"))) as object,
    );
    const page = await fetch(screen!.url!);
    expect(page.status).toBe(200);
    expect(await page.text()).toContain("FAKE REMOTE DESKTOP");
    const command = { type: "key", name: "Escape" };
    const response = await fetch(`${base}/__computerKeys`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ botId: "bot-1", command }),
    });
    expect(response.status).toBe(200);
    const state = (await (await fetch(`${base}/__computerState`)).json()) as {
      writes: { procedure: string; input: unknown }[];
    };
    expect(state.writes.at(-1)).toEqual({
      procedure: "screen.keyboard",
      input: { botId: "bot-1", command },
    });
  });
});
