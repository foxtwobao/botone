import { appContract } from "@rakazo/contracts/app-contract";
import { beforeEach, describe, expect, it } from "vitest";
import { handleApprovalsRpc, resetApprovalsFixture } from "../scripts/approvals/fixture.mjs";
import {
  handleIntegrationsControl,
  handleIntegrationsPage,
  handleIntegrationsRpc,
  resetIntegrationsFixture,
} from "../scripts/integrations/fixture.mjs";

beforeEach(() => {
  resetApprovalsFixture();
  resetIntegrationsFixture();
});

function output(group: string, method: string) {
  const value = group
    .split(".")
    .reduce<Record<string, unknown>>(
      (current, key) => current[key] as Record<string, unknown>,
      appContract as unknown as Record<string, unknown>,
    );
  return (
    value[method] as {
      "~orpc": { outputSchema: { safeParse: (input: unknown) => { success: boolean } } };
    }
  )["~orpc"].outputSchema;
}

function invoke(
  url: string,
  input: Record<string, unknown>,
  token: string | null = "fake-token",
): { status: number; body: string; handled: boolean } {
  const result = { status: 0, body: "", handled: false };
  const req = { url, headers: token === null ? {} : { authorization: `Bearer ${token}` } };
  const res = {
    writeHead(status: number): void {
      result.status = status;
    },
    end(body: string): void {
      result.body = body;
    },
  };
  result.handled = handleIntegrationsRpc(req, res, JSON.stringify({ json: input }));
  if (!result.handled)
    result.handled = handleApprovalsRpc(req, res, JSON.stringify({ json: input }));
  return result;
}

function control(input: Record<string, unknown>): void {
  const res = { writeHead(): void {}, end(): void {} };
  expect(
    handleIntegrationsControl({ url: "/__integrationControl" }, res, JSON.stringify(input)),
  ).toBe(true);
}

function page(url: string): { status: number; body: string } {
  const result = { status: 0, body: "" };
  const res = {
    writeHead(status: number): void {
      result.status = status;
    },
    end(body: string): void {
      result.body = body;
    },
  };
  expect(handleIntegrationsPage({ url, headers: { host: "127.0.0.1:8787" } }, res)).toBe(true);
  return result;
}

