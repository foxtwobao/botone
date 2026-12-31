import { uniquePages } from "@rakazo/core";
import { deferred, flush } from "@rakazo/core/test-async";
import { describe, expect, it } from "vitest";
import type { PageCall, PageHost } from "./pages-context-test-support";
import { callPage, pageHarness, sourceText } from "./pages-context-test-support";

const summary = {
  id: "page-1",
  title: "Weekly dashboard",
  botId: "bot-1",
  groupId: null,
  visibility: "private",
  currentVersion: 2,
  pinned: false,
  chatPinned: false,
  icon: null,
  iconColor: null,
  createdAt: "2026-12-01T08:00:00.000Z",
  updatedAt: "2026-12-30T08:00:00.000Z",
};
const detail = {
  ...summary,
  version: 2,
  code: "page",
  images: {},
  abilities: ["ask"],
  owner: { name: "Ada", image: null },
  shareUrl: null,
};
const review = { ...detail, owner: true, canRequestRevision: true };
const list = { items: [summary], nextCursor: "older" };
const spaceOf = (call: PageCall) => call.context.headers["x-rakazo-space-id"];

function open(host: PageHost, spaceId = "space-a"): PageHost {
  return Object.assign(host, { spaceId, pageId: summary.id });
}

function startListAction(page: PageHost, method: string) {
  if (method === "commitRename") {
    page.renamingId = summary.id;
    page.renameDraft = "Renamed";
    return callPage(page, method);
  }
  if (method === "load" || method === "loadMore") return callPage(page.store as PageHost, method);
  return callPage(page, method, summary);
}

const mutations = ["commitRename", "togglePin", "remove"];

