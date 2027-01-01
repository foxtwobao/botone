import { mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { deferred } from "@rakazo/core/test-async";
import { afterAll, beforeEach, describe, expect, it } from "vitest";
import type * as botStorePort from "../entry/src/main/ets/features/bots/bot-management-store.ets";
import type { IntegrationSend } from "../entry/src/main/ets/features/integrations/catalog/integration-transport.ets";
import type * as registryPort from "../entry/src/main/ets/stores/bot-deletion-registry.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(realpathSync(tmpdir()), "harmony-bot-store-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));

writeFileSync(
  path.join(outDir, "dependencies.ts"),
  `export const control: { handler: (proc: string, body: Record<string, Object>) => Promise<Object> } = {
  handler: async () => ({}),
};
export const focusCalls: { allowed: string[]; scheduled: [string, boolean][] } = { allowed: [], scheduled: [] };
let sessionGeneration = 0;
const sessionListeners = new Set<() => void>();
export interface ArchivedDeletionView { botId: string; spaceId: string }
export function currentSessionGeneration(): number { return sessionGeneration; }
export function subscribeSession(listener: () => void): () => void {
  sessionListeners.add(listener);
  return () => { sessionListeners.delete(listener); };
}
export function advanceSession(): void {
  sessionGeneration += 1;
  for (const listener of sessionListeners) listener();
}
export function integrationSender(_spaceId: string) {
  return (proc: string, body: Record<string, Object>): Promise<Object> => control.handler(proc, body);
}
export class RpcError extends Error {
  code: string;
  constructor(message: string, code: string = '') { super(message); this.code = code; }
}
export function errorText(error: Error | null, fallback: string): string { return error?.message || fallback; }
export const queryCache = { invalidate: (_key: string): void => {} };
export const t = (msgid: string): string => msgid;
export const identity = (value: Object): Object => value;
export const decodeBotList = identity;
export const decodeMe = identity;
export const decodeBotAccess = identity;
export const decodeBotDetails = identity;
export const decodeBotEmailAddress = identity;
export const decodeChatExport = identity;
export const decodeClaimedAddress = identity;
export const decodeEmailRecipients = identity;
export const decodeMemoryDocument = identity;
export const decodeMemoryList = identity;
export const decodeMemorySuggestions = identity;
export const decodeRemovedGroups = identity;
export const decodeScratchpadItem = identity;
export const decodeScratchpadList = identity;
export const decodeSpacePolicy = identity;
export function allowFocusPrompt(botId: string): void { focusCalls.allowed.push(botId); }
export function scheduleFocusPrompt(botId: string, first: boolean, _send: Object): void {
  focusCalls.scheduled.push([botId, first]);
}
`,
);
writeFileSync(
  path.join(outDir, "bot-deletion-registry.ts"),
  readFileSync(path.join(appRoot, "entry/src/main/ets/stores/bot-deletion-registry.ets"), "utf8")
    .replace("from '../net/session'", "from './dependencies.ts'")
    .replace("from '../features/archived/archived-rules'", "from './dependencies.ts'"),
);
const deletionRegistry = (await import(
  pathToFileURL(path.join(outDir, "bot-deletion-registry.ts")).href
)) as typeof registryPort;

const source = readFileSync(
  path.join(appRoot, "entry/src/main/ets/features/bots/bot-management-store.ets"),
  "utf8",
);
const transformed = source
  .replace(/^import (?!type\b)[\s\S]*?from ['"][^'"]+['"];\n/gm, "")
  .replace("@ObservedV2\n", "")
  .replaceAll("@Trace ", "");
if (transformed === source) throw new Error("bot-management-store imports were not transformed");
writeFileSync(
  path.join(outDir, "bot-management-store.ts"),
  `import { decodeBotList, decodeMe, decodeBotAccess, decodeBotDetails, decodeBotEmailAddress,
    decodeChatExport, decodeClaimedAddress, decodeEmailRecipients, decodeMemoryDocument,
    decodeMemoryList, decodeMemorySuggestions, decodeRemovedGroups, decodeScratchpadItem,
    decodeScratchpadList, decodeSpacePolicy, RpcError, errorText, queryCache, t, integrationSender,
    allowFocusPrompt, scheduleFocusPrompt } from './dependencies.ts';\nimport { beginBotDeletion, isBotDeletionPending } from './bot-deletion-registry.ts';\n${transformed}`,
);
const { BotManagementStore } = (await import(
  pathToFileURL(path.join(outDir, "bot-management-store.ts")).href
)) as typeof botStorePort;
const dependencies = (await import(pathToFileURL(path.join(outDir, "dependencies.ts")).href)) as {
  control: { handler: IntegrationSend };
  focusCalls: { allowed: string[]; scheduled: [string, boolean][] };
  RpcError: new (message: string, code?: string) => Error;
  advanceSession: () => void;
};

beforeEach(() => {
  dependencies.advanceSession();
  dependencies.control.handler = async () => ({});
  dependencies.focusCalls.allowed.length = 0;
  dependencies.focusCalls.scheduled.length = 0;
});

