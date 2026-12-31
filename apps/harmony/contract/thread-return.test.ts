import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { deferred } from "@rakazo/core/test-async";
import { afterAll, describe, expect, it } from "vitest";
import type * as threadStorePort from "../entry/src/main/ets/stores/thread-store.ets";
import type { ThreadSnapshot } from "../entry/src/main/ets/thread/thread-snapshot.ets";

const root = path.join(path.dirname(fileURLToPath(import.meta.url)), "../entry/src/main/ets");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-thread-return-"));
afterAll(() => rmSync(outDir, { recursive: true, force: true }));

// Platform transport stays controllable while the real store and page callback run unchanged.
writeFileSync(
  path.join(outDir, "dependencies.ts"),
  `export const foreground = { foreground: true, subscribe: () => () => {} };
export const control = { refresh: () => Promise.resolve(), fetches: [] };
export class ThreadStream {
  cursor = -1;
  loaded = false;
  historyExpanded = false;
  terminalRunIds = new Set();
  stopped = false;
  connected = true;
  snapshot = null;
  constructor(private deps) {}
  current() { return this.snapshot; }
  commit(snapshot) { this.snapshot = snapshot; this.deps.commit(snapshot); }
  async follow(input) { control.fetches.push(input); await control.refresh(); }
  async refreshNow(input) { if (!this.stopped) { control.fetches.push(input); await control.refresh(); } }
  stop() { this.stopped = true; }
}
export class SaveController { pending = false; error = ''; reset() {} }
export class RpcError extends Error {}
export const outbox = { replayQueued() {} };
export const asRecord = (value) => value;
export const readNumber = (value, key) => value[key] ?? null;
export const rpc = async () => ({});
export const selectedSpaceId = () => 'space-1';
export const sendTarget = (botId, groupId) => groupId ? { groupId } : { botId };
export const isDeliveryMessage = () => false;
export const historyGapAtEnd = () => false;
export const errorText = (error) => error.message;
export const isServerUnreachable = () => true;
export const rosterStore = { load() {} };
export const chatModelStore = { load() {} };
export const focusPromptThreadActive = () => {};
export const cancelFocusPrompt = () => {};
`,
);
const imports = `import { foreground, control, ThreadStream, SaveController, RpcError, outbox,
asRecord, readNumber, rpc, selectedSpaceId, sendTarget, isDeliveryMessage, historyGapAtEnd,
errorText, isServerUnreachable, rosterStore, chatModelStore, focusPromptThreadActive,
cancelFocusPrompt } from './dependencies.ts';\n`;
const store = readFileSync(path.join(root, "stores/thread-store.ets"), "utf8")
  .replace(/^import (?!type\b)[\s\S]*?from ['"][^'"]+['"];\n/gm, "")
  .replace(/@(ObservedV2|Trace|Computed)\s*/g, "");
writeFileSync(path.join(outDir, "thread-store.ts"), imports + store);

// ArkUI's build DSL stays on the device. Execute the same onShown callback that dispatches here.
const page = readFileSync(path.join(root, "features/chat/ThreadPage.ets"), "utf8");
const onShown = page.slice(
  page.indexOf("  private onShown():"),
  page.indexOf("  private workingName():"),
);
writeFileSync(path.join(outDir, "page.ts"), `${imports}export class Page {\n${onShown}\n}`);
const { ThreadStore } = (await import(
  pathToFileURL(path.join(outDir, "thread-store.ts")).href
)) as typeof threadStorePort;
const { Page } = (await import(pathToFileURL(path.join(outDir, "page.ts")).href)) as {
  Page: new () => { onShown: (this: object) => void };
};
const deps = (await import(pathToFileURL(path.join(outDir, "dependencies.ts")).href)) as {
  foreground: { foreground: boolean };
  control: { refresh: () => Promise<void>; fetches: Record<string, string>[] };
};

const snapshot: ThreadSnapshot = {
  threadId: "thread-bot-1",
  cursor: 8,
  olderCursor: 2,
  messages: [
    {
      id: "app-connect-1",
      threadId: "thread-bot-1",
      seq: 8,
      role: "bot",
      createdAt: "2026-01-01T00:00:00Z",
      blocks: [{ kind: "app_connect", provider: "gmail", status: "pending" }],
    },
  ],
  run: null,
  activeRuns: [],
};

function shown(store: threadStorePort.ThreadStore): void {
  new Page().onShown.call({ store, botId: "bot-1", groupId: "", shownOnce: true, active: true });
}

function ready(groupId = ""): threadStorePort.ThreadStore {
  deps.foreground.foreground = true;
  deps.control.fetches = [];
  const store = new ThreadStore();
  store.open(groupId ? "" : "bot-1", groupId, "user-1");
  const stream = (store as unknown as { stream: { commit: (value: ThreadSnapshot) => void } })
    .stream;
  stream.commit(snapshot);
  store.loading = false;
  deps.control.fetches = [];
  return store;
}

describe("Harmony returning to an open thread", () => {
  it.each([true, false])(
    "keeps the connected card mounted while foreground is %s",
    async (foreground) => {
      const store = ready();
      const rows = store.rows;
      let localStatus = "connected";
      const off = store.subscribeChanges(() => {
        if (store.rows.length === 0) localStatus = "pending";
      });
      const refresh = deferred();
      deps.control.refresh = () => refresh.promise;
      try {
        deps.foreground.foreground = foreground;
        shown(store);
        expect(localStatus).toBe("connected");
        expect(store.snapshot).toBe(snapshot);
        expect(store.rows).toBe(rows);
        expect(store.olderCursor).toBe(2);
        expect(deps.control.fetches).toEqual(foreground ? [{ botId: "bot-1" }] : []);
      } finally {
        refresh.resolve();
        await refresh.promise;
        off();
        store.close();
        deps.control.refresh = () => Promise.resolve();
      }
    },
  );

  it.each([true, false])("retries a failed open while foreground is %s", (foreground) => {
    const store = ready();
    store.error = "Could not reach the server";
    store.offline = true;
    deps.foreground.foreground = foreground;
    try {
      shown(store);
      expect(deps.control.fetches).toEqual([{ botId: "bot-1" }]);
      expect(store.error).toBe("");
      expect(store.offline).toBe(false);
    } finally {
      store.close();
    }
  });

  it("refreshes the same group and leaves a closed chat closed", () => {
    const store = ready("group-1");
    try {
      shown(store);
      expect(deps.control.fetches).toEqual([{ groupId: "group-1" }]);
    } finally {
      store.close();
    }
    deps.control.fetches = [];
    shown(store);
    expect(deps.control.fetches).toEqual([]);
    expect(store.snapshot).toBeNull();
  });
});