describe("Pages async ownership", () => {
  it.each(["load", "loadMore", ...mutations])(
    "keeps C intact when the route switches between A's response and %s writing it back",
    async (method) => {
      // Step across promise continuations, not a wall clock.
      for (let turn = 0; turn <= 6; turn++) {
        const h = pageHarness();
        const page = open(h.list());
        const store = page.store as PageHost;
        h.control.handler = async () => list;
        callPage(page, "aboutToAppear");
        await flush();
        const a = deferred<unknown>();
        const c = deferred<unknown>();
        h.control.handler = (call) => (spaceOf(call) === "space-a" ? a.promise : c.promise);
        const pending = startListAction(page, method);
        await flush();
        expect(h.control.calls.map(spaceOf)).toEqual(["space-a", "space-a"]);
        if (mutations.includes(method)) a.reject(new Error("forbidden"));
        else a.resolve({ items: [{ ...summary, id: "a-late" }], nextCursor: "a3" });
        for (let step = 0; step < turn; step++) await Promise.resolve();
        page.spaceId = "space-c";
        callPage(page, "onScopeChange");
        await pending;
        await flush();
        expect(store, `turn ${turn}`).toMatchObject({
          loading: true,
          items: [],
          nextCursor: "",
          error: "",
          actionError: "",
        });
        expect(page.problem, `turn ${turn}`).toBe("");
        expect(h.control.calls.slice(2).map(spaceOf)).toEqual(["space-c"]);
        c.resolve({ items: [{ ...summary, id: "c1" }], nextCursor: "c2" });
        await flush();
        expect(store).toMatchObject({ items: [{ id: "c1" }], nextCursor: "c2", loading: false });
        callPage(page, "aboutToDisappear");
      }
    },
  );

  it.each(mutations)("applies a successful %s only to its own rows", async (method) => {
    for (const change of ["route", "selection", "stop", "current"]) {
      const h = pageHarness();
      const page = open(h.list());
      const store = page.store as PageHost;
      const gate = deferred<unknown>();
      h.control.handler = ({ proc }) =>
        proc === "pages/list" ? Promise.resolve(list) : gate.promise;
      callPage(page, "aboutToAppear");
      await flush();
      const pending = startListAction(page, method);
      await flush();
      expect(h.control.calls.map(spaceOf)).toEqual(["space-a", "space-a"]);
      if (change === "selection") h.control.selection++;
      if (change === "stop") callPage(page, "aboutToDisappear");
      if (change === "route") {
        page.spaceId = "space-c";
        callPage(page, "onScopeChange");
        await flush();
      }
      const updated =
        method === "togglePin" ? { ...summary, pinned: true } : { ...summary, title: "Renamed" };
      gate.resolve(method === "remove" ? { ok: true } : updated);
      await pending;
      const expected = method === "remove" ? [] : [updated];
      expect(store.items, change).toMatchObject(change === "current" ? expected : [summary]);
      expect(page.problem).toBe("");
    }
  });

  it.each([
    ["commitRename", "togglePin"],
    ["togglePin", "commitRename"],
    ["commitRename", "commitRename"],
    ["togglePin", "togglePin"],
  ])(
    "keeps the newer rows when %s's answer arrives after a refresh and %s",
    async (first, second) => {
      for (const delayed of [false, true]) {
        const h = pageHarness();
        h.control.space = "space-a";
        const page = open(h.list());
        const store = page.store as PageHost;
        const held = deferred<Record<string, unknown>>();
        let server: Record<string, unknown> = { ...summary };
        let answer: Record<string, unknown> = {};
        let writes = 0;
        h.control.handler = (call) => {
          if (call.proc === "pages/list")
            return Promise.resolve({ items: [server], nextCursor: "" });
          writes += 1;
          server =
            call.proc === "pages/rename"
              ? {
                  ...server,
                  title: call.input.title,
                  updatedAt: `2026-12-30T0${writes}:00:00.000Z`,
                }
              : { ...server, pinned: call.input.pinned };
          if (writes === 1) answer = server;
          // The server signals before it answers, so each write refreshes the list first.
          for (const signal of h.control.signals) signal("pages");
          return writes === 1 && delayed ? held.promise : Promise.resolve(server);
        };
        callPage(page, "aboutToAppear");
        await flush();
        const act = (method: string, step: number): unknown => {
          if (method === "togglePin") return callPage(page, method, store.items[0]);
          page.renamingId = summary.id;
          page.renameDraft = `Renamed ${step}`;
          return callPage(page, "commitRename");
        };
        const pending = act(first, 1);
        await flush();
        expect(store.items).toMatchObject([server]);
        await act(second, 2);
        await flush();
        expect(writes).toBe(2);
        const newest = store.items;
        expect(newest).toMatchObject([server]);
        held.resolve(answer);
        await pending;
        await flush();
        expect(store.items, delayed ? "delayed" : "in order").toEqual(newest);
        const rpcCalls = [
          "pages/list",
          `pages/${first === "commitRename" ? "rename" : "pin"}`,
          "pages/list",
          `pages/${second === "commitRename" ? "rename" : "pin"}`,
          "pages/list",
        ];
        if (delayed && first === second) rpcCalls.push("pages/list");
        expect(h.control.calls.map(({ proc }) => proc)).toEqual(rpcCalls);
        expect(new Set(h.control.calls.map(spaceOf))).toEqual(new Set(["space-a"]));
        expect(store.nextCursor).toBe("");
        expect(page.problem).toBe("");
        expect(store.error).toBe("");
        callPage(page, "aboutToDisappear");
      }
    },
  );

  it.each(["rename", "remove"])("still applies a late %s no newer row replaced", async (method) => {
    const h = pageHarness();
    const page = open(h.list());
    const store = page.store as PageHost;
    const gate = deferred<unknown>();
    h.control.handler = ({ proc, input }) =>
      proc === "pages/list"
        ? Promise.resolve(
            input.cursor ? { items: [{ ...summary, id: "older" }], nextCursor: "" } : list,
          )
        : gate.promise;
    callPage(page, "aboutToAppear");
    await flush();
    const pending =
      method === "rename"
        ? callPage(store, "rename", summary.id, "Renamed")
        : callPage(store, "remove", summary.id);
    await flush();
    // Appending older rows replaces nothing; neither does a list the server read before the delete.
    if (method === "rename") await callPage(store, "loadMore");
    else {
      for (const signal of h.control.signals) signal("pages");
      await flush();
      expect(store.items).toMatchObject([summary]);
    }
    gate.resolve(method === "remove" ? { ok: true } : { ...summary, title: "Renamed" });
    await pending;
    expect(store.items).toMatchObject(
      method === "remove" ? [] : [{ id: summary.id, title: "Renamed" }, { id: "older" }],
    );
    callPage(page, "aboutToDisappear");
  });

  it.each(mutations)(
    "still reports a current %s failure after paging or a refresh",
    async (method) => {
      for (const change of ["paginate", "signal", "unchanged"]) {
        const h = pageHarness();
        const page = open(h.list());
        const store = page.store as PageHost;
        const gate = deferred<unknown>();
        h.control.handler = async ({ proc, input }) => {
          if (proc !== "pages/list") return gate.promise;
          return input.cursor ? { items: [{ ...summary, id: "a2" }], nextCursor: "a3" } : list;
        };
        callPage(page, "aboutToAppear");
        await flush();
        const pending = startListAction(page, method);
        await flush();
        expect(h.control.calls).toHaveLength(2);
        if (change === "paginate") await callPage(store, "loadMore");
        if (change === "signal") for (const signal of h.control.signals) signal("pages");
        await flush();
        const before = h.control.calls.length;
        expect(before).toBe(change === "unchanged" ? 2 : 3);
        gate.reject(new Error("forbidden"));
        await pending;
        await flush();
        expect(page.problem, change).not.toBe("");
        expect(h.control.calls).toHaveLength(before);
        expect(store.nextCursor).toBe(change === "paginate" ? "a3" : "older");
        callPage(page, "aboutToDisappear");
      }
    },
  );

  it.each(["store", "page", "review", "share", "shared", "commitRename", "copyLink"] as const)(
    "checks ownership even if %s cannot finish capturing its context",
    async (kind) => {
      for (const change of ["session", "server", "selection", "selection-error", "current"]) {
        const h = pageHarness();
        const action = kind === "commitRename" || kind === "copyLink";
        const host = action ? h.list() : open(h[kind]());
        if (action) {
          h.control.handler = async () => list;
          callPage(host, "aboutToAppear");
          await flush();
          expect(h.control.calls.map(spaceOf)).toEqual(["space-b"]);
        }
        const token = deferred<string>();
        h.control.loadToken = () => token.promise;
        const pending = action ? startListAction(host, kind) : callPage(host, "load");
        await flush();
        if (change === "session") {
          h.control.session++;
          h.control.space = "space-c";
        }
        if (change === "server") h.control.apiBase = "https://example.com";
        if (change === "selection" || change === "selection-error") h.control.selection++;
        if (change === "current" || change === "selection-error")
          token.reject(new Error("unavailable"));
        else token.resolve("fake-token");
        await pending;
        await flush();
        const error = action ? host.problem : host.error;
        if (change === "current") expect(error).not.toBe("");
        else expect(error, change).toBe("");
        expect(h.control.calls).toHaveLength(action ? 1 : 0);
      }
    },
  );

  it.each(["copy", "open", "share"])(
    "only shows native %s failures in the originating selection",
    async (action) => {
      for (const change of ["selection", "current"]) {
        const h = pageHarness();
        const page = open(h.share());
        page.getUIContext = () => ({ getHostContext: () => ({}) });
        h.control.handler = async () => ({
          ...detail,
          visibility: "link",
          shareUrl: "https://example.com/page",
        });
        await callPage(page, "load");
        const gate = deferred<boolean>();
        const calls: string[] = [];
        h.control.nativeLink = (kind) => {
          calls.push(kind);
          return gate.promise;
        };
        const pending = callPage(page, "linkAction", action);
        await flush();
        expect(calls).toEqual([action]);
        if (change === "selection") h.control.selection++;
        if (action === "share") gate.reject(new Error("dismissed"));
        else gate.resolve(false);
        await pending;
        if (change === "selection") expect(page.error).toBe("");
        else expect(page.error).not.toBe("");
      }
    },
  );
});

