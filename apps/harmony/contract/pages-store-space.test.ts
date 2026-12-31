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
    expect(store.items).toMatchObject([{ pinned: true }, { pinned: true }]);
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
    for (const name of [
      "PagePage",
      "PagesPage",
      "PageReviewPage",
      "PageSharePage",
      "SharedPagesPage",
    ]) {
      const params = destinations.split(`${name}({`)[1]?.split("})")[0];
      expect(params).toMatch(/spaceId: route\??\.spaceId/);
    }
  });
});
