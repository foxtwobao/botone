import { ActionApprovalRuleSchema, BotMcpServerSchema } from "@rakazo/contracts";
import { beforeEach, describe, expect, it } from "vitest";
import { handleApprovalsRpc, resetApprovalsFixture } from "../scripts/approvals/fixture.mjs";

beforeEach(() => resetApprovalsFixture());

function invoke(
  url: string,
  input: Record<string, unknown>,
): { status: number; body: string; handled: boolean } {
  const result = { status: 0, body: "", handled: false };
  const req = { url, headers: { authorization: "Bearer fake-token" } };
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
});