describe("Pages write recovery and cursor overlap", () => {
  it.each(["same row", "different rows"])(
    "recovers overlapping renames on %s when the last signal is lost",
    async (pair) => {
      for (const notifyFirst of [true, false]) {
        const h = pageHarness();
        const page = open(h.list());
        const store = page.store as PageHost;
        const server = [
          { ...summary, id: "x", title: "X" },
          { ...summary, id: "y", title: "Y" },
        ];
        const gates = [deferred(), deferred()];
        let started = 0;
        let committed = 0;
        h.control.handler = async ({ proc, input }) => {
          if (proc === "pages/list") return { items: [...server], nextCursor: "next" };
          await gates[started++]!.promise;
          const index = server.findIndex((row) => row.id === input.pageId);
          const updated = { ...server[index]!, title: String(input.title) };
          server[index] = updated;
          if (++committed === 1 && notifyFirst) {
            for (const signal of h.control.signals) signal("pages");
          }
          return updated;
        };
        callPage(page, "aboutToAppear");
        await flush();
        const rename = (id: string, title: string) => {
          page.renamingId = id;
          page.renameDraft = title;
          return callPage(page, "commitRename");
        };
        const same = pair === "same row";
        const pending = [rename("x", "X1"), same ? rename("x", "X2") : rename("y", "Y1")];
        await flush();
        expect(started).toBe(2);
        for (const index of same ? [0, 1] : [1, 0]) {
          gates[index]!.resolve();
          await pending[index];
          await flush();
        }
        expect(store.items).toMatchObject(server);
        expect(store).toMatchObject({ error: "", nextCursor: "next" });
        expect(page.problem).toBe("");
        expect(h.control.calls.map(spaceOf).every((id) => id === "space-a")).toBe(true);
        const reads = h.control.calls.filter(({ proc }) => proc === "pages/list");
        // A read that included X1 or an earlier write to X needs a single reconciliation for X2.
        expect(reads).toHaveLength(notifyFirst ? 3 : same ? 2 : 1);
        callPage(page, "aboutToDisappear");
      }
    },
  );

  it.each(["route", "selection", "new read", "stop", "read error"])(
    "guards the recovery read on %s",
    async (change) => {
      const h = pageHarness();
      const page = open(h.list());
      const store = page.store as PageHost;
      const pin = deferred<unknown>();
      const recovery = deferred<unknown>();
      const renamed = { ...summary, title: "X1" };
      h.control.handler = async ({ proc }) => (proc === "pages/pin" ? pin.promise : list);
      callPage(page, "aboutToAppear");
      await flush();
      const pending = callPage(page, "togglePin", summary);
      await flush();
      h.control.handler = async () => ({ items: [renamed], nextCursor: "before" });
      for (const signal of h.control.signals) signal("pages");
      await flush();
      h.control.handler = () => recovery.promise;
      pin.resolve({ ...summary, pinned: true });
      await flush();
      expect(h.control.calls.map(({ proc }) => proc)).toEqual([
        "pages/list",
        "pages/pin",
        "pages/list",
        "pages/list",
      ]);
      expect(spaceOf(h.control.calls.at(-1)!)).toBe("space-a");
      expect(store.items).toMatchObject([renamed]);
      h.control.handler = async () => ({
        items: [{ ...summary, id: "latest" }],
        nextCursor: "latest-cursor",
      });
      if (change === "route") {
        page.spaceId = "space-c";
        callPage(page, "onScopeChange");
      } else if (change === "selection") h.control.selection++;
      else if (change === "stop") callPage(page, "aboutToDisappear");
      else if (change === "new read") await callPage(store, "load");
      if (change === "read error") recovery.reject(new Error("unavailable"));
      else recovery.resolve({ items: [{ ...summary, id: "late" }], nextCursor: "late" });
      await pending;
      await flush();
      const reloaded = change === "route" || change === "new read";
      expect(store.items).toMatchObject(reloaded ? [{ id: "latest" }] : [renamed]);
      expect(store.nextCursor).toBe(reloaded ? "latest-cursor" : "before");
      expect(store.error).toBe(change === "read error" ? "failed" : "");
      expect(h.control.calls).toHaveLength(reloaded ? 5 : 4);
      expect(page.problem).toBe("");
      callPage(page, "aboutToDisappear");
    },
  );

  it.each(["refresh", "pagination"])(
    "recovers a successful write while a %s read is still pending",
    async (read) => {
      const h = pageHarness();
      const page = open(h.list());
      const store = page.store as PageHost;
      const write = deferred<unknown>();
      const oldRead = deferred<unknown>();
      const renamed = { ...summary, title: "Renamed" };
      h.control.handler = async ({ proc }) => (proc === "pages/rename" ? write.promise : list);
      callPage(page, "aboutToAppear");
      await flush();
      const pending = startListAction(page, "commitRename");
      await flush();
      h.control.handler = () => oldRead.promise;
      const reading = callPage(
        store,
        read === "refresh" ? "load" : "loadMore",
        ...(read === "refresh" ? [true] : []),
      );
      await flush();
      h.control.handler = async () => ({ items: [renamed], nextCursor: "committed" });
      write.resolve(renamed);
      await flush();
      const older = { ...summary, id: "older" };
      oldRead.resolve(read === "refresh" ? list : { items: [summary, older], nextCursor: "more" });
      await reading;
      await pending;
      if (read === "refresh") {
        expect(store.items).toMatchObject([renamed]);
        expect(store.nextCursor).toBe("committed");
        expect(h.control.calls.map(({ proc }) => proc)).toEqual([
          "pages/list",
          "pages/rename",
          "pages/list",
          "pages/list",
        ]);
      } else {
        expect(store.items).toMatchObject([renamed, older]);
        expect(store.nextCursor).toBe("more");
        expect(h.control.calls).toHaveLength(3);
      }
      callPage(page, "aboutToDisappear");
    },
  );

  it.each(["lost", "delivered"])(
    "keeps Y deleted when X's recovery arrives late and the delete signal is %s",
    async (signal) => {
      const h = pageHarness();
      const page = open(h.list());
      const store = page.store as PageHost;
      const y = { ...summary, id: "y", title: "Y" };
      const renamed = { ...summary, title: "Renamed" };
      const server = [summary, y];
      const reply = deferred();
      const remove = deferred();
      const refresh = deferred();
      const recovery = deferred();
      let reads = 0;
      h.control.handler = async ({ proc }) => {
        if (proc === "pages/list") {
          const snapshot = { items: [...server], nextCursor: `cursor-${++reads}` };
          if (reads === 2) await refresh.promise;
          else if (reads === 3) await recovery.promise;
          return snapshot;
        }
        if (proc === "pages/rename") server[0] = renamed;
        else {
          await remove.promise;
          server.pop();
        }
        if (proc === "pages/rename" || signal === "delivered") {
          for (const notify of h.control.signals) notify("pages");
        }
        if (proc === "pages/rename") await reply.promise;
        return proc === "pages/rename" ? renamed : { ok: true };
      };
      callPage(page, "aboutToAppear");
      await flush();
      const editing = startListAction(page, "commitRename");
      const deleting = callPage(page, "remove", y);
      await flush();
      expect(reads).toBe(2);
      reply.resolve();
      await flush();
      expect(reads).toBe(3);
      refresh.resolve();
      await flush();
      remove.resolve();
      await deleting;
      await flush();
      expect(store.items).not.toContainEqual(expect.objectContaining({ id: y.id }));
      recovery.resolve();
      await editing;
      expect(store.items).toMatchObject([renamed]);
      expect(store.nextCursor).toBe(signal === "lost" ? "cursor-3" : "cursor-4");
      expect(store.error).toBe("");
      expect(page.problem).toBe("");
      await callPage(store, "load");
      expect(store.items).toMatchObject([renamed]);
      server.push({ ...y, title: "Recreated" });
      await callPage(store, "load");
      expect(store.items).toMatchObject(server);
      callPage(page, "aboutToDisappear");
    },
  );

  it("excludes a confirmed deletion from an overlapping cursor page but keeps the other rows", async () => {
    const h = pageHarness();
    const store = h.store();
    const more = deferred<unknown>();
    const older = { ...summary, id: "older" };
    h.control.handler = async ({ proc, input }) => {
      if (proc === "pages/remove") return { ok: true };
      return input.cursor ? more.promise : list;
    };
    await callPage(store, "load");
    const reading = callPage(store, "loadMore");
    await flush();
    await callPage(store, "remove", summary.id);
    more.resolve({ items: [summary, older], nextCursor: "next" });
    await reading;
    expect(store.items).toMatchObject([older]);
    expect(store.nextCursor).toBe("next");
  });

  it.each(["togglePin", "commitRename"])(
    "reconciles %s committed after a later pin and unpin even if the final signal is lost",
    async (action) => {
      for (const notifyLast of [true, false]) {
        const h = pageHarness();
        const page = open(h.list());
        const store = page.store as PageHost;
        const first = deferred();
        let server = summary;
        let writes = 0;
        h.control.handler = async ({ proc, input }) => {
          if (proc === "pages/list") return { items: [server], nextCursor: "next" };
          const held = ++writes === 1;
          if (held) await first.promise;
          server =
            proc === "pages/rename"
              ? { ...server, title: String(input.title) }
              : { ...server, pinned: Boolean(input.pinned) };
          if (!held || notifyLast) {
            for (const notify of h.control.signals) notify("pages");
            await flush();
          }
          return server;
        };
        callPage(page, "aboutToAppear");
        await flush();
        const late = startListAction(page, action);
        await flush();
        const toggle = () => callPage(page, "togglePin", (store.items as (typeof summary)[])[0]);
        await toggle();
        expect(store.items).toMatchObject([{ pinned: true }]);
        await toggle();
        expect(store.items).toMatchObject([{ pinned: false }]);
        first.resolve();
        await late;
        const pins = h.control.calls.filter(({ proc }) => proc === "pages/pin");
        expect(pins.map(({ input }) => input.pinned)).toEqual(
          action === "togglePin" ? [true, true, false] : [true, false],
        );
        expect(store.items).toMatchObject([server]);
        expect(store).toMatchObject({ nextCursor: "next", error: "" });
        expect(page.problem).toBe("");
        expect(h.control.calls.filter(({ proc }) => proc === "pages/list")).toHaveLength(6);
        callPage(page, "aboutToDisappear");
      }
    },
  );

  it.each(["same", "different"])(
    "keeps the first row for duplicate IDs with %s fields and advances the cursor",
    async (fields) => {
      const h = pageHarness();
      const store = h.store();
      const duplicate =
        fields === "same" ? { ...summary } : { ...summary, title: "Stale", pinned: true };
      const next = { ...summary, id: "page-2" };
      h.control.handler = async ({ input }) =>
        input.cursor ? { items: [duplicate, next, next], nextCursor: "next" } : list;
      await callPage(store, "load");
      await callPage(store, "loadMore");
      expect(store.items).toMatchObject(uniquePages([summary, duplicate, next, next]));
      expect(store.nextCursor).toBe("next");
    },
  );

  it.each(["local", "external"])(
    "keeps 31 distinct pages when a %s unpin moves the oldest past the cursor",
    async (source) => {
      const h = pageHarness();
      const page = open(h.list());
      const store = page.store as PageHost;
      const rows = Array.from({ length: 31 }, (_, index) => ({
        ...summary,
        id: `demo-${index}`,
        updatedAt: new Date(Date.UTC(2026, 0, 31 - index)).toISOString(),
      }));
      const oldest = rows[30]!;
      const pinned = { ...oldest, pinned: true };
      h.control.handler = async ({ proc, input }) => {
        if (proc === "pages/pin") return oldest;
        return input.cursor
          ? { items: rows.slice(29), nextCursor: null }
          : { items: [pinned, ...rows.slice(0, 29)], nextCursor: "after-28" };
      };
      callPage(page, "aboutToAppear");
      await flush();
      expect(store.items).toHaveLength(30);
      if (source === "local") await callPage(page, "togglePin", pinned);
      const existing = store.items as (typeof summary)[];
      await callPage(store, "loadMore");
      const actual = store.items as (typeof summary)[];
      expect(actual).toHaveLength(31);
      expect(actual).toEqual(
        expect.arrayContaining(
          uniquePages([...existing, ...rows.slice(29)]).map((row) => expect.objectContaining(row)),
        ),
      );
      expect(actual.filter(({ id }) => id === oldest.id)).toMatchObject([
        source === "local" ? oldest : pinned,
      ]);
      expect(store.nextCursor).toBe("");
      expect(h.control.calls.at(-1)?.input.cursor).toBe("after-28");
      callPage(page, "aboutToDisappear");
    },
  );
});

