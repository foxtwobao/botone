import { createServer } from "node:http";
import type { AddressInfo } from "node:net";
import { createModelAccountClient, ModelAccountClientError } from "@rakazo/core";
import { afterAll, beforeAll, describe, expect, it } from "vitest";
import type { ModelAccountRequestInput } from "../entry/src/main/ets/features/models/account/model-account-protocol.ets";
import { resetModelsFixture } from "../scripts/model-fixture.mjs";
import {
  configureModelAccountFixture,
  handleModelAccountControl,
  handleModelAccountHttp,
  resetModelAccountFixture,
} from "../scripts/models/model-account-fixture.mjs";
import { protocol } from "./model-account-port-loader";

interface CapturedRequest {
  operation: string;
  method: string;
  path: string;
  query: string;
  body: unknown;
  raw: unknown;
  headers: Record<string, string>;
}

const me = {
  userId: "user-fake",
  needsModel: false,
  defaultProvider: null,
  defaultModel: null,
};
const server = createServer((req, res) => {
  let body = "";
  req.on("data", (chunk: Buffer) => {
    body += chunk.toString("utf8");
  });
  req.on("end", () => {
    if (handleModelAccountControl(req, res, body)) return;
    if (handleModelAccountHttp(req, res, body)) return;
    res.writeHead(404).end();
  });
});
let base = "";
const captured: CapturedRequest[] = [];

beforeAll(async () => {
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
});

afterAll(async () => {
  await new Promise<void>((resolve, reject) =>
    server.close((error) => (error ? reject(error) : resolve())),
  );
});

const recordingFetch: typeof fetch = async (input, init) => {
  const target = String(input);
  const headers = new Headers(init?.headers);
  headers.set("authorization", "Bearer fake-token");
  headers.set("origin", "rakazo://");
  headers.set("x-rakazo-space-id", "space-fake");
  const response = await fetch(target, { ...init, headers });
  const parsed = new URL(target);
  const raw = await response.clone().json();
  const sent: Record<string, string> = {};
  headers.forEach((value, key) => {
    sent[key] = value;
  });
  captured.push({
    operation: parsed.pathname.split("/").pop() ?? "",
    method: init?.method ?? "GET",
    path: parsed.pathname,
    query: parsed.search,
    body: typeof init?.body === "string" ? JSON.parse(init.body) : null,
    raw,
    headers: sent,
  });
  return response;
};

function client() {
  return createModelAccountClient(recordingFetch, `${base}/api/model-account`);
}

function reset() {
  captured.length = 0;
  resetModelsFixture(me);
  resetModelAccountFixture(me);
  configureModelAccountFixture({ enabled: true });
}

function assertRequest(operation: string, input: ModelAccountRequestInput = {}, offset = 1) {
  const actual = captured.at(-offset);
  expect(actual, `missing ${operation} request`).toBeDefined();
  const expected = protocol.buildModelAccountRequest(operation, input);
  expect(expected).not.toBeNull();
  expect({
    operation: actual!.operation,
    method: actual!.method,
    path: actual!.path,
    query: actual!.query,
    body: actual!.body,
  }).toEqual({
    operation,
    method: expected!.method,
    path: `${base}/api/model-account/${expected!.path}`.replace(base, ""),
    query: "",
    body: expected!.body ?? null,
  });
  expect(actual!.headers.authorization).toBe("Bearer fake-token");
  expect(actual!.headers.origin).toBe("rakazo://");
  expect(actual!.headers["x-rakazo-space-id"]).toBe("space-fake");
}

describe("Harmony model-account protocol", () => {
  it("runs the real core client against the fixture and matches every request and parsed response", async () => {
    reset();
    const api = client();

    const config = await api.config();
    assertRequest("config");
    expect(
      protocol.parseModelAccountConfig(captured.at(-1)!.raw as Record<string, unknown>),
    ).toEqual(config);

    const disconnected = await api.status();
    assertRequest("status");
    expect(
      protocol.parseModelAccountStatus(captured.at(-1)!.raw as Record<string, unknown>),
    ).toEqual(disconnected);
    expect(disconnected.connected).toBe(false);

    const authorization = await api.connect();
    assertRequest("connect");
    expect(
      protocol.parseModelAccountConnect(
        captured.at(-1)!.raw as Record<string, unknown>,
        "127.0.0.1",
      ),
    ).toEqual(authorization);
    expect(authorization.url).toContain("/__modelAccountAuthorize");

    configureModelAccountFixture({ action: "completeAuthorization" });
    const connected = await api.status();
    assertRequest("status");
    expect(
      protocol.parseModelAccountStatus(captured.at(-1)!.raw as Record<string, unknown>),
    ).toEqual(connected);
    expect(connected.credentialId).toBe("external-fake-account");

    const balance = await api.balance();
    assertRequest("balance");
    expect(
      protocol.parseModelAccountBalance(captured.at(-1)!.raw as Record<string, unknown>),
    ).toEqual(balance);

    await api.settings("responses");
    assertRequest("settings", { apiProtocol: "responses" });
    expect(captured.at(-1)!.headers["content-type"]).toBe("application/json");

    await api.refreshModels();
    assertRequest("models");
    expect(captured.at(-1)!.body).toBeNull();

    const limits = { contextWindow: 65_536, maxTokens: 4096, thinkingLevel: "high" as const };
    await api.saveLimits("external-fake-account", "managed-a", limits);
    assertRequest("settings", {
      credentialId: "external-fake-account",
      modelId: "managed-a",
      limits,
    });

    const revoked = await api.revoke();
    assertRequest("revoke");
    expect({
      connected: protocol.parseModelAccountRevocation(
        captured.at(-1)!.raw as Record<string, unknown>,
      ),
    }).toEqual(revoked);
    expect(revoked.connected).toBe(false);
  });

  it("matches status's recover-then-read sequence and its authorization-required recovery", async () => {
    reset();
    configureModelAccountFixture({ recovery: "authorization_unknown", recoverSucceeds: true });
    const recovered = await client().status();
    expect(recovered.connected).toBe(true);
    expect(captured.map((entry) => entry.operation)).toEqual(["status", "recover", "status"]);
    assertRequest("status", {}, 3);
    assertRequest("recover", {}, 2);
    assertRequest("status", {}, 1);

    reset();
    configureModelAccountFixture({ recovery: "authorization_unknown", recoverSucceeds: false });
    const required = await client().status();
    expect(required.recovery).toBe("authorization_required");
    expect(captured.map((entry) => entry.operation)).toEqual(["status", "recover"]);
  });

  it("maps the backend error envelope to the same public error code", async () => {
    reset();
    configureModelAccountFixture({ failNext: { status: "forbidden" } });
    const failure = await client()
      .status()
      .catch((error: unknown) => error);
    expect(failure).toBeInstanceOf(ModelAccountClientError);
    expect((failure as ModelAccountClientError).code).toBe("forbidden");
    expect(protocol.modelAccountErrorCode(captured.at(-1)!.raw as Record<string, unknown>)).toBe(
      "forbidden",
    );
  });

  it("accepts the ordinary disabled deployment without inventing hosted fields", async () => {
    resetModelsFixture(me);
    resetModelAccountFixture(me);
    const config = await client().config();
    expect(config).toEqual({ enabled: false });
    expect(
      protocol.parseModelAccountConfig(captured.at(-1)!.raw as Record<string, unknown>),
    ).toEqual(config);
    assertRequest("config");
  });
});