describe("Harmony bot management read/write ordering", () => {
  it("does not let an older load roll back a successful save", async () => {
    const loading = deferred<object>();
    const saving = deferred<object>();
    dependencies.control.handler = (proc) => {
      if (proc === "bots/get") return loading.promise;
      if (proc === "bots/update") return saving.promise;
      throw new Error(`Unexpected ${proc}`);
    };
    const store = new BotManagementStore("space-fake");
    const read = store.loadBot("bot-1");
    const write = store.saveBot("bot-1", { name: "Saved" }, "save");
    saving.resolve({ id: "bot-1", name: "Saved" });
    expect(await write).toBe(true);
    loading.resolve({ id: "bot-1", name: "Stale" });
    expect(await read).toBe(false);
    expect(store.bot?.name).toBe("Saved");
    expect(store.loading).toBe(false);
  });

  it("refreshes the authoritative baseline after a failed save", async () => {
    dependencies.control.handler = async (proc) => {
      if (proc === "bots/update") throw new dependencies.RpcError("Save failed");
      if (proc === "bots/get") return { id: "bot-1", name: "Server" };
      throw new Error(`Unexpected ${proc}`);
    };
    const store = new BotManagementStore("space-fake");
    store.bot = { id: "bot-1", name: "Old" } as never;
    expect(await store.saveBot("bot-1", { name: "Rejected" }, "save")).toBe(false);
    expect(store.bot?.name).toBe("Server");
    expect(store.actionError).toBe("Save failed");
  });

  it("distinguishes a failed memory refresh from a confirmed empty list", async () => {
    const botDocs = [{ id: "bot-doc", scope: "bot", content: "Keep" }];
    const memberDocs = [{ id: "member-doc", scope: "member", content: "Private" }];
    let fail = false;
    let empty = false;
    dependencies.control.handler = async (_proc, body) => {
      if (fail) throw new dependencies.RpcError("Offline");
      if (empty) return [];
      return body.scope === "member" ? memberDocs : botDocs;
    };
    const store = new BotManagementStore("space-fake");
    expect((await store.loadMemories("bot-1", true)).ok).toBe(true);
    fail = true;
    expect((await store.loadMemories("bot-1", true)).ok).toBe(false);
    expect(store.memories).toEqual(botDocs);
    expect(store.memberMemories).toEqual(memberDocs);
    fail = false;
    empty = true;
    expect((await store.loadMemories("bot-1", true)).ok).toBe(true);
    expect(store.memories).toEqual([]);
    expect(store.memberMemories).toEqual([]);
  });

  it("passes the authoritative first-bot result to focus scheduling after onboarding starts", async () => {
    const started = deferred<object>();
    dependencies.control.handler = (proc) => {
      if (proc === "bots/create") return Promise.resolve({ id: "bot-new", name: "New" });
      if (proc === "onboarding/start") return started.promise;
      throw new Error(`Unexpected ${proc}`);
    };
    const store = new BotManagementStore("space-fake");
    const created = await store.createBot({ name: "New" }, true);
    expect(created?.id).toBe("bot-new");
    expect(dependencies.focusCalls.allowed).toEqual(["bot-new"]);
    expect(dependencies.focusCalls.scheduled).toEqual([]);
    started.resolve({ ok: true, firstBot: true });
    await Promise.resolve();
    await Promise.resolve();
    expect(dependencies.focusCalls.scheduled).toEqual([["bot-new", true]]);
  });

  it("registers an active bot deletion until the request succeeds", async () => {
    const removal = deferred<object>();
    dependencies.control.handler = (proc) => {
      if (proc === "bots/remove") return removal.promise;
      throw new Error(`Unexpected ${proc}`);
    };
    const store = new BotManagementStore("space-a");
    const removing = store.removeBot("active-bot", false);
    expect(deletionRegistry.pendingBotDeletions()).toEqual([
      { botId: "active-bot", spaceId: "space-a" },
    ]);
    removal.resolve({ ok: true });
    expect(await removing).toBe(true);
    expect(deletionRegistry.pendingBotDeletions()).toEqual([]);
  });

  it("clears an active bot deletion after failure and after the account session changes", async () => {
    dependencies.control.handler = async (proc) => {
      if (proc === "bots/remove") throw new dependencies.RpcError("Offline");
      throw new Error(`Unexpected ${proc}`);
    };
    const store = new BotManagementStore("space-a");
    expect(await store.removeBot("active-bot", false)).toBe(false);
    expect(deletionRegistry.pendingBotDeletions()).toEqual([]);

    const removal = deferred<object>();
    dependencies.control.handler = (proc) => {
      if (proc === "bots/remove") return removal.promise;
      throw new Error(`Unexpected ${proc}`);
    };
    const removing = store.removeBot("active-bot", false);
    expect(deletionRegistry.isBotDeletionPending("active-bot")).toBe(true);
    dependencies.advanceSession();
    expect(deletionRegistry.pendingBotDeletions()).toEqual([]);
    removal.resolve({ ok: true });
    expect(await removing).toBe(true);
    expect(deletionRegistry.pendingBotDeletions()).toEqual([]);
  });
});
