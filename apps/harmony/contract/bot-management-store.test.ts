import { mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { appContract } from "@rakazo/contracts/app-contract";
import { deferred } from "@rakazo/core/test-async";
import { afterAll, beforeEach, describe, expect, it } from "vitest";
import type * as botStorePort from "../entry/src/main/ets/features/bots/bot-management-store.ets";
import type * as botDeletionPort from "../entry/src/main/ets/features/bots/confirm-delete-bot.ets";
import type { IntegrationSend } from "../entry/src/main/ets/features/integrations/catalog/integration-transport.ets";
import type * as registryPort from "../entry/src/main/ets/stores/bot-deletion-registry.ets";
import { handleBotsRpc, resetBotsFixture, seededBot } from "../scripts/bots/fixture.mjs";
import { activeGroups, resetGroups } from "../scripts/group-fixture.mjs";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(realpathSync(tmpdir()), "harmony-bot-store-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));

// Exercise the actual session and Space selection counters; only native asset storage is absent.
writeFileSync(
  path.join(outDir, "session.ts"),
  readFileSync(path.join(appRoot, "entry/src/main/ets/net/session.ets"), "utf8").replace(
    "import { assetGetString, assetPutString, assetRemoveString } from './asset-store';",
    `const assetGetString = async () => null;
     const assetPutString = async () => {};
     const assetRemoveString = async () => {};`,
  ),
);
writeFileSync(
  path.join(outDir, "dependencies.ts"),
  `export { clearSessionToken, currentSessionGeneration, currentSpaceSelectionGeneration,
    setSelectedSpace, subscribeSession } from './session.ts';
export const control: { handler: (proc: string, body: Record<string, Object>) => Promise<Object> } = {
  handler: async () => ({}),
};
export const focusCalls: { allowed: string[]; scheduled: [string, boolean][] } = { allowed: [], scheduled: [] };
export interface ArchivedDeletionView { botId: string; spaceId: string }
export function integrationSender(_spaceId: string) {
  return (proc: string, body: Record<string, Object>): Promise<Object> => control.handler(proc, body);
}
export class RpcError extends Error {
  code: string;
  constructor(message: string, code: string = '') { super(message); this.code = code; }
}
export function errorText(error: Error | null, fallback: string): string { return error?.message || fallback; }
export const queryCache = { invalidate: (_key: string): void => {} };
export const t = (msgid: string, values: Record<string, string> = {}): string =>
  msgid.replace(/{(\\w+)}/g, (_, key) => values[key] ?? key);
export const appearance = { tokens: () => ({ mutedForeground: "", destructive: "" }) };
export const forgotten: [string, string, string[]][] = [];
export function forgetRemovedBot(spaceId: string, id: string, groups: string[]) {
  forgotten.push([spaceId, id, groups]);
}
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

for (const name of ["decode", "decode-bots"]) {
  writeFileSync(
    path.join(outDir, `${name}.ts`),
    readFileSync(path.join(appRoot, `entry/src/main/ets/contract/${name}.ets`), "utf8").replace(
      "from './decode'",
      "from './decode.ts'",
    ),
  );
}
writeFileSync(
  path.join(outDir, "archived-rules.ts"),
  readFileSync(
    path.join(appRoot, "entry/src/main/ets/features/archived/archived-rules.ets"),
    "utf8",
  ),
);
writeFileSync(
  path.join(outDir, "confirm-delete-bot.ts"),
  readFileSync(
    path.join(appRoot, "entry/src/main/ets/features/bots/confirm-delete-bot.ets"),
    "utf8",
  )
    .replace("from '../../stores/bot-deletion-registry'", "from './bot-deletion-registry.ts'")
    .replace("from '../archived/archived-rules'", "from './archived-rules.ts'")
    .replace(
      /from '\.\.\/\.\.\/(?:net\/session|i18n\/i18n|uikit\/theme)'/g,
      "from './dependencies.ts'",
    ),
);
const { BotDeleteConfirmation } = (await import(
  pathToFileURL(path.join(outDir, "confirm-delete-bot.ts")).href
)) as typeof botDeletionPort;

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
    decodeMemoryList, decodeMemorySuggestions, currentSessionGeneration, forgetRemovedBot, decodeScratchpadItem,
    decodeScratchpadList, decodeSpacePolicy, RpcError, errorText, queryCache, t, integrationSender,
    allowFocusPrompt, scheduleFocusPrompt } from './dependencies.ts';\nimport { decodeRemovedGroupIds, decodeRemovedGroups } from './decode-bots.ts';\nimport { beginBotDeletion, isBotDeletionPending } from './bot-deletion-registry.ts';\n${transformed}`,
);
const { BotManagementStore } = (await import(
  pathToFileURL(path.join(outDir, "bot-management-store.ts")).href
)) as typeof botStorePort;
const dependencies = (await import(pathToFileURL(path.join(outDir, "dependencies.ts")).href)) as {
  control: { handler: IntegrationSend };
  focusCalls: { allowed: string[]; scheduled: [string, boolean][] };
  RpcError: new (message: string, code?: string) => Error;
  clearSessionToken: () => Promise<boolean>;
  setSelectedSpace: (id: string) => void;
  forgotten: [string, string, string[]][];
};

beforeEach(async () => {
  await dependencies.clearSessionToken();
  dependencies.setSelectedSpace("space-a");
  dependencies.control.handler = async () => ({});
  dependencies.forgotten.length = 0;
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

  it("warns about cascade groups, cancels without writing and applies the selected memory policy once", async () => {
    const bots = [seededBot("bot-1", "Alpha"), seededBot("bot-2", "Beta")];
    resetBotsFixture(bots);
    resetGroups(bots);
    const removals: unknown[] = [];
    dependencies.control.handler = async (proc, input) => {
      const req = { url: `/rpc/${proc}`, headers: { authorization: "Bearer fake-token" } };
      let response: unknown;
      const res = {
        writeHead(code: number) {
          expect(code).toBe(200);
        },
        end(body: string) {
          response = JSON.parse(body).json;
        },
      };
      expect(handleBotsRpc(req, res, JSON.stringify({ json: input }), () => undefined)).toBe(true);
      if (proc === "bots/removePreview")
        return appContract.bots.removePreview["~orpc"].outputSchema.parse(response);
      removals.push(input);
      return appContract.bots.remove["~orpc"].outputSchema.parse(response);
    };
    const store = new BotManagementStore("space-fake");
    const confirmation = new BotDeleteConfirmation();
    const choose = (button: number) =>
      confirmation.confirmDeleteBot(
        store,
        "bot-1",
        "Alpha",
        () => true,
        (dialog) => {
          expect(dialog.message).toContain(activeGroups()[0].name);
          dialog.buttons[button].action();
          dialog.buttons[1].action(); // A second tap cannot change the first choice.
        },
      );
    const finish = deletionRegistry.beginBotDeletion("unrelated", "space-second");
    try {
      expect(await choose(0)).toBeNull();
    } finally {
      finish();
    }
    expect(removals).toEqual([]);
    expect(activeGroups()).toHaveLength(1);
    const deleting = choose(2);
    expect(await choose(1)).toBeNull();
    expect(await deleting).toEqual(["group-1"]);
    expect(removals).toEqual([{ botId: "bot-1", deleteMemories: true }]);
    expect(activeGroups()).toEqual([]);
    expect(dependencies.forgotten).toEqual([["space-fake", "bot-1", ["group-1"]]]);
  });

  it("requires a fresh warning when another delete changes membership during confirmation", async () => {
    const confirmation = new BotDeleteConfirmation();
    const store = new BotManagementStore("space-second");
    const calls: string[] = [];
    dependencies.control.handler = async (proc) => {
      calls.push(proc);
      return [];
    };
    const warnings: string[] = [];
    const deleted = await confirmation.confirmDeleteBot(
      store,
      "bot-s1",
      "Solo",
      () => true,
      (dialog) => {
        warnings.push(dialog.message);
        if (warnings.length === 1) {
          deletionRegistry.beginBotDeletion("other", "space-second")();
          dialog.buttons[1].action();
        } else dialog.cancel();
      },
    );
    expect(deleted).toBeNull();
    expect(warnings).toHaveLength(2);
    expect(warnings[1]).not.toBe(warnings[0]);
    expect(calls).toEqual(["bots/removePreview"]);
  });

  it.each(["session", "Space"])(
    "discards a preview from an earlier %s without showing a dialog or deleting",
    async (change) => {
      const preview = deferred<object>();
      const calls: string[] = [];
      dependencies.control.handler = async (proc) => {
        calls.push(proc);
        return preview.promise;
      };
      const confirmation = new BotDeleteConfirmation();
      const result = confirmation.confirmDeleteBot(
        new BotManagementStore("space-a"),
        "active-bot",
        "Alpha",
        () => true,
        () => {
          throw new Error("stale confirmation");
        },
      );
      if (change === "session") await dependencies.clearSessionToken();
      else dependencies.setSelectedSpace("space-b");
      preview.resolve([]);
      expect(await result).toBeNull();
      expect(calls).toEqual(["bots/removePreview"]);
    },
  );

  it("ignores an open deletion confirmation after switching from A to B and back to A", async () => {
    const calls: string[] = [];
    dependencies.control.handler = async (proc) => {
      calls.push(proc);
      return proc === "bots/removePreview" ? [] : { ok: true };
    };
    const result = await new BotDeleteConfirmation().confirmDeleteBot(
      new BotManagementStore("space-a"),
      "bot-a",
      "Alpha",
      () => true,
      (dialog) => {
        dependencies.setSelectedSpace("space-b");
        dependencies.setSelectedSpace("space-a");
        dialog.buttons[1].action();
      },
    );
    expect(calls).toEqual(["bots/removePreview"]);
    expect(result).toBeNull();
  });

  it("lets a new Space start a fresh preview while the old request is still pending", async () => {
    const oldPreview = deferred<object>();
    const newPreview = deferred<object>();
    const calls: string[] = [];
    dependencies.control.handler = async (proc, input) => {
      calls.push(`${proc}:${input.botId}`);
      if (proc === "bots/remove") return { ok: true };
      return input.botId === "bot-a" ? oldPreview.promise : newPreview.promise;
    };
    const confirmation = new BotDeleteConfirmation();
    const confirm = (spaceId: string, botId: string) =>
      confirmation.confirmDeleteBot(
        new BotManagementStore(spaceId),
        botId,
        "Bot",
        () => true,
        (dialog) => {
          dialog.buttons[1].action();
        },
      );
    const old = confirm("space-a", "bot-a");
    dependencies.setSelectedSpace("space-b");
    const fresh = confirm("space-b", "bot-b");
    oldPreview.resolve([]);
    expect(await old).toBeNull();
    // The first preview's cleanup must not release the second one's guard.
    const duplicate = confirm("space-b", "bot-b");
    newPreview.resolve([]);
    expect(await Promise.all([fresh, duplicate])).toEqual([[], null]);
    expect(calls).toEqual([
      "bots/removePreview:bot-a",
      "bots/removePreview:bot-b",
      "bots/remove:bot-b",
    ]);
    expect(dependencies.forgotten).toEqual([["space-b", "bot-b", []]]);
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
    expect(await removing).toEqual([]);
    expect(deletionRegistry.pendingBotDeletions()).toEqual([]);
  });

  it("clears an active bot deletion after failure and after the account session changes", async () => {
    dependencies.control.handler = async (proc) => {
      if (proc === "bots/remove") throw new dependencies.RpcError("Offline");
      throw new Error(`Unexpected ${proc}`);
    };
    const store = new BotManagementStore("space-a");
    expect(await store.removeBot("active-bot", false)).toBeNull();
    expect(deletionRegistry.pendingBotDeletions()).toEqual([]);

    const removal = deferred<object>();
    dependencies.control.handler = (proc) => {
      if (proc === "bots/remove") return removal.promise;
      throw new Error(`Unexpected ${proc}`);
    };
    const removing = store.removeBot("active-bot", false);
    expect(deletionRegistry.isBotDeletionPending("active-bot")).toBe(true);
    await dependencies.clearSessionToken();
    expect(deletionRegistry.pendingBotDeletions()).toEqual([]);
    removal.resolve({ ok: true });
    expect(await removing).toBeNull();
    expect(dependencies.forgotten).toEqual([]);
    expect(deletionRegistry.pendingBotDeletions()).toEqual([]);
  });
});
