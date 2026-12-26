import { beforeEach, describe, expect, it } from "vitest";
import { handleModelsRpc, resetModelsFixture } from "../scripts/model-fixture.mjs";

const me = { needsModel: false, defaultProvider: "p", defaultModel: "m" };
beforeEach(() => resetModelsFixture(me));

function fakeBot(): Record<string, unknown> {
  return {
    id: "bot",
    name: "Bot",
    modelProvider: "p",
    modelId: "m",
    modelCredentialId: null,
    thinkingLevel: null,
  };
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
  handleModelsRpc(req, res, JSON.stringify({ json: input }), me, [fakeBot()]);
  return result;
}

describe("Harmony model fixture input validation", () => {
  it("rejects unknown roles instead of writing the main role", () => {
    for (const role of ["missing", "toString", null]) {
      expect(invoke("/rpc/models/role", { role }).status).toBe(400);
      expect(invoke("/rpc/models/setRole", { role, backups: [] }).status).toBe(400);
    }
  });

  it("rejects incomplete, mistyped and unknown bot model values", () => {
    const invalid = [
      {},
      { botId: "bot", modelProvider: "p" },
      { botId: "bot", modelProvider: null, modelId: "m" },
      { botId: "bot", modelProvider: 7, modelId: "m" },
      { botId: "bot", modelProvider: "p", modelId: "m", modelCredentialId: 7 },
      { botId: "bot", thinkingLevel: "extreme" },
    ];
    for (const input of invalid) expect(invoke("/rpc/bots/update", input).status).toBe(400);
    expect(
      invoke("/rpc/bots/update", {
        botId: "bot",
        modelProvider: null,
        modelId: null,
        modelCredentialId: null,
        thinkingLevel: null,
      }).status,
    ).toBe(200);
  });

  it("rejects missing or invalid per-model settings before recording a write", () => {
    const invalid = [
      { modelId: "m", settings: {} },
      { credentialId: "c", modelId: "", settings: {} },
      { credentialId: "c", modelId: "m", settings: null },
      { credentialId: "c", modelId: "m", settings: { contextWindow: 0 } },
      { credentialId: "c", modelId: "m", settings: { maxTokens: 1.5 } },
      { credentialId: "c", modelId: "m", settings: { images: "yes" } },
      { credentialId: "c", modelId: "m", settings: { reasoning: 1 } },
      { credentialId: "c", modelId: "m", settings: { thinkingLevel: "extreme" } },
      { credentialId: "c", modelId: "m", settings: { contextWindow: 100, maxTokens: 100 } },
    ];
    for (const input of invalid) {
      expect(invoke("/rpc/models/saveModelSettings", input).status).toBe(400);
    }
  });

  it("enforces ModelSettingsSchema upper bounds while allowing empty settings", () => {
    expect(
      invoke("/rpc/models/connect", {
        provider: "openai-compatible",
        baseUrl: "http://127.0.0.1:9999/v1",
        modelId: "m",
      }).status,
    ).toBe(200);
    const credentials = JSON.parse(invoke("/rpc/models/credentials", {}).body).json as Array<{
      id: string;
    }>;
    const credentialId = credentials[0]?.id ?? "";
    expect(credentialId).not.toBe("");
    for (const settings of [
      { contextWindow: 2_147_483_648 },
      { maxTokens: 2_147_483_648 },
      { maxImagesPerPrompt: 1001 },
    ]) {
      expect(
        invoke("/rpc/models/saveModelSettings", { credentialId, modelId: "m", settings }).status,
      ).toBe(400);
    }
    for (const settings of [
      {},
      { contextWindow: 2_147_483_647, maxTokens: 2048, maxImagesPerPrompt: 1000 },
    ]) {
      expect(
        invoke("/rpc/models/saveModelSettings", { credentialId, modelId: "m", settings }).status,
      ).toBe(200);
    }
  });
});