describe("Pages retain the route Space independently of the selected Space", () => {
  it("pins list, cursor, copy and mutations to A and accepts the result while B is selected", async () => {
    const h = pageHarness();
    const page = open(h.list());
    h.control.handler = async ({ proc }) => {
      if (proc === "pages/list") return list;
      if (proc === "pages/get")
        return { ...detail, visibility: "link", shareUrl: "https://example.com/page" };
      return { ...summary, pinned: true };
    };
    callPage(page, "aboutToAppear");
    await flush();
    const store = page.store as PageHost;
    expect(store.items).toMatchObject([{ id: "page-1" }]);
    await callPage(store, "loadMore");
    expect(h.control.calls[1]?.input.cursor).toBe("older");
    await callPage(page, "copyLink", summary);
    await callPage(store, "rename", summary.id, "New");
    await callPage(store, "pin", summary.id, true);
    expect(store.items).toMatchObject([{ id: summary.id, pinned: true }]);
    await callPage(store, "remove", summary.id);
    expect(store.items).toEqual([]);
    expect(h.control.calls.map(({ proc }) => proc)).toEqual([
      "pages/list",
      "pages/list",
      "pages/get",
      "pages/rename",
      "pages/pin",
      "pages/remove",
    ]);
    expect(new Set(h.control.calls.map(spaceOf))).toEqual(new Set(["space-a"]));
    expect(h.control.space).toBe("space-b");
    callPage(page, "aboutToDisappear");
  });

  it("discards an actual pending list result after changing route or reselecting the same Space", async () => {
    for (const change of ["route", "selection"]) {
      const h = pageHarness();
      const store = h.store();
      callPage(store, "setScope", "", "", "space-a");
      const gate = deferred<typeof list>();
      h.control.handler = () => gate.promise;
      const pending = callPage(store, "load", true);
      await flush();
      expect(h.control.calls.map(spaceOf)).toEqual(["space-a"]);
      if (change === "route") callPage(store, "setScope", "", "", "space-c");
      else h.control.selection += 1;
      gate.resolve(list);
      await pending;
      expect(store.items).toEqual([]);
      expect(store.nextCursor).toBe("");
    }
  });

  it("keeps C's list, cursor and request count when A's write is rejected late", async () => {
    const h = pageHarness();
    const page = open(h.list());
    const store = page.store as PageHost;
    const pageOf = (cursor: unknown) =>
      cursor
        ? { items: [{ ...summary, id: "c2" }], nextCursor: "c3" }
        : { items: [{ ...summary, id: "c1" }], nextCursor: "c2" };
    h.control.handler = async (call) => {
      if (call.proc === "pages/list")
        return spaceOf(call) === "space-a" ? list : pageOf(call.input.cursor);
      return { ...summary, title: "Renamed" };
    };
    callPage(page, "aboutToAppear");
    await flush();
    expect(store.items).toMatchObject([{ id: summary.id }]);
    const gate = deferred<unknown>();
    h.control.handler = async (call) => {
      if (call.proc === "pages/rename") return gate.promise;
      return spaceOf(call) === "space-a" ? list : pageOf(call.input.cursor);
    };
    page.renamingId = summary.id;
    page.renameDraft = "Renamed";
    const pending = callPage(page, "commitRename");
    await flush();
    expect(h.control.calls.at(-1)).toMatchObject({ proc: "pages/rename" });
    expect(spaceOf(h.control.calls.at(-1)!)).toBe("space-a");
    page.spaceId = "space-c";
    callPage(page, "onScopeChange");
    await flush();
    await callPage(store, "loadMore");
    expect(store.items).toMatchObject([{ id: "c1" }, { id: "c2" }]);
    expect(store.nextCursor).toBe("c3");
    const before = h.control.calls.length;
    gate.reject(new Error("forbidden"));
    await pending;
    expect(store.items).toMatchObject([{ id: "c1" }, { id: "c2" }]);
    expect(store.nextCursor).toBe("c3");
    expect(page.problem).toBe("");
    expect(store.actionError).toBe("");
    expect(h.control.calls).toHaveLength(before);
    for (const signal of h.control.signals) signal("pages");
    await flush();
    expect(h.control.calls.slice(before).map(({ proc }) => proc)).toEqual(["pages/list"]);
    expect(h.control.calls.slice(before).map(spaceOf)).toEqual(["space-c"]);
    callPage(page, "aboutToDisappear");
  });

  it("swallows a rejected list mutation whose scope moved on", async () => {
    for (const method of ["rename", "pin", "remove"]) {
      for (const change of ["route", "selection"]) {
        const h = pageHarness();
        const store = h.store();
        callPage(store, "setScope", "", "", "space-a");
        const gate = deferred<unknown>();
        h.control.handler = () => gate.promise;
        const pending = callPage(
          store,
          method,
          summary.id,
          method === "rename" ? "New" : true,
        ) as Promise<unknown>;
        await flush();
        expect(h.control.calls.map(({ proc }) => proc)).toEqual([`pages/${method}`]);
        if (change === "route") callPage(store, "setScope", "", "", "space-c");
        else h.control.selection += 1;
        gate.reject(new Error("forbidden"));
        await expect(pending).resolves.toBeUndefined();
        expect(h.control.calls).toHaveLength(1);
        expect(store.items).toEqual([]);
        expect(store.actionError).toBe("");
      }
    }
  });

  it("writes no error for a late 403 after the Space selection changed", async () => {
    for (const kind of ["store", "page", "review", "share", "shared"] as const) {
      const h = pageHarness();
      const host = kind === "store" ? h.store() : open(h[kind]());
      if (kind === "store") callPage(host, "setScope", "", "", "space-a");
      const gate = deferred<unknown>();
      h.control.handler = () => gate.promise;
      const pending = callPage(host, "load", ...(kind === "store" ? [true] : []));
      await flush();
      expect(h.control.calls).toHaveLength(1);
      expect(spaceOf(h.control.calls[0]!)).toBe("space-a");
      h.control.selection += 1;
      gate.reject(new Error("forbidden"));
      await pending;
      expect(host.error).toBe("");
      expect(host.actionError ?? "").toBe("");
      expect(host.commentError ?? "").toBe("");
    }
  });

  it("uses the viewer for pin, ask, routine lookup and execution, review and share navigation", async () => {
    for (const viewer of [undefined, "space-viewer"]) {
      const h = pageHarness();
      const page = open(h.page());
      const routes: Array<{ name: string; spaceId: string }> = [];
      page.stack = {
        pushPathByName: (name: string, route: { spaceId: string }) =>
          routes.push({ name, spaceId: route.spaceId }),
      };
      h.control.handler = async ({ proc }) => {
        if (proc === "pages/get") return { ...detail, viewerSpaceId: viewer };
        if (proc === "pages/routineAction") return { name: "Daily", revision: "a".repeat(64) };
        return { ...summary, pinned: true };
      };
      page.showNotice = () => {};
      page.confirmRoutine = () => {};
      await callPage(page, "load");
      expect(page.error).toBe("");
      expect(page.detail).toMatchObject({ id: "page-1" });
      await callPage(page, "setPin", "sidebar", true);
      expect(page.pinned).toBe(true);
      callPage(page, "askBot", { id: "a1", text: "total?" }, () => {});
      callPage(page, "requestRoutine", "daily");
      await flush();
      await callPage(page, "runRoutine", page.detail, "daily", "a".repeat(64));
      callPage(page, "openReview");
      callPage(page, "openShare");
      const expected = viewer ?? "space-a";
      expect(h.control.calls.map(({ proc }) => proc)).toEqual([
        "pages/get",
        "pages/pin",
        "pages/routineAction",
        "routines/runFromPage",
      ]);
      expect(h.control.calls.map(spaceOf)).toEqual(["space-a", expected, expected, expected]);
      expect(h.control.streams.map(({ proc }) => proc)).toEqual(["pages/ask"]);
      expect(h.control.streams.map(spaceOf)).toEqual([expected]);
      expect(routes).toEqual([
        { name: "pageReview", spaceId: expected },
        { name: "pageShare", spaceId: expected },
      ]);
      h.control.selection += 1;
      await callPage(page, "setPin", "sidebar", false);
      expect(h.control.calls).toHaveLength(4);
      callPage(page, "leave");
    }
  });

  it("uses the selected Space for an unbound widget rather than the URL Space", async () => {
    const h = pageHarness();
    h.control.handler = async () => detail;
    const page = open(h.page());
    page.widgetOpen = "widget";
    await callPage(page, "load");
    await callPage(page, "setPin", "sidebar", true);
    expect(h.control.calls.map(spaceOf)).toEqual(["space-b", "space-b"]);
  });

  it("loads review comments and writes only in the Space forwarded by navigation", async () => {
    const h = pageHarness();
    const host = open(h.review());
    h.control.handler = async ({ proc }) => (proc === "pageReviews/get" ? review : { items: [] });
    await callPage(host, "load");
    expect(host.error).toBe("");
    expect(host.review).toMatchObject({ id: "page-1" });
    await callPage(
      host,
      "commentWrite",
      "pageReviews/resolve",
      { id: "comment-1" },
      { resolved: true },
    );
    expect(h.control.calls.map(({ proc }) => proc)).toEqual([
      "pageReviews/get",
      "pageReviews/comments",
      "pageReviews/resolve",
      "pageReviews/comments",
    ]);
    expect(new Set(h.control.calls.map(spaceOf))).toEqual(new Set(["space-a"]));
  });

  it("does not apply a late review or share response after a selection change", async () => {
    for (const kind of ["review", "share"] as const) {
      const h = pageHarness();
      const host = open(h[kind]());
      const gate = deferred<unknown>();
      h.control.handler = () => gate.promise;
      const pending = callPage(host, "load");
      await flush();
      expect(h.control.calls.map(spaceOf)).toEqual(["space-a"]);
      h.control.selection += 1;
      gate.resolve(kind === "review" ? review : detail);
      await pending;
      expect(host[kind === "review" ? "review" : "page"]).toBeNull();
      expect(h.control.calls).toHaveLength(1);
    }
  });

  it("uses A for share details, grants, changing visibility and reloading after each write", async () => {
    const h = pageHarness();
    const host = open(h.share());
    h.control.handler = async ({ proc }) => {
      if (proc === "pages/get") return { ...detail, visibility: "people" };
      if (proc === "pageReviews/grants")
        return [{ id: "grant-1", email: "guest@example.com", access: "view" }];
      return { ok: true };
    };
    await callPage(host, "load");
    expect(host.grants).toMatchObject([{ id: "grant-1" }]);
    await callPage(host, "grant", "guest@example.com", "edit");
    await callPage(host, "revoke", { id: "grant-1" });
    await callPage(host, "setVisibility", "private");
    expect(h.control.calls.map(({ proc }) => proc)).toEqual([
      "pages/get",
      "pageReviews/grants",
      "pageReviews/grant",
      "pages/get",
      "pageReviews/grants",
      "pageReviews/revoke",
      "pages/get",
      "pageReviews/grants",
      "pages/setVisibility",
      "pages/get",
      "pageReviews/grants",
    ]);
    expect(new Set(h.control.calls.map(spaceOf))).toEqual(new Set(["space-a"]));
  });

  it("drops an older page generation even with the same pinned Space", async () => {
    const h = pageHarness();
    const page = open(h.page());
    const first = deferred<unknown>();
    h.control.handler = () => first.promise;
    const pending = callPage(page, "load");
    await flush();
    expect(h.control.calls).toHaveLength(1);
    h.control.handler = async () => ({ ...detail, title: "Current" });
    await callPage(page, "load");
    first.resolve({ ...detail, title: "Old" });
    await pending;
    expect(page.title).toBe("Current");
  });

  it("uses the explicit Space for shared pages and chat pins but defaults unscoped reads to B", async () => {
    const h = pageHarness();
    h.control.handler = async ({ proc }) => (proc === "pageReviews/list" ? list : [summary]);
    const shared = open(h.shared());
    const routes: string[] = [];
    shared.stack = {
      pushPathByName: (_name: string, route: { spaceId: string }) => routes.push(route.spaceId),
    };
    await callPage(shared, "load");
    expect(shared.items).toMatchObject([{ id: summary.id }]);
    callPage(shared, "open", summary);
    expect(routes).toEqual(["space-a"]);
    const pins = open(h.pins());
    pins.botId = summary.botId;
    await callPage(pins, "load");
    expect(pins.chatPins).toMatchObject([{ id: summary.id }]);
    await callPage(h.pins(), "load");
    await callPage(h.store(), "load");
    expect(h.control.calls.map(({ proc }) => proc)).toEqual([
      "pageReviews/list",
      "pages/chatPins",
      "pins/list",
      "pages/list",
    ]);
    expect(h.control.calls.map(spaceOf)).toEqual(["space-a", "space-a", "space-b", "space-b"]);
  });

  it("keeps route Space on every native Pages destination", () => {
    const destinations = sourceText("pages/Index.ets");
    // biome-ignore format: keep this file under the Harmony line limit.
    for (const name of ["PagePage", "PagesPage", "PageReviewPage", "PageSharePage", "SharedPagesPage"]) {
      const params = destinations.split(`${name}({`)[1]?.split("})")[0];
      expect(params).toMatch(/spaceId: route\??\.spaceId/);
    }
  });
});
