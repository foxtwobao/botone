import { MemoryDocumentSchema } from "@rakazo/contracts";
import { appContract } from "@rakazo/contracts/app-contract";
import { beforeEach, describe, expect, it } from "vitest";
import {
  handleBotsHttp,
  handleBotsRpc,
  resetBotsFixture,
  seededBot,
} from "../scripts/bots/fixture.mjs";

function output(path: string) {
  const procedure = path
    .split(".")
    .reduce<Record<string, unknown>>(
      (current, key) => current[key] as Record<string, unknown>,
      appContract as unknown as Record<string, unknown>,
    );
  return (
    procedure["~orpc"] as {
      outputSchema: { safeParse: (input: unknown) => { success: boolean } };
    }
  ).outputSchema;
}

function invoke(url: string, input: Record<string, unknown>): { status: number; body: string } {
  const result = { status: 0, body: "" };
  const req = { url, headers: { authorization: "Bearer fake-token" } };
  const res = {
    writeHead(status: number): void {
      result.status = status;
    },
    end(body: string): void {
      result.body = body;
    },
  };
  expect(handleBotsRpc(req, res, JSON.stringify({ json: input }), () => undefined)).toBe(true);
  return result;
}

function response(path: string, input: Record<string, unknown> = {}) {
  const result = invoke(`/rpc/${path.replace(".", "/")}`, input);
  expect(result.status).toBe(200);
  const body = JSON.parse(result.body).json;
  expect(output(path).safeParse(body).success, path).toBe(true);
  return body;
}

beforeEach(() => {
  resetBotsFixture([seededBot("bot-1", "Alpha")]);
});

describe("Harmony bot fixture responses are checked against the real contracts", () => {
  it("serves and updates bot/member documents with real memory scopes", () => {
    const botDocs = response("memory.list", { botId: "bot-1", scope: "bot" });
    expect(botDocs).toHaveLength(2);
    expect(botDocs.every((doc: { scope: string }) => doc.scope === "bot")).toBe(true);

    const memberDocs = response("memory.list", { botId: "bot-1", scope: "member" });
    expect(memberDocs).toHaveLength(2);
    expect(memberDocs.every((doc: { scope: string }) => doc.scope === "member")).toBe(true);
    const emptyIndex = memberDocs.find((doc: { path: string }) => doc.path === "MEMORY.md");
    expect(emptyIndex).toMatchObject({ content: "", revision: 1 });
    const savedMember = response("memory.update", {
      documentId: emptyIndex.id,
      content: "My first private note",
      expectedRevision: 1,
    });
    expect(MemoryDocumentSchema.parse(savedMember)).toMatchObject({
      scope: "member",
      content: "My first private note",
      revision: 2,
    });

    const savedBot = response("memory.update", {
      documentId: botDocs[1].id,
      content: "Updated bot memory",
      expectedRevision: 1,
    });
    expect(savedBot).toMatchObject({ scope: "bot", content: "Updated bot memory", revision: 2 });
    expect(response("memory.suggestions", { botId: "bot-1" }).suggestions).toHaveLength(1);
  });

  it("validates scratchpad reads/writes and bot access at the response boundary", () => {
    expect(response("scratchpad.list", { botId: "bot-1" })).toHaveLength(2);
    const created = response("scratchpad.create", {
      botId: "bot-1",
      title: "Check the real contract",
      conversationMode: "shared",
    });
    expect(created.title).toBe("Check the real contract");
    expect(response("scratchpad.update", { itemId: created.id, status: "parked" }).status).toBe(
      "parked",
    );
    const access = response("bots.getAccess", { botId: "bot-1" });
    expect(access).toMatchObject({ access: "space", spaceRole: "user" });
    expect(
      response("bots.setAccess", {
        botId: "bot-1",
        access: "space",
        expectedUpdatedAt: access.updatedAt,
      }).access,
    ).toBe("space");
  });

  it("validates created bots and strictly handles onboarding promptFocus input/output", () => {
    expect(response("bots.create", { name: "Created", notifyOnFinish: true }).name).toBe("Created");
    expect(response("bots.duplicate", { botId: "bot-1" }).name).toBe("Alpha copy");
    expect(response("onboarding.start", { botId: "bot-1" })).toMatchObject({ ok: true });
    expect(response("onboarding.promptFocus", { botId: "bot-1" })).toEqual({ ok: true });
    expect(invoke("/rpc/onboarding/promptFocus", {}).status).toBe(400);
    expect(invoke("/rpc/onboarding/promptFocus", { botId: 7 }).status).toBe(400);
  });

  it("serves authenticated PNG bytes for a saved server avatar path", () => {
    const request = {
      url: "/api/v1/bot-avatars/space-fake/bot-1/0123456789abcdef0123456789abcdef",
      headers: { authorization: "Bearer fake-token" },
    };
    let status = 0;
    let bytes: Buffer | null = null;
    const res = {
      writeHead(code: number): void {
        status = code;
      },
      end(body: Buffer): void {
        bytes = body;
      },
    };
    expect(handleBotsHttp(request, res)).toBe(true);
    expect(status).toBe(200);
    expect(bytes).not.toBeNull();
    expect(bytes!.subarray(0, 8).toString("hex")).toBe("89504e470d0a1a0a");
  });
});
