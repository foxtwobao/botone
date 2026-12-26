import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { afterAll, describe, expect, it } from "vitest";
import type * as formPort from "../entry/src/main/ets/features/models/settings/model-settings-form.ets";
import type { ModelSettingsFields } from "../entry/src/main/ets/features/models/settings/model-settings-form.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const modelsDir = path.join(appRoot, "entry/src/main/ets/features/models");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-model-settings-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));
writeFileSync(
  path.join(outDir, "model-providers.ts"),
  readFileSync(path.join(modelsDir, "model-providers.ets"), "utf8"),
);
writeFileSync(
  path.join(outDir, "model-settings-form.ts"),
  readFileSync(path.join(modelsDir, "settings/model-settings-form.ets"), "utf8").replace(
    "from '../model-providers'",
    "from './model-providers.ts'",
  ),
);
const form = (await import(
  pathToFileURL(path.join(outDir, "model-settings-form.ts")).href
)) as typeof formPort;

function fields(patch: Partial<ModelSettingsFields> = {}): ModelSettingsFields {
  return {
    contextWindow: "",
    maxTokens: "",
    images: false,
    maxImagesPerPrompt: "",
    thinkingLevel: "off",
    ...patch,
  };
}
const entry = {
  provider: "p",
  id: "m",
  label: "Model",
  providerName: "Maker",
  recommended: false,
  auth: null,
  placeholder: false,
  contextWindow: 4096,
  maxTokens: 4096,
};

describe("Harmony model settings form", () => {
  it("refuses non-integers and output that leaves no input room", () => {
    expect(
      form.modelSettingsRequest(fields({ contextWindow: "100.5" }), "p", entry, undefined),
    ).toEqual({ status: "invalid", field: "contextWindow" });
    expect(form.modelSettingsRequest(fields({ maxTokens: "0" }), "p", entry, undefined)).toEqual({
      status: "invalid",
      field: "maxTokens",
    });
    expect(
      form.modelSettingsRequest(
        fields({ contextWindow: "1000", maxTokens: "1000" }),
        "p",
        entry,
        undefined,
      ),
    ).toEqual({ status: "invalid", field: "outputRoom" });
    expect(form.modelSettingsRequest(fields({ maxTokens: "5000" }), "p", entry, undefined)).toEqual(
      { status: "invalid", field: "outputRoom" },
    );
  });

  it("saves parsed limits without turning catalog capabilities into overrides", () => {
    const result = form.modelSettingsRequest(
      fields({ contextWindow: "8192", maxTokens: "1024" }),
      "p",
      entry,
      undefined,
    );
    expect(result).toEqual({ status: "ready", settings: { contextWindow: 8192, maxTokens: 1024 } });
  });

  it("validates compatible image limits and keeps an unchanged followed thinking level unset", () => {
    const compatible = { ...entry, provider: "openai-compatible", live: true as const };
    expect(
      form.modelSettingsRequest(
        fields({ images: true, maxImagesPerPrompt: "1001", thinkingLevel: "medium" }),
        compatible.provider,
        compatible,
        undefined,
        "medium",
      ),
    ).toEqual({ status: "invalid", field: "maxImagesPerPrompt" });
    const result = form.modelSettingsRequest(
      fields({ images: true, maxImagesPerPrompt: "4", thinkingLevel: "medium" }),
      compatible.provider,
      compatible,
      undefined,
      "medium",
    );
    expect(result).toEqual({
      status: "ready",
      settings: {
        images: true,
        reasoning: true,
        maxImagesPerPrompt: 4,
      },
    });
  });

  it("offers only the levels the wire protocol can represent", () => {
    expect(form.compatibleThinkingLevels("anthropic-messages")).toEqual([
      "minimal",
      "low",
      "medium",
      "high",
    ]);
    expect(form.clampCatalogThinkingLevel("xhigh", ["low", "high"])).toBe("high");
    expect(form.clampCatalogThinkingLevel("off", ["low", "high"])).toBeNull();
  });
});