describe("Harmony integration fixture validation", () => {
  it("serves contract-valid catalogs and completes only a server-authorized managed callback", () => {
    const catalog = invoke("/rpc/connections/catalog", {});
    expect(output("connections", "catalog").safeParse(JSON.parse(catalog.body).json).success).toBe(
      true,
    );
    const connections = invoke("/rpc/connections/list", {});
    expect(output("connections", "list").safeParse(JSON.parse(connections.body).json).success).toBe(
      true,
    );
    const presets = invoke("/rpc/capabilities/sourcePresets", {});
    expect(
      output("capabilities", "sourcePresets").safeParse(JSON.parse(presets.body).json).success,
    ).toBe(true);
    expect(invoke("/rpc/connections/list", {}, null).status).toBe(401);
    expect(invoke("/rpc/connections/begin", { provider: "gmail", displayName: "" }).status).toBe(
      400,
    );

    const started = invoke("/rpc/connections/begin", {
      connectorId: "connector-managed",
      provider: "gmail",
      displayName: "Gmail",
    });
    expect(started.status).toBe(200);
    const begin = JSON.parse(started.body).json;
    expect(output("connections", "begin").safeParse(begin).success).toBe(true);
    const id = begin.connectionId;
    const callback = new URL(begin.authorizationUrl);
    const provider = page(`${callback.pathname}${callback.search}`);
    const target = provider.body.match(/location\.replace\("([^"]+)"\)/)?.[1];
    expect(target).toBeTruthy();
    const callbackUrl = new URL(target!);
    expect(page(`${callbackUrl.pathname}${callbackUrl.search}`).status).toBe(200);
    control({ holdNextCompletion: true });
    expect(
      JSON.parse(invoke("/rpc/connections/complete", { connectionId: id }).body).json.status,
    ).toBe("pending");
    const completed = invoke("/rpc/connections/complete", { connectionId: id });
    expect(JSON.parse(completed.body).json.status).toBe("connected");
    expect(
      output("connections", "complete").safeParse(JSON.parse(completed.body).json).success,
    ).toBe(true);

    control({ oauthOutcome: "bad_state" });
    const rejected = invoke("/rpc/connections/begin", {
      connectorId: "connector-managed",
      provider: "gmail",
      displayName: "Gmail 2",
    });
    const rejectedBegin = JSON.parse(rejected.body).json;
    const rejectedProvider = page(
      new URL(rejectedBegin.authorizationUrl).pathname +
        new URL(rejectedBegin.authorizationUrl).search,
    );
    const rejectedTarget = rejectedProvider.body.match(/location\.replace\("([^"]+)"\)/)?.[1] ?? "";
    const rejectedUrl = new URL(rejectedTarget);
    expect(page(`${rejectedUrl.pathname}${rejectedUrl.search}`).status).toBe(400);
    expect(
      JSON.parse(
        invoke("/rpc/connections/complete", { connectionId: rejectedBegin.connectionId }).body,
      ).json.status,
    ).toBe("pending");
  });

  it("validates revision-pinned MCP writes and keeps no-auth device polling contract-valid", () => {
    const listed = invoke("/rpc/mcp/servers/list", {});
    const server = JSON.parse(listed.body).json.find(
      (row: { id: string }) => row.id === "server-org",
    );
    expect(output("mcp.servers", "list").safeParse(JSON.parse(listed.body).json).success).toBe(
      true,
    );
    const config = {
      slug: server.slug,
      name: "Research Team",
      description: server.description,
      enabled: true,
      verbatimResults: true,
      transport: server.transport,
      endpoint: server.endpoint,
      headers: {},
    };
    expect(
      invoke("/rpc/mcp/servers/update", { id: server.id, expectedRevision: 99, config }).status,
    ).toBe(400);
    const updated = invoke("/rpc/mcp/servers/update", {
      id: server.id,
      expectedRevision: server.revision,
      config,
    });
    expect(updated.status).toBe(200);
    expect(output("mcp.servers", "update").safeParse(JSON.parse(updated.body).json).success).toBe(
      true,
    );
    expect(JSON.parse(updated.body).json.revision).toBe(server.revision + 1);
    expect(
      invoke("/rpc/mcp/servers/organizationTools", {
        id: server.id,
        expectedRevision: server.revision,
        tools: null,
      }).status,
    ).toBe(400);
    expect(
      invoke("/rpc/mcp/servers/organizationTools", {
        id: server.id,
        expectedRevision: server.revision + 1,
        tools: null,
      }).status,
    ).toBe(200);

    const begin = invoke("/rpc/capabilities/deviceFlow/begin", { presetId: "fixture-device" });
    const session = JSON.parse(begin.body).json;
    expect(output("capabilities.deviceFlow", "begin").safeParse(session).success).toBe(true);
    const pending = invoke("/rpc/capabilities/deviceFlow/poll", {
      sessionToken: session.sessionToken,
    });
    expect(
      output("capabilities.deviceFlow", "poll").safeParse(JSON.parse(pending.body).json).success,
    ).toBe(true);
    const connected = invoke("/rpc/capabilities/deviceFlow/poll", {
      sessionToken: session.sessionToken,
    });
    expect(JSON.parse(connected.body).json.status).toBe("connected");
    expect(
      output("capabilities.deviceFlow", "poll").safeParse(JSON.parse(connected.body).json).success,
    ).toBe(true);
  });

  it("rejects malformed custom sources and returns contract-valid installs and availability", () => {
    expect(
      invoke("/rpc/capabilities/install", { kind: "api", name: "Bad", source: "not a URL" }).status,
    ).toBe(400);
    const installed = invoke("/rpc/capabilities/install", {
      kind: "graphql",
      name: "Team GraphQL",
      source: "https://example.com/graphql",
      credential: "fake-secret",
      config: { auth: { type: "bearer" } },
    });
    expect(installed.status).toBe(200);
    expect(
      output("capabilities", "install").safeParse(JSON.parse(installed.body).json).success,
    ).toBe(true);
    const id = JSON.parse(installed.body).json.id;
    const availability = invoke("/rpc/availability/set", {
      kind: "install",
      id,
      allSpaces: false,
      spaceIds: ["space-fake"],
    });
    expect(availability.status).toBe(200);
    expect(
      output("availability", "set").safeParse(JSON.parse(availability.body).json).success,
    ).toBe(true);
    expect(invoke("/rpc/capabilities/remove", { id: "missing" }).status).toBe(400);
    expect(invoke("/rpc/capabilities/remove", { id }).status).toBe(200);
  });
});
