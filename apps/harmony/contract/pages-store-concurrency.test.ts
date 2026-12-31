import { deferred, flush } from "@rakazo/core/test-async";
import { describe, expect, it } from "vitest";
import type { PageHost } from "./pages-context-test-support";
import { callPage, pageHarness, pageSummary } from "./pages-context-test-support";

async function openList(harness: ReturnType<typeof pageHarness>) {
  const page = Object.assign(harness.list(), { spaceId: "space-a" });
  const store = page.store as PageHost;
  const notify = () => {
    for (const listener of harness.control.signals) listener("pages");
  };
  const rename = (title: string) => {
    page.renamingId = pageSummary.id;
    page.renameDraft = title;
    return callPage(page, "commitRename");
  };
  const togglePin = () => callPage(page, "togglePin", (store.items as (typeof pageSummary)[])[0]);
  callPage(page, "aboutToAppear");
  await flush();
  return { page, store, notify, rename, togglePin };
}

describe("Pages overlapping reads and writes", () => {
  it.each(["pin", "rename"])(
    "reconciles a late %s without a signal when the unpin snapshot is still in flight",
    async (firstAction) => {
      const h = pageHarness();
      const first = deferred();
      const releaseRead = deferred();
      let server = pageSummary;
      let holdUnpinSnapshot = false;
      let capturedOldSnapshot = false;
      let committedFirst = false;
      const actions: unknown[] = [];
      h.control.handler = async ({ proc, input }) => {
        if (proc === "pages/list") {
          const snapshot = { items: [server], nextCursor: committedFirst ? "fresh" : "before" };
          if (holdUnpinSnapshot && !committedFirst) {
            capturedOldSnapshot = true;
            await releaseRead.promise;
          }
          return snapshot;
        }
        const order = actions.push(input.pinned ?? input.title);
        if (order === 1) await first.promise;
        const result =
          proc === "pages/pin"
            ? { ...server, pinned: Boolean(input.pinned) }
            : { ...server, title: String(input.title) };
        server = result;
        if (order === 1) committedFirst = true;
        else for (const listener of h.control.signals) listener("pages");
        return result;
      };

      const { page, store, rename, togglePin } = await openList(h);
      const pending = firstAction === "pin" ? togglePin() : rename("Renamed");
      await flush();
      await togglePin();
      await flush();
      expect(store.items).toMatchObject([{ pinned: true }]);
      await togglePin();
      await flush();
      expect(actions).toEqual([firstAction === "pin" ? true : "Renamed", true, false]);
      expect(store.items).toMatchObject([{ pinned: false }]);
      holdUnpinSnapshot = true;
      const reading = callPage(store, "load");
      await flush();
      expect(capturedOldSnapshot).toBe(true);
      expect(store.loading).toBe(true);
      first.resolve();
      await flush();
      expect(committedFirst).toBe(true);
      releaseRead.resolve();
      await Promise.all([pending, reading]);
      await flush();
      expect(store.items).toMatchObject([server]);
      expect(store).toMatchObject({ nextCursor: "fresh", error: "", loading: false });
      expect(page.problem).toBe("");
      callPage(page, "aboutToDisappear");
    },
  );
});

describe.each(["route", "selection"])("Pages returning to A via %s", (scope) => {
  it.each(["success", "failure", "auth"])(
    "keeps the new write when the old %s continuation finishes first",
    async (end) => {
      const h = pageHarness();
      h.control.space = "space-a";
      const oldReply = deferred<unknown>();
      const oldToken = deferred<string>();
      const nextWrite = deferred();
      const releaseRead = deferred();
      const obsolete = { ...pageSummary, title: "Obsolete" };
      let server = pageSummary;
      let captureOldList = false;
      let capturedOldList = false;
      h.control.handler = async ({ proc, input, context }) => {
        if (proc === "pages/rename") {
          if (input.title === obsolete.title) return oldReply.promise;
          await nextWrite.promise;
          server = { ...server, title: String(input.title) };
          return server;
        }
        expect(proc).toBe("pages/list");
        if (context.headers["x-rakazo-space-id"] === "space-c") {
          return { items: [{ ...pageSummary, id: "c1" }], nextCursor: "c2" };
        }
        const snapshot = {
          items: [server],
          nextCursor: server.title === "Updated" ? "new" : "old",
        };
        if (captureOldList) {
          captureOldList = false;
          capturedOldList = true;
          await releaseRead.promise;
        }
        return snapshot;
      };
      const { page, store, rename, notify } = await openList(h);
      const loadToken = h.control.loadToken;
      if (end === "auth") h.control.loadToken = () => oldToken.promise;
      const old = rename(obsolete.title);
      await flush();
      h.control.loadToken = loadToken;
      if (end === "success") server = obsolete;
      if (scope === "route") {
        page.spaceId = "space-c";
        callPage(page, "onScopeChange");
        await flush();
        expect(store.items).toMatchObject([{ id: "c1" }]);
        page.spaceId = "space-a";
        callPage(page, "onScopeChange");
        await flush();
      } else {
        h.control.space = "space-c";
        h.control.selection++;
        h.control.space = "space-a";
        h.control.selection++;
        await callPage(store, "load", true);
      }
      const writes = store.pendingWrites as Map<string, unknown> | Set<unknown>;
      const before = new Set(writes.values());
      const pending = rename("Updated");
      await flush();
      const currentWrite = [...writes.values()].find((write) => !before.has(write));
      expect(currentWrite).toBeDefined();
      if (end === "success") oldReply.resolve(obsolete);
      else if (end === "failure") oldReply.reject(new Error("unavailable"));
      else oldToken.resolve("fake-token");
      await old;
      expect([...writes.values()]).toContain(currentWrite);
      expect(page.problem).toBe("");
      expect(
        h.control.calls
          .filter(({ proc }) => proc === "pages/rename")
          .map(({ input }) => input.title),
      ).toEqual(end === "auth" ? ["Updated"] : ["Obsolete", "Updated"]);
      captureOldList = true;
      notify();
      await flush();
      expect(capturedOldList).toBe(true);
      nextWrite.resolve();
      await flush();
      expect(server.title).toBe("Updated");
      releaseRead.resolve();
      await pending;
      await flush();
      expect(store.items).toMatchObject([server]);
      expect(store).toMatchObject({ nextCursor: "new", error: "", loading: false });
      expect(page.problem).toBe("");
      callPage(page, "aboutToDisappear");
    },
  );
});
