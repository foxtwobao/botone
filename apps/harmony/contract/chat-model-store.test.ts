import { mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { pathToFileURL } from "node:url";
import { deferred } from "@rakazo/core/test-async";
import { afterAll, beforeEach, describe, expect, it } from "vitest";
import type { BotView } from "../entry/src/main/ets/contract/decode.ets";
import type * as chatStorePort from "../entry/src/main/ets/stores/chat-model-store.ets";

const appRoot = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const outDir = mkdtempSync(path.join(realpathSync(tmpdir()), "harmony-chat-store-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));

writeFileSync(
  path.join(outDir, "dependencies.ts"),
  `export const control: { handler: (proc: string, body: Record<string, Object>) => Promise<Object> } = {
  handler: async () => ({}),
};
export async function captureContext(_spaceId: string | null): Promise<Object> { return {}; }
export function rpc(proc: string, body: Record<string, Object>): Promise<Object> {
  return control.handler(proc, body);
}
export class RpcError extends Error {}
export function errorText(_error: Error | null, fallback: string): string { return fallback; }
export const decodeBot = (value: Object): Object => value;
export const decodeMe = (value: Object): Object => value;
export const decodeModelCatalog = (value: Object): Object => value;
export const decodeModelCredentials = (value: Object): Object => value;
export const decodeSpaceModelLock = (value: Object): Object => value;
export function botModelPick(key: string) {
  const separator = key.indexOf('::');
  return { modelProvider: key.slice(0, separator), modelId: key.slice(separator + 2),
    modelCredentialId: null, thinkingLevel: null };
}
export function botModelState() {
  return { choices: [], shownKey: '', thinkingLevels: [], defaultThinkingLevel: '',
    nothingConnected: false, connectableCliProviders: [], pickedModelKey: (key: string) => key,
    savedThinkingLevel: (level: string) => level };
}
export function composerModelPickerEnabled(): boolean { return false; }
export function filterChatModelChoices(choices: Object[]): Object[] { return choices; }
export const queryCache = { invalidate: (_key: string): void => {} };
export const composerModelPickerPreference = { value: false };
export const t = (msgid: string): string => msgid;
`,
);

const storeSource = readFileSync(
  path.join(appRoot, "entry/src/main/ets/stores/chat-model-store.ets"),
  "utf8",
);
const transformed = storeSource
  .replace(/^import (?!type\b)[\s\S]*?from ['"][^'"]+['"];\n/gm, "")
  .replace("@ObservedV2\n", "")
  .replaceAll("@Trace ", "");
if (transformed === storeSource) throw new Error("chat-model-store imports were not transformed");
writeFileSync(
  path.join(outDir, "chat-model-store.ts"),
  `import { rpc, captureContext, RpcError, errorText, decodeBot, decodeMe, decodeModelCatalog,
    decodeModelCredentials, decodeSpaceModelLock, botModelPick, botModelState,
    composerModelPickerEnabled, filterChatModelChoices, queryCache,
    composerModelPickerPreference, t } from './dependencies.ts';\n${transformed}`,
);
const { ChatModelStore } = (await import(
  pathToFileURL(path.join(outDir, "chat-model-store.ts")).href
)) as typeof chatStorePort;
const dependencies = (await import(pathToFileURL(path.join(outDir, "dependencies.ts")).href)) as {
  control: { handler: (proc: string, body: Record<string, unknown>) => Promise<unknown> };
  RpcError: new (message: string) => Error;
};

function bot(id: string, modelId: string, thinkingLevel: string | null = null): BotView {
  return {
    id,
    name: id,
    color: "#000000",
    pinned: false,
    unread: false,
    preview: "",
    status: "idle",
    updatedAt: "2026-01-01T00:00:00Z",
    snoozedUntil: null,
    autoSpeak: false,
    modelProvider: "p",
    modelId,
    modelCredentialId: null,
    thinkingLevel,
  };
}

function readyStore(id: string, modelId: string): chatStorePort.ChatModelStore {
  const store = new ChatModelStore();
  store.botId = id;
  store.bot = bot(id, modelId, "low");
  store.loaded = true;
  return store;
}

beforeEach(() => {
  dependencies.control.handler = async (proc: string, body: Record<string, unknown>) => {
    if (proc === "bots/get") return bot(String(body.botId), `${String(body.botId)}-saved`, "low");
    if (proc === "me") {
      return {
        userId: "u",
        email: "u@example.com",
        name: "User",
        spaceId: "s",
        needsModel: false,
        defaultProvider: "p",
        defaultModel: "default",
      };
    }
    if (proc === "models/list" || proc === "models/credentials") return [];
    if (proc === "spacePolicy/get") return false;
    throw new Error(`Unexpected ${proc}`);
  };
});

describe("Harmony chat model mutation sessions", () => {
  it("does not let a delayed failure from A roll back B or clear B's pending save", async () => {
    const aUpdate = deferred<object>();
    const bUpdate = deferred<object>();
    const read = dependencies.control.handler;
    dependencies.control.handler = (proc, body) => {
      if (proc === "bots/update") return body.botId === "A" ? aUpdate.promise : bUpdate.promise;
      return read(proc, body);
    };
    const store = readyStore("A", "a-old");
    const aSelection = store.selectModel({ key: "p::a-new", label: "A new" });
    await store.load("B");
    const bSelection = store.selectModel({ key: "p::b-new", label: "B new" });
    expect(store.pending).toBe(true);
    expect(store.bot?.modelId).toBe("b-new");

    aUpdate.reject(new dependencies.RpcError("A failed late"));
    expect(await aSelection).toBe(false);
    expect(store.botId).toBe("B");
    expect(store.bot?.modelId).toBe("b-new");
    expect(store.error).toBe("");
    expect(store.pending).toBe(true);

    bUpdate.resolve({});
    expect(await bSelection).toBe(true);
    expect(store.bot?.modelId).toBe("B-saved");
    expect(store.pending).toBe(false);
  });

  it("silently drops a delayed success from A instead of rereading it into B", async () => {
    const aUpdate = deferred<object>();
    const read = dependencies.control.handler;
    dependencies.control.handler = (proc, body) => {
      if (proc === "bots/update") return aUpdate.promise;
      return read(proc, body);
    };
    const store = readyStore("A", "a-old");
    const selection = store.selectModel({ key: "p::a-new", label: "A new" });
    await store.load("B");
    const currentBot = store.bot;

    aUpdate.resolve({});
    expect(await selection).toBe(false);
    expect(store.botId).toBe("B");
    expect(store.bot).toBe(currentBot);
    expect(store.bot?.modelId).toBe("B-saved");
    expect(store.error).toBe("");
    expect(store.loading).toBe(false);
  });

  it("does not publish a stale thinking failure into the newly loaded session", async () => {
    const aUpdate = deferred<object>();
    const read = dependencies.control.handler;
    dependencies.control.handler = (proc, body) => {
      if (proc === "bots/update") return aUpdate.promise;
      return read(proc, body);
    };
    const store = readyStore("A", "a-model");
    const thinking = store.setThinking("high");
    expect(store.bot?.thinkingLevel).toBe("high");
    await store.load("B");

    aUpdate.reject(new dependencies.RpcError("A thinking failed late"));
    expect(await thinking).toBe(false);
    expect(store.botId).toBe("B");
    expect(store.bot?.thinkingLevel).toBe("low");
    expect(store.error).toBe("");
    expect(store.pending).toBe(false);
  });
});
