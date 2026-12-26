import { ActionApprovalRuleSchema, BotMcpServerSchema, McpServerSchema } from "@rakazo/contracts";
import { beforeEach, describe, expect, it } from "vitest";
import {
  handleApprovalsControl,
  handleApprovalsPage,
  handleApprovalsRpc,
  resetApprovalsFixture,
} from "../scripts/approvals/fixture.mjs";

beforeEach(() => resetApprovalsFixture());

function invoke(
  url: string,
  input: Record<string, unknown>,
  headers: Record<string, unknown> = {},
): { status: number; body: string; handled: boolean } {
  const result = { status: 0, body: "", handled: false };
  const req = { url, headers: { authorization: "Bearer fake-token", ...headers } };
  const res = {
    writeHead(status: number): void {
      result.status = status;
    },
    end(body: string): void {
      result.body = body;
    },
  };
  result.handled = handleApprovalsRpc(req, res, JSON.stringify({ json: input }));
  return result;
}

function control(input: Record<string, unknown>): void {
  const res = { writeHead(): void {}, end(): void {} };
  expect(handleApprovalsControl({ url: "/__approvalControl" }, res, JSON.stringify(input))).toBe(
    true,
  );
}

describe("Harmony approval fixture validation", () => {
  it("rejects missing scopes, invalid effects and free-form category creation", () => {
    expect(invoke("/rpc/approvalRules/list", {}).status).toBe(400);
    expect(invoke("/rpc/autoReview/set", { scope: "account", mode: "occasionally" }).status).toBe(
      400,
    );
    expect(
      invoke("/rpc/approvalRules/set", {
        scope: "account",
        effect: "sometimes",
        matchKind: "tool",
        matchValue: "shell",
      }).status,
    ).toBe(400);
    expect(
      invoke("/rpc/approvalRules/set", {
        scope: "account",
        effect: "require_approval",
        matchKind: "category",
        matchValue: "anything",
      }).status,
    ).toBe(400);
  });

  it("returns contract-valid rules and records a structured Always ask creation", () => {
    const response = invoke("/rpc/approvalRules/set", {
      scope: "space",
      effect: "require_approval",
      matchKind: "tool",
      matchValue: " write_file ",
    });
    expect(response.status).toBe(200);
    expect(response.handled).toBe(true);
    const saved = JSON.parse(response.body).json;
    expect(ActionApprovalRuleSchema.safeParse(saved).success).toBe(true);
    expect(saved).toMatchObject({
      effect: "require_approval",
      matchKind: "tool",
      matchValue: "write_file",
    });
    expect(invoke("/rpc/approvalRules/remove", { scope: "space", id: saved.id }).status).toBe(200);
  });

  it("validates MCP card decisions and returns a contract-valid assignment", () => {
    expect(invoke("/rpc/mcp/assignments/approve", { serverId: "server-1" }).status).toBe(400);
    expect(invoke("/rpc/mcp/assignments/dismiss", { botId: "bot-1", serverId: 7 }).status).toBe(
      400,
    );
    const response = invoke("/rpc/mcp/assignments/approve", {
      botId: "bot-1",
      serverId: "server-1",
      threadId: "thread-1",
      messageId: "message-1",
    });
    expect(response.status).toBe(200);
    expect(BotMcpServerSchema.safeParse(JSON.parse(response.body).json).success).toBe(true);
  });

  it("requires the OAuth state to match the session", () => {
    expect(
      invoke("/rpc/mcp/oauth/complete", {
        sessionId: "session-1",
        code: "fake-code",
        state: "other-state",
      }).status,
    ).toBe(400);
    expect(
      invoke("/rpc/mcp/oauth/complete", {
        sessionId: "session-1",
        code: "fake-code",
        state: "session-1",
      }).status,
    ).toBe(200);
  });

  it("validates OAuth context and returns a real local authorization page", () => {
    control({ oauthMode: "required" });
    const card = { botId: "bot-1", threadId: "thread-1", messageId: "message-1" };
    const input = {
      serverId: "server-1",
      client: "mobile",
      botId: "bot-1",
      expectedEndpoint: "https://example.com/mcp",
      card,
    };
    expect(invoke("/rpc/mcp/oauth/begin", { ...input, expectedEndpoint: "bad" }).status).toBe(400);
    expect(
      invoke("/rpc/mcp/oauth/begin", { ...input, card: { ...card, botId: "other" } }).status,
    ).toBe(400);
    expect(
      invoke("/rpc/mcp/oauth/begin", input, { "x-rakazo-space-id": ["space-1", "space-2"] }).status,
    ).toBe(400);
    const response = invoke("/rpc/mcp/oauth/begin", input, { "x-rakazo-space-id": "space-fake" });
    expect(response.status).toBe(200);
    const started = JSON.parse(response.body).json;
    expect(started.status).toBe("authorization_required");
    expect(new URL(started.authorizationUrl).pathname).toBe("/fake-mcp-oauth");
    expect(started.sessionId).toBeTruthy();

    let html = "";
    const res = {
      writeHead(): void {},
      end(body: string): void {
        html = body;
      },
    };
    expect(
      handleApprovalsPage(
        { url: new URL(started.authorizationUrl).pathname + `?session=${started.sessionId}` },
        res,
      ),
    ).toBe(true);
    expect(html).toContain(`rakazo://mcp-oauth?code=fake-code&state=${started.sessionId}`);
  });

  it("serves contract-valid client setup and saves a client before retrying", () => {
    control({ oauthMode: "client_required" });
    const begin = invoke("/rpc/mcp/oauth/begin", { serverId: "server-1", client: "mobile" });
    expect(begin.status).toBe(400);
    expect(begin.body).toContain("MCP_OAUTH_CLIENT_REQUIRED");
    const listed = invoke("/rpc/mcp/servers/list", {});
    const server = JSON.parse(listed.body).json[0];
    expect(McpServerSchema.safeParse(server).success).toBe(true);
    const update = invoke("/rpc/mcp/servers/update", {
      id: server.id,
      expectedRevision: server.revision,
      config: {
        slug: server.slug,
        name: server.name,
        description: server.description,
        enabled: server.enabled,
        verbatimResults: server.verbatimResults,
        transport: server.transport,
        endpoint: server.endpoint,
        headers: {},
        oauthClient: { clientId: "client-1", scope: "read", authorizationParams: "prompt=consent" },
      },
    });
    expect(update.status).toBe(200);
    const saved = JSON.parse(update.body).json;
    expect(McpServerSchema.safeParse(saved).success).toBe(true);
    expect(saved.oauthClientId).toBe("client-1");
    expect(saved.revision).toBe(2);
    expect(
      invoke("/rpc/mcp/oauth/begin", { serverId: "server-1", client: "mobile" }).body,
    ).toContain("authorization_required");
  });
});
