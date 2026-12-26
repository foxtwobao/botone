import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { afterAll, describe, expect, it } from "vitest";
import type {
  BotView,
  MeView,
  ModelCatalogEntryView,
} from "../entry/src/main/ets/contract/decode.ets";
import type { ModelCredentialView } from "../entry/src/main/ets/contract/decode-models.ets";
import type * as chatPort from "../entry/src/main/ets/features/models/chat/chat-model-rules.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const modelsDir = path.join(appRoot, "entry/src/main/ets/features/models");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-chat-model-"));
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
writeFileSync(
  path.join(outDir, "chat-model-rules.ts"),
  readFileSync(path.join(modelsDir, "chat/chat-model-rules.ets"), "utf8")
    .replace("from '../model-providers'", "from './model-providers.ts'")
    .replace("from '../settings/model-settings-form'", "from './model-settings-form.ts'"),
);
const chat = (await import(
  pathToFileURL(path.join(outDir, "chat-model-rules.ts")).href
)) as typeof chatPort;

const catalog: ModelCatalogEntryView[] = ["a", "b"].map((id) => ({
  provider: "p",
  id,
  label: `Maker: ${id.toUpperCase()}`,
  providerName: "Maker",
  recommended: id === "a",
  auth: null,
  placeholder: false,
  thinkingLevels: ["low", "high"],
}));
const credential: ModelCredentialView = {
  id: "cred",
  provider: "p",
  label: "Maker",
  hasKey: true,
  modelId: "a",
  baseUrl: null,
  thinkingLevel: "low",
};
const me: MeView = {
  userId: "u",
  email: "u@example.com",
  name: "User",
  spaceId: "s",
  needsModel: false,
  defaultProvider: "p",
  defaultModel: "a",
};
function bot(patch: Partial<BotView> = {}): BotView {
  return {
    id: "bot",
    name: "Bot",
    color: "#000000",
    pinned: false,
    unread: false,
    preview: "",
    status: "idle",
    updatedAt: "2026-01-01T00:00:00Z",
    snoozedUntil: null,
    autoSpeak: false,
    modelProvider: null,
    modelId: null,
    modelCredentialId: null,
    thinkingLevel: null,
    ...patch,
  };
}

describe("Harmony chat model override", () => {
  it("resets thinking when changing model and computes the new model's default", () => {
    const key = chat.modelOptionKey("p", "b");
    expect(chat.botModelPick(key)).toEqual({
      modelProvider: "p",
      modelId: "b",
      modelCredentialId: null,
      thinkingLevel: null,
    });
    const picked = bot({ modelProvider: "p", modelId: "b", thinkingLevel: null });
    const state = chat.botModelState([credential], catalog, me, picked);
    expect(state.defaultThinkingLevel).toBe("high");
    expect(state.savedThinkingLevel("high")).toBeNull();
    expect(state.savedThinkingLevel("low")).toBe("low");
  });

  it("restores following the Space default with explicit nulls", () => {
    const pinned = bot({ modelProvider: "p", modelId: "b", thinkingLevel: "low" });
    const state = chat.botModelState([credential], catalog, me, pinned);
    const defaultChoice = state.choices.find((choice) => choice.modelId === "a")!;
    expect(state.pickedModelKey(defaultChoice.key)).toBe("");
    expect(chat.botModelPick("")).toEqual({
      modelProvider: null,
      modelId: null,
      modelCredentialId: null,
      thinkingLevel: null,
    });
    const following = chat.botModelState([credential], catalog, me, bot());
    expect(following.selectedName).toBe("A");
    expect(following.pickedModelKey(following.shownKey)).toBeUndefined();
  });

  it("uses the device preference only when the account preference is null", () => {
    expect(chat.composerModelPickerEnabled(null, false)).toBe(false);
    expect(chat.composerModelPickerEnabled(null, true)).toBe(true);
    expect(chat.composerModelPickerEnabled(false, true)).toBe(false);
    expect(chat.composerModelPickerEnabled(true, false)).toBe(true);
  });

  it("collapses older releases per provider while keeping the selected and ordered models visible", () => {
    const rows: chatPort.ChatModelChoice[] = [
      {
        key: "old",
        label: "Old",
        provider: "p",
        providerLabel: "Maker",
        modelId: "fake-4-20240101",
      },
      {
        key: "middle",
        label: "Middle",
        provider: "p",
        providerLabel: "Maker",
        modelId: "fake-4-20250101",
      },
      { key: "new", label: "New", provider: "p", providerLabel: "Maker", modelId: "fake-5" },
      {
        key: "other-old",
        label: "Other old",
        provider: "q",
        providerLabel: "Other",
        modelId: "fake-4-20240101",
      },
      {
        key: "other-new",
        label: "Other new",
        provider: "q",
        providerLabel: "Other",
        modelId: "fake-5",
      },
      {
        key: "ordered",
        label: "Ordered",
        provider: "p",
        providerLabel: "Maker",
        modelId: "fake-3",
        preserveModelOrder: true,
      },
    ];
    expect(chat.collapseChatModelChoices(rows, "old", [])).toEqual({
      visible: [rows[0], rows[2], rows[4], rows[5]],
      collapsedProviders: ["Maker", "Other"],
    });
    expect(chat.collapseChatModelChoices(rows, "old", ["Maker"])).toEqual({
      visible: [rows[0], rows[1], rows[2], rows[4], rows[5]],
      collapsedProviders: ["Other"],
    });
    expect(chat.collapseChatModelChoices(rows, "old", ["Maker", "Other"])).toEqual({
      visible: rows,
      collapsedProviders: [],
    });
  });
});
