import { resolveSupervisorToken } from "@rakazo/core/node/secrets-guard";
import { beforeEach, expect, it, vi } from "vitest";

const mock = vi.hoisted(() => ({ inspect: vi.fn(), handle: vi.fn(), create: vi.fn() }));
vi.mock("dockerode", () => ({
  default: class {
    getContainer() {
      return mock;
    }
  },
}));
vi.mock("@rakazo/native-runtime", () => ({
  createComputerExecutionRuntime: mock.create.mockImplementation(() => ({
    handle: mock.handle,
    close: async () => {},
  })),
}));

import { supervisorApp } from "./index.js";
import { MAX_SUPERVISOR_REQUEST_BYTES } from "./request-limits.js";

beforeEach(() => {
  mock.inspect.mockReset().mockResolvedValue({
    HostConfig: {},
    State: { Running: true },
    Image: "image",
    Config: {
      User: "1000:1000",
      Env: ["HOME=/home/computer", "PRIVATE=excluded"],
      Labels: { "rakazo.managed": "true", "rakazo.botId": "home", "rakazo.spaceId": "space" },
    },
  });
  mock.handle.mockReset().mockResolvedValue({ id: "fixture", profiles: [] });
});

function headers(overrides: Record<string, string> = {}) {
  return {
    authorization: `Bearer ${resolveSupervisorToken(process.env)}`,
    "x-rakazo-bot-id": "home",
    "x-rakazo-space-id": "space",
    "x-execution-scope": Buffer.from(
      JSON.stringify({ spaceId: "space", userId: "owner", computerId: "computer" }),
    ).toString("base64url"),
    ...overrides,
  };
}

it.each<Record<string, string>>([
  { authorization: "Bearer invalid" },
  { origin: "https://example.test" },
  { "x-rakazo-bot-id": "another-home" },
  { "x-rakazo-space-id": "another-space" },
  { "x-execution-scope": "invalid" },
])("rejects an untrusted native request before invoking the runtime: %o", async (overrides) => {
  const response = await supervisorApp.request("/computers/container/execution/describe", {
    headers: headers(overrides),
  });
  expect(response.status).toBeGreaterThanOrEqual(400);
  expect(mock.handle).not.toHaveBeenCalled();
});

it("passes only the authenticated computer scope to the lazy runtime", async () => {
  const response = await supervisorApp.request("/computers/container/execution/describe", {
    headers: headers(),
  });
  expect(response.status).toBe(200);
  expect(response.headers.get("cache-control")).toBe("no-store");
  expect(mock.handle).toHaveBeenCalledWith(
    "describe",
    undefined,
    { spaceId: "space", userId: "owner", computerId: "computer" },
    expect.any(Function),
    undefined,
  );
  const computer = mock.handle.mock.calls[0]![3]();
  expect(computer.container).toBe(mock);
  expect(computer.homeKey).toBe("home");
  expect(computer.env).toEqual({
    HOME: "/home/computer",
    PATH: "/home/computer/.local/bin:/usr/local/bin:/usr/bin:/bin",
  });
  expect(mock.inspect).toHaveBeenCalledTimes(1);
  expect(mock.create).toHaveBeenCalledTimes(1);
});

it("rejects invalid methods, oversized frames and malformed bodies before dispatch", async () => {
  const method = await supervisorApp.request("/computers/container/execution/start", {
    headers: headers(),
  });
  expect(method.status).toBe(405);
  for (const [body, status] of [
    ["{", 409],
    [JSON.stringify({ value: "x".repeat(MAX_SUPERVISOR_REQUEST_BYTES) }), 413],
  ] as const) {
    const response = await supervisorApp.request("/computers/container/execution/start", {
      method: "POST",
      headers: headers(),
      body,
    });
    expect(response.status).toBe(status);
  }
  expect(mock.handle).not.toHaveBeenCalled();
});

it("passes a valid control request and service identity through the shared body limit", async () => {
  const response = await supervisorApp.request("/computers/container/execution/stop", {
    method: "POST",
    headers: headers({ "x-execution-service-id": "service" }),
    body: JSON.stringify({ runId: "run" }),
  });
  expect(response.status).toBe(200);
  expect(mock.handle).toHaveBeenCalledWith(
    "stop",
    { runId: "run" },
    expect.anything(),
    expect.any(Function),
    "service",
  );
});

it("sanitizes runtime errors without returning deployment or account details", async () => {
  mock.handle.mockRejectedValueOnce(new Error("fixture-sensitive-value"));
  const response = await supervisorApp.request("/computers/container/execution/describe", {
    headers: headers(),
  });
  expect(response.status).toBe(409);
  expect(await response.text()).not.toContain("fixture-sensitive-value");
});
