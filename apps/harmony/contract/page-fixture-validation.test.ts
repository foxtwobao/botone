import { readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import {
  PageAskEventSchema,
  PageCollectionsTickSchema,
  PageSourceTickSchema,
} from "@rakazo/contracts";
import { appContract } from "@rakazo/contracts/app-contract";
import { deferred, flush } from "@rakazo/core/test-async";
import { beforeEach, describe, expect, it } from "vitest";
import {
  dispatchPagesSpike,
  PAGES_PROCEDURES,
  resetPagesFixture,
} from "../scripts/pages/fixture.mjs";

import { bridge, decoder, lists } from "./pages-port-test-support";

type Schema = { safeParse: (value: unknown) => { success: boolean } };

function procedure(path: string): { inputSchema?: Schema; outputSchema: Schema } {
  const value = path
    .split(".")
    .reduce<Record<string, unknown>>(
      (current, key) => current[key] as Record<string, unknown>,
      appContract as unknown as Record<string, unknown>,
    );
  return (value as { "~orpc": { inputSchema?: Schema; outputSchema: Schema } })["~orpc"];
}

function respond() {
  const result = { status: 0, body: "", type: "", chunks: "" as string };
  let close: (() => void) | undefined;
  const res = {
    once(_name: string, callback: () => void) {
      close = callback;
    },
    writeHead(status: number, headers: Record<string, string> = {}): void {
      result.status = status;
      result.type = headers["content-type"] ?? "";
    },
    write(chunk: string): void {
      result.chunks += chunk;
    },
    end(body?: string): void {
      result.body += body ?? "";
    },
  };
  return { result, res, close: () => close?.() };
}

function invoke(path: string, input: unknown = {}, method = "POST") {
  const req = { url: path, method, headers: { authorization: "Bearer fake-token" } };
  const { result, res } = respond();
  expect(dispatchPagesSpike(req, res, JSON.stringify({ json: input }))).toBe(true);
  const body = result.body.startsWith("data:") ? null : JSON.parse(result.body).json;
  return { status: result.status, body };
}

const REVISION = "a".repeat(64);
const UUID = "0e1f2a3b-4c5d-4e6f-8a9b-0c1d2e3f4a5b";
/** Every procedure the B14 screens call, each answered by the fixture through its real schema. */
const CALLS = [
  ["pages.list", "/rpc/pages/list", {}],
  ["pages.list", "/rpc/pages/list", { botId: "bot-1", limit: 30 }],
  ["pages.list", "/rpc/pages/list", { groupId: "group-1", cursor: "x" }],
  ["pages.get", "/rpc/pages/get", { pageId: "page-1" }],
  ["pages.get", "/rpc/pages/get", { pageId: "page-shared", link: true }],
  ["pages.rename", "/rpc/pages/rename", { pageId: "page-1", title: "  Renamed page  " }],
  ["pages.pin", "/rpc/pages/pin", { pageId: "page-1", pinned: false, destination: "chat" }],
  ["pages.pin", "/rpc/pages/pin", { pageId: "page-1", pinned: true }],
  ["pages.remove", "/rpc/pages/remove", { pageId: "page-2" }],
  ["pages.setVisibility", "/rpc/pages/setVisibility", { pageId: "page-1", visibility: "link" }],
  [
    "pages.setVisibility",
    "/rpc/pages/setVisibility",
    { pageId: "page-2", visibility: "people", spaceAccess: "edit" },
  ],
  ["pages.chatPins", "/rpc/pages/chatPins", { botId: "bot-1" }],
  [
    "pages.readSource",
    "/rpc/pages/readSource",
    { pageId: "page-1", version: 2, sourceId: "tasks" },
  ],
  ["pages.readCollection", "/rpc/pages/readCollection", { pageId: "page-1", sourceId: "tasks" }],
  [
    "pages.writeCollection",
    "/rpc/pages/writeCollection",
    { pageId: "page-1", sourceId: "tasks", change: { kind: "delete", recordId: "record-1" } },
  ],
  [
    "pages.routineAction",
    "/rpc/pages/routineAction",
    { pageId: "page-1", version: 2, routineId: "routine-daily" },
  ],
  [
    "routines.runFromPage",
    "/rpc/routines/runFromPage",
    {
      pageId: "page-1",
      version: 2,
      routineId: "routine-daily",
      revision: REVISION,
      clientNonce: UUID,
    },
  ],
  ["pageReviews.list", "/rpc/pageReviews/list", {}],
  ["pageReviews.get", "/rpc/pageReviews/get", { pageId: "page-1" }],
  ["pageReviews.get", "/rpc/pageReviews/get", { pageId: "page-1", version: 1 }],
  ["pageReviews.grants", "/rpc/pageReviews/grants", { pageId: "page-2" }],
  [
    "pageReviews.grant",
    "/rpc/pageReviews/grant",
    { pageId: "page-2", email: "new@example.com", access: "edit" },
  ],
  ["pageReviews.revoke", "/rpc/pageReviews/revoke", { pageId: "page-2", grantId: "grant-1" }],
  ["pageReviews.comments", "/rpc/pageReviews/comments", { pageId: "page-1" }],
  [
    "pageReviews.comment",
    "/rpc/pageReviews/comment",
    {
      pageId: "page-1",
      submissionId: UUID,
      version: 2,
      section: "Revenue",
      sectionOccurrence: 1,
      body: "Looks right",
    },
  ],
  [
    "pageReviews.resolve",
    "/rpc/pageReviews/resolve",
    { pageId: "page-1", commentId: "comment-1", resolved: true },
  ],
  [
    "pageReviews.askRevision",
    "/rpc/pageReviews/askRevision",
    { pageId: "page-1", commentId: "comment-1" },
  ],
  ["pageReviews.draft", "/rpc/pageReviews/draft", { pageId: "page-1", requestId: "revision-1" }],
  [
    "pageReviews.image",
    "/rpc/pageReviews/image",
    { pageId: "page-1", version: 2, imageId: "image-1" },
  ],
  [
    "pageReviews.publish",
    "/rpc/pageReviews/publish",
    { pageId: "page-1", requestId: "revision-1" },
  ],
  [
    "pageReviews.saveState",
    "/rpc/pageReviews/saveState",
    { pageId: "page-1", values: { tab: "home", nested: { a: [1, true, null] } } },
  ],
  ["pins.list", "/rpc/pins/list", {}],
  ["pins.unpin", "/rpc/pins/unpin", { pageId: "page-1" }],
] as const;

describe("Harmony pages fixture contracts", () => {
  beforeEach(() => resetPagesFixture());

  it("routes every procedure to a real contract entry with input and output schemas", () => {
    for (const [schemaPath, path] of CALLS) {
      const orpc = procedure(schemaPath);
      expect(orpc, path).toBeTruthy();
      expect(orpc.inputSchema, path).toBeDefined();
    }
  });

  it("answers every procedure the screens call, spelled as they spell it", () => {
    const sources = path.resolve(
      path.dirname(fileURLToPath(import.meta.url)),
      "../entry/src/main/ets",
    );
    const called = new Set<string>();
    for (const dir of ["features/pages", "stores"]) {
      for (const name of readdirSync(path.join(sources, dir))) {
        if (!name.endsWith(".ets") || (dir === "stores" && name !== "pages-store.ets")) continue;
        const text = readFileSync(path.join(sources, dir, name), "utf8");
        for (const match of text.matchAll(
          /'(pages\/\w+|pageReviews\/\w+|pins\/\w+|routines\/runFromPage)'/g,
        )) {
          called.add(match[1]!);
        }
      }
    }
    const routes = [...PAGES_PROCEDURES.keys()].map((route) => route.slice(5));
    expect([...called].sort()).toEqual(routes.sort());
    for (const name of called) {
      const proc = name.replaceAll("/", ".");
      expect(PAGES_PROCEDURES.get(`/rpc/${name}`)).toBe(proc);
      expect(procedure(proc).outputSchema).toBeDefined();
    }
  });

  it("answers each call with a body the contract's own output schema accepts", () => {
    for (const [schemaPath, path, input] of CALLS) {
      resetPagesFixture();
      if (schemaPath === "pageReviews.draft" || schemaPath === "pageReviews.publish") {
        invoke("/rpc/pageReviews/askRevision", { pageId: "page-1", commentId: "comment-1" });
      }
      const orpc = procedure(schemaPath);
      expect(orpc.inputSchema?.safeParse(input).success, path).toBe(true);
      const response = invoke(path, input);
      expect(response.status, path).toBe(200);
      expect(orpc.outputSchema.safeParse(response.body).success, path).toBe(true);
    }
  });

  it("refuses what the contract refuses", () => {
    for (const [schemaPath, path, input] of [
      ["pages.list", "/rpc/pages/list", { limit: 0 }],
      ["pages.list", "/rpc/pages/list", { botId: "" }],
      ["pages.get", "/rpc/pages/get", { pageId: "page-1", link: "yes" }],
      ["pages.rename", "/rpc/pages/rename", { pageId: "page-1", title: "   " }],
      ["pages.pin", "/rpc/pages/pin", { pageId: "page-1", pinned: true, destination: "header" }],
      [
        "pages.setVisibility",
        "/rpc/pages/setVisibility",
        { pageId: "page-1", visibility: "public" },
      ],
      ["pages.readSource", "/rpc/pages/readSource", { pageId: "page-1", sourceId: "" }],
      [
        "pages.writeCollection",
        "/rpc/pages/writeCollection",
        { pageId: "page-1", sourceId: "tasks", change: { kind: "drop" } },
      ],
      [
        "pages.routineAction",
        "/rpc/pages/routineAction",
        { pageId: "page-1", version: 0, routineId: "routine-daily" },
      ],
      [
        "routines.runFromPage",
        "/rpc/routines/runFromPage",
        {
          pageId: "page-1",
          version: 2,
          routineId: "routine-daily",
          revision: REVISION,
          clientNonce: "not-a-uuid",
        },
      ],
      [
        "pageReviews.comment",
        "/rpc/pageReviews/comment",
        { pageId: "page-1", submissionId: "id-1", version: 2, section: "Revenue", body: "x" },
      ],
      [
        "pageReviews.saveState",
        "/rpc/pageReviews/saveState",
        { pageId: "page-1", values: { "": 1 } },
      ],
      ["pins.unpin", "/rpc/pins/unpin", {}],
    ] as const) {
      expect(procedure(schemaPath).inputSchema?.safeParse(input).success, path).toBe(false);
      expect(invoke(path, input).status, path).toBe(400);
    }
  });

  it("serves only the picture a page names, as a data URL", () => {
    const read = (imageId: string) =>
      invoke("/rpc/pageReviews/image", { pageId: "page-1", version: 2, imageId });
    expect(read("image-1")).toEqual({
      status: 200,
      body: { src: expect.stringMatching(/^data:image\/png;base64,/) },
    });
    expect(invoke("/rpc/pageReviews/get", { pageId: "page-1" }).body.images).toEqual({
      logo: "image-1",
    });
    // Another picture, page or version is not this reader's to read.
    expect(read("image-9").status).toBe(400);
    expect(
      invoke("/rpc/pageReviews/image", { pageId: "page-2", version: 2, imageId: "image-1" }).status,
    ).toBe(400);
    expect(
      invoke("/rpc/pageReviews/image", { pageId: "page-1", version: 1, imageId: "image-1" }).status,
    ).toBe(400);
  });

  it("changes state only through the writes a screen makes", () => {
    expect(invoke("/rpc/pages/rename", { pageId: "page-1", title: "Renamed" }).body.title).toBe(
      "Renamed",
    );
    expect(invoke("/rpc/pages/pin", { pageId: "page-1", pinned: false }).body.pinned).toBe(false);

    expect(invoke("/rpc/pages/get", { pageId: "missing" }).status).toBe(400);
    invoke("/rpc/pageReviews/grant", { pageId: "page-2", email: "new@example.com" });
    const grants = invoke("/rpc/pageReviews/grants", { pageId: "page-2" }).body as {
      id: string;
    }[];
    expect(grants).toHaveLength(2);
    invoke("/rpc/pageReviews/revoke", { pageId: "page-2", grantId: grants[0]!.id });
    expect(invoke("/rpc/pageReviews/grants", { pageId: "page-2" }).body).toHaveLength(1);
    invoke("/rpc/pageReviews/resolve", {
      pageId: "page-1",
      commentId: "comment-1",
      resolved: true,
    });
    const resolved = invoke("/rpc/pageReviews/comments", { pageId: "page-1" }).body.items[0] as {
      resolvedAt: string | null;
      revision: unknown;
    };
    expect(resolved.resolvedAt).not.toBeNull();
    expect(resolved.revision).toBeNull();
    invoke("/rpc/pageReviews/resolve", {
      pageId: "page-1",
      commentId: "comment-1",
      resolved: false,
    });
    const revisionInput = { pageId: "page-1", requestId: "revision-1" };
    expect(invoke("/rpc/pageReviews/publish", revisionInput).status).toBe(400);
    invoke("/rpc/pageReviews/askRevision", { pageId: "page-1", commentId: "comment-1" });
    const asked = invoke("/rpc/pageReviews/comments", { pageId: "page-1" }).body
      .items[0] as typeof resolved;
    expect(asked.revision).toEqual({ id: "revision-1", status: "ready", resultVersion: null });
    const draft = invoke("/rpc/pageReviews/draft", revisionInput).body;
    expect(draft.code).not.toEqual(invoke("/rpc/pages/get", { pageId: "page-1" }).body.code);
    expect(
      invoke("/rpc/pageReviews/publish", { pageId: "page-1", requestId: "revision-1" }).body
        .version,
    ).toBe(3);
    expect(invoke("/rpc/pageReviews/get", { pageId: "page-1" }).body).toMatchObject({
      code: draft.code,
      version: 3,
    });
    expect(invoke("/rpc/pageReviews/get", { pageId: "page-1", version: 2 }).body.code).not.toEqual(
      draft.code,
    );
    expect(invoke("/rpc/pageReviews/publish", revisionInput).status).toBe(400);
    invoke("/rpc/pins/unpin", { pageId: "page-1" });
    expect(invoke("/rpc/pins/list", {}).body).toEqual([]);
  });

  it("streams a page's question as contract events and refuses one without a nonce", () => {
    const input = { pageId: "page-1", text: "What changed?", clientNonce: UUID };
    expect(procedure("pages.ask").inputSchema?.safeParse(input).success).toBe(true);
    const req = {
      url: "/rpc/pages/ask",
      method: "POST",
      headers: { authorization: "Bearer fake-token" },
    };
    const { result, res } = respond();
    expect(dispatchPagesSpike(req, res, JSON.stringify({ json: input }))).toBe(true);
    expect(result.status).toBe(200);
    expect(result.type).toBe("text/event-stream");
    const frames = `${result.chunks}${result.body}`
      .split("\n\n")
      .filter(Boolean)
      .map((frame) => frame.slice("data: ".length));
    expect(frames.at(-1)).toBe("[DONE]");
    const events = frames.slice(0, -1).map((frame) => {
      const event = JSON.parse(frame).json;
      expect(PageAskEventSchema.safeParse(event).success).toBe(true);
      return event;
    });
    expect(events.map((event) => event.kind)).toEqual(["working", "answer"]);
    const refused = respond();
    dispatchPagesSpike(
      req,
      refused.res,
      JSON.stringify({ json: { pageId: "page-1", text: "no nonce" } }),
    );
    expect(refused.result.status).toBe(400);
  });

  it("serves the page runtime the document builder mounts", async () => {
    const req = { url: "/api/v1/assets/page-runtime.js", method: "GET", headers: {} };
    const { result, res } = respond();
    const finished = deferred();
    const end = res.end;
    res.end = (source?: string) => {
      end(source);
      finished.resolve();
    };
    expect(dispatchPagesSpike(req, res, "")).toBe(true);
    await finished.promise;
    expect(result.status).toBe(200);
    expect(result.type).toBe("application/javascript");
    expect(result.body).toContain("window.RakazoPage=");
    expect(result.body).not.toMatch(/<\/script[\s/>]/i);
    const other = respond();
    expect(
      dispatchPagesSpike({ url: "/api/v1/other.js", method: "GET", headers: {} }, other.res, ""),
    ).toBe(false);
  });

  it("decodes into the views the screens render", () => {
    const list = decoder.decodePageList(invoke("/rpc/pages/list", {}).body as never);
    expect(list?.items.map((page) => page.id)).toEqual(["page-1", "page-2", "page-shared"]);
    expect(list?.nextCursor).toBeNull();
    const detail = decoder.decodePageDetail(
      invoke("/rpc/pages/get", { pageId: "page-1" }).body as never,
    );
    expect(detail).toMatchObject({ title: "Weekly dashboard", pinned: true, version: 2 });
    expect(detail?.sharing?.hasSpaceMembers).toBe(true);
    const review = decoder.decodePageReview(
      invoke("/rpc/pageReviews/get", { pageId: "page-1" }).body as never,
    );
    expect(review).toMatchObject({ owner: true, version: 2, canRequestRevision: true });
    const comments = invoke("/rpc/pageReviews/comments", { pageId: "page-1" }).body
      .items as never[];
    expect(decoder.decodePageComment(comments[0])).toMatchObject({
      section: "Revenue",
      mine: true,
      revisionStatus: null,
    });
    const grants = invoke("/rpc/pageReviews/grants", { pageId: "page-2" }).body as never[];
    expect(decoder.decodePageGrant(grants[0])).toEqual({
      id: "grant-1",
      email: "guest@example.com",
      access: "view",
    });
    const pins = invoke("/rpc/pins/list", {}).body as never[];
    expect(decoder.decodeSidebarPin(pins[0])).toMatchObject({ pinId: "pin-1", pageId: "page-1" });
  });

  it("resets through the fixture control route", () => {
    invoke("/rpc/pages/remove", { pageId: "page-2" });
    const req = { url: "/__pagesReset", method: "POST", headers: {} };
    const { result, res } = respond();
    expect(dispatchPagesSpike(req, res, "")).toBe(true);
    expect(result.status).toBe(200);
    expect(invoke("/rpc/pages/get", { pageId: "page-2" }).status).toBe(200);
  });

  it("filters chats, walks cursors and removes grants when the audience changes", () => {
    const first = invoke("/rpc/pages/list", { botId: "bot-1", limit: 1 }).body;
    expect(first.items.map((row: { id: string }) => row.id)).toEqual(["page-1"]);
    expect(first.nextCursor).toBeTruthy();
    const more = invoke("/rpc/pages/list", { botId: "bot-1", cursor: first.nextCursor }).body;
    expect(more.items.map((row: { id: string }) => row.id)).toEqual(["page-shared"]);
    expect(more.nextCursor).toBeNull();
    expect(invoke("/rpc/pages/list", { groupId: "group-1" }).body.items).toMatchObject([
      { id: "page-2", botId: null },
    ]);
    const pageId = "page-2";
    invoke("/rpc/pages/setVisibility", { pageId, visibility: "people", spaceAccess: "edit" });
    expect(invoke("/rpc/pages/get", { pageId }).body.sharing.spaceAccess).toBe("edit");
    invoke("/rpc/pages/setVisibility", { pageId, visibility: "people" });
    expect(invoke("/rpc/pages/get", { pageId }).body.spaceWide).toBe(false);
    expect(invoke("/rpc/pageReviews/grants", { pageId }).body).toHaveLength(1);
    invoke("/rpc/pages/setVisibility", { pageId, visibility: "link" });
    expect(invoke("/rpc/pageReviews/grants", { pageId }).body).toEqual([]);
    expect(invoke("/rpc/pages/get", { pageId, link: true }).body.shareUrl).toBeTruthy();
    invoke("/rpc/pages/setVisibility", { pageId, visibility: "private" });
    expect(invoke("/rpc/pages/get", { pageId, link: true }).body.shareUrl).toBeNull();
  });

  it("delivers source and collection ticks and applies only a tap-authorized list change", async () => {
    const pageId = "page-1";
    const clients = [respond(), respond()];
    const open = (index: number, name: string, input: Record<string, unknown>) => {
      const req = {
        url: `/rpc/pages/${name}`,
        method: "POST",
        headers: { authorization: "Bearer fake-token" },
      };
      expect(dispatchPagesSpike(req, clients[index]!.res, JSON.stringify({ json: input }))).toBe(
        true,
      );
      expect(clients[index]!.result.type).toBe("text/event-stream");
    };
    const frames = (index: number) =>
      clients[index]!.result.chunks.split("\n\n")
        .filter(Boolean)
        .map((frame) => JSON.parse(frame.slice(6)).json);
    try {
      open(0, "followSource", { pageId, version: 2, sourceId: "metrics" });
      open(1, "followCollections", { pageId });
      expect(PageSourceTickSchema.parse(frames(0)[0]).type).toBe("tick");
      const read = () => invoke("/rpc/pages/readCollection", { pageId, sourceId: "tasks" }).body;
      const host = new lists.PageLists(
        async () => read(),
        async (change) => invoke("/rpc/pages/writeCollection", { pageId, ...change }).body,
        () => "failed",
      );
      const msg = {
        type: "rakazo-page:list",
        id: "request",
        source: "tasks",
        change: { kind: "update", recordId: "record-1", values: { title: "Revised" } },
      };
      const url = bridge.previewDocumentUrl(1);
      const payload = bridge.trustedPageBridgePayload(JSON.stringify(msg), url, url);
      const answers: unknown[] = [];
      host.receive(payload, false, (answer) => answers.push(answer));
      expect(read().records[0].values.title).toBe("First");
      host.receive(payload, true, (answer) => answers.push(answer));
      await flush();
      expect(answers).toMatchObject([{ ok: false }, { ok: true }]);
      expect(read().records[0].values.title).toBe("Revised");
      expect(frames(1).map((event) => PageCollectionsTickSchema.parse(event).type)).toEqual([
        "tick",
        "tick",
      ]);
    } finally {
      for (const client of clients) client.close();
    }
  });

  it("preserves a saved reader patch across reads and keeps the request idempotent", () => {
    const pageId = "page-1";
    const patch = bridge.pageStateRequest({ type: "rakazo-page:state", values: { checked: true } });
    invoke("/rpc/pageReviews/saveState", { pageId, values: patch });
    expect(invoke("/rpc/pageReviews/get", { pageId }).body.readerState).toEqual({
      tab: "home",
      checked: true,
    });
    const input = {
      pageId,
      submissionId: UUID,
      version: 2,
      section: "Revenue",
      sectionOccurrence: 1,
      body: "Verify the total",
    };
    invoke("/rpc/pageReviews/comment", input);
    invoke("/rpc/pageReviews/comment", input);
    const list = invoke("/rpc/pageReviews/comments", { pageId }).body.items;
    expect(list.filter((item: { id: string }) => item.id === UUID)).toMatchObject([
      { sectionOccurrence: 1 },
    ]);
  });
});
