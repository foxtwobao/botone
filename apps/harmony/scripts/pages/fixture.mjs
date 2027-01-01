// B14 pages, reviews and pins fixture. Responses pass contract zod schemas.
import { tsImport } from "tsx/esm/api";
import { outputJson } from "../bots/fixture-contract.mjs";
import { bearer, json, rpcError } from "../fixture-http.mjs";

const { appContract } = await tsImport("@rakazo/contracts/app-contract", import.meta.url);
const { PageAskEventSchema, PageCollectionsTickSchema, PageSourceTickSchema } = await tsImport(
  "@rakazo/contracts",
  import.meta.url,
);
const { pageViewerCode } = await tsImport(
  "../../../../packages/page-kit/src/compile.ts",
  import.meta.url,
);
const { buildPageRuntime } = await tsImport(
  "../../../../packages/page-kit/src/runtime-build.ts",
  import.meta.url,
);
let runtime;
const dashboard =
  pageViewerCode(`/* page-sources {"metrics":{"live":{"tool":"weekly","refreshSeconds":60}}} */
export default function Weekly() {
  const source = useSource("metrics");
  const [checked, setChecked] = usePageState("checked", false);
  const [reply, setReply] = useState("");
  return <main>
    <h1>Revenue</h1>
    <p>{source.fresh ? "Live rows: " + source.value.rows.length : "Reading totals"}</p>
    <Button label={checked ? "Checked" : "Check report"} onClick={() => setChecked(true)} />
    <Button label="Ask about totals" onClick={() => askBot("What changed?").then(setReply, () => setReply("Unavailable"))} />
    <p>{reply}</p>
    <ReplyButton label="Discuss totals" reply="Review these totals" />
    <RunRoutineButton label="Start daily brief" routineId="routine-daily" />
  </main>;
}`);
const earlier = pageViewerCode(
  `export default function Earlier() { return <h1>Previous totals</h1>; }`,
);
const draft = {
  code: pageViewerCode(`export default function Revision() { return <h1>Revised totals</h1>; }`),
  images: {},
};
const time = "2026-12-30T10:00:00.000Z";
const link = "https://example.com/p/weekly-dashboard";
const collections = new Set();
let records;
let saved;
let reads;
let published;

/** @type {Map<string, Record<string, unknown>>} */
let pages = new Map();
/** @type {Map<string, Array<Record<string, unknown>>>} */
let grants = new Map();
/** @type {Map<string, Array<Record<string, unknown>>>} */
let comments = new Map();
let reviewList = [];

/** A 1x1 PNG; page-1 names it at version 2 and nothing else can be read. */
const IMAGE_SRC =
  "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=";

function pageSummary(id, over = {}) {
  return {
    id,
    title: over.title ?? "Weekly dashboard",
    botId: over.botId === undefined ? "bot-1" : over.botId,
    groupId: over.groupId ?? null,
    visibility: over.visibility ?? "private",
    spaceWide: over.spaceWide ?? false,
    currentVersion: over.currentVersion ?? 2,
    pinned: over.pinned ?? false,
    chatPinned: over.chatPinned ?? false,
    icon: null,
    iconColor: null,
    createdAt: "2026-12-01T08:00:00.000Z",
    updatedAt: "2026-12-30T08:00:00.000Z",
  };
}

function pageDetail(id, version, withLink = false) {
  const summary = pageSummary(id, pages.get(id));
  const shown = version ?? summary.currentVersion;
  return {
    id: summary.id,
    title: summary.title,
    botId: summary.botId,
    groupId: summary.groupId,
    visibility: summary.visibility,
    spaceWide: summary.spaceWide,
    currentVersion: summary.currentVersion,
    pinned: summary.pinned,
    chatPinned: summary.chatPinned,
    icon: summary.icon,
    iconColor: summary.iconColor,
    createdAt: summary.createdAt,
    updatedAt: summary.updatedAt,
    viewerSpaceId: "space-fake",
    version: shown,
    code: shown === 1 ? earlier : shown === 3 ? draft.code : dashboard,
    images: shown === 2 ? (pages.get(id)?.images ?? {}) : {},
    abilities: ["ask"],
    owner: { name: "Ada", image: null },
    shareUrl:
      !withLink || summary.visibility === "private"
        ? null
        : summary.visibility === "link"
          ? link
          : `https://example.com/review/${encodeURIComponent(id)}`,
    sharing: {
      spaceAccess: pages.get(id)?.spaceAccess ?? null,
      hasSpaceMembers: true,
      lists: [],
      editable: true,
    },
    readerState: saved.get(id) ?? { tab: "home" },
  };
}

export function resetPagesFixture() {
  records = new Map([
    ["record-1", { id: "record-1", values: { title: "First" }, createdAt: time, updatedAt: time }],
  ]);
  saved = new Map();
  reads = 0;
  published = false;
  pages = new Map([
    [
      "page-1",
      {
        title: "Weekly dashboard",
        botId: "bot-1",
        pinned: true,
        chatPinned: true,
        visibility: "private",
        images: { logo: "image-1" },
      },
    ],
    [
      "page-2",
      {
        title: "Group board",
        botId: null,
        groupId: "group-1",
        visibility: "people",
        spaceWide: true,
        spaceAccess: "view",
      },
    ],
    ["page-shared", { title: "Shared chart", botId: "bot-1", visibility: "link" }],
  ]);
  grants = new Map([["page-2", [{ id: "grant-1", email: "guest@example.com", access: "view" }]]]);
  comments = new Map([
    [
      "page-1",
      [
        {
          id: "comment-1",
          version: 2,
          section: "Revenue",
          body: "Check totals",
          author: "Ada",
          mine: true,
          createdAt: "2026-12-28T12:00:00.000Z",
          resolvedAt: null,
          revision: null,
        },
      ],
    ],
  ]);
  reviewList = [{ id: "page-1", title: "Weekly dashboard" }];
}

function pins() {
  return [...pages]
    .filter(([, page]) => page.pinned)
    .map(([pageId, page], position) => ({
      id: `pin-${position + 1}`,
      pageId,
      collectionId: null,
      position,
      createdAt: time,
      page: {
        id: pageId,
        title: page.title,
        icon: null,
        iconColor: null,
        botId: page.botId,
        groupId: page.groupId ?? null,
      },
      collection: null,
    }));
}

resetPagesFixture();

function bad(res, message) {
  rpcError(res, 400, "BAD_REQUEST", message);
  return true;
}

function parseInput(schemaPath, body) {
  const outer = JSON.parse(body || "{}");
  const procedure = schemaPath.split(".").reduce((target, key) => target[key], appContract);
  return procedure["~orpc"].inputSchema.parse(Object.hasOwn(outer, "json") ? outer.json : outer);
}

function handlePagesHttp(req, res) {
  if (req.url === "/api/v1/assets/page-runtime.js" && req.method === "GET") {
    runtime ??= buildPageRuntime();
    void runtime.then(
      (source) => {
        res.writeHead(200, { "content-type": "application/javascript" });
        res.end(source);
      },
      () => {
        runtime = undefined;
        res.writeHead(500);
        res.end();
      },
    );
    return true;
  }
  return false;
}

function handlePagesControl(req, res) {
  if (req.url === "/__pagesState") {
    json(res, 200, {
      reads,
      published,
      checked: saved.get("page-1")?.checked === true,
      visibility: pages.get("page-1")?.visibility,
    });
    return true;
  }
  if (req.url === "/__pagesReset") {
    resetPagesFixture();
    json(res, 200, { ok: true });
    return true;
  }
  return false;
}

export const PAGES_PROCEDURES = new Map([
  ["/rpc/pages/list", "pages.list"],
  ["/rpc/pages/ask", "pages.ask"],
  ["/rpc/pages/followSource", "pages.followSource"],
  ["/rpc/pages/followCollections", "pages.followCollections"],
  ["/rpc/pages/get", "pages.get"],
  ["/rpc/pages/rename", "pages.rename"],
  ["/rpc/pages/pin", "pages.pin"],
  ["/rpc/pages/remove", "pages.remove"],
  ["/rpc/pages/setVisibility", "pages.setVisibility"],
  ["/rpc/pages/chatPins", "pages.chatPins"],
  ["/rpc/pageReviews/list", "pageReviews.list"],
  ["/rpc/pageReviews/get", "pageReviews.get"],
  ["/rpc/pageReviews/grants", "pageReviews.grants"],
  ["/rpc/pageReviews/grant", "pageReviews.grant"],
  ["/rpc/pageReviews/revoke", "pageReviews.revoke"],
  ["/rpc/pageReviews/comments", "pageReviews.comments"],
  ["/rpc/pageReviews/comment", "pageReviews.comment"],
  ["/rpc/pageReviews/publish", "pageReviews.publish"],
  ["/rpc/pageReviews/draft", "pageReviews.draft"],
  ["/rpc/pageReviews/image", "pageReviews.image"],
  ["/rpc/pageReviews/saveState", "pageReviews.saveState"],
  ["/rpc/pageReviews/resolve", "pageReviews.resolve"],
  ["/rpc/pageReviews/askRevision", "pageReviews.askRevision"],
  ["/rpc/pages/readSource", "pages.readSource"],
  ["/rpc/pages/readCollection", "pages.readCollection"],
  ["/rpc/pages/writeCollection", "pages.writeCollection"],
  ["/rpc/pages/routineAction", "pages.routineAction"],
  ["/rpc/routines/runFromPage", "routines.runFromPage"],
  ["/rpc/pins/list", "pins.list"],
  ["/rpc/pins/unpin", "pins.unpin"],
]);

function handlePagesRpc(req, res, body) {
  const path = req.url;
  const schemaPath = PAGES_PROCEDURES.get(path);
  if (!schemaPath) return false;
  if (req.method !== "POST" || !bearer(req)) {
    rpcError(res, 401, "UNAUTHORIZED", "Session expired");
    return true;
  }
  let input;
  try {
    input = parseInput(schemaPath, body);
  } catch {
    return bad(res, "Invalid input");
  }
  if (input.pageId && !pages.has(input.pageId)) return bad(res, "Not found");
  if (handlePagesEvents(path, res)) return true;
  const forChat = (row) =>
    (!input.botId || row.botId === input.botId) &&
    (!input.groupId || row.groupId === input.groupId);

  if (path === "/rpc/pages/list") {
    const all = [...pages.entries()]
      .map(([id, over]) => pageSummary(id, over))
      .filter(forChat)
      .sort(
        (a, b) => Number(b.pinned) - Number(a.pinned) || b.updatedAt.localeCompare(a.updatedAt),
      );
    const start = input.cursor ? all.findIndex((page) => page.id === input.cursor) + 1 : 0;
    const items = all.slice(start, start + (input.limit ?? 30));
    outputJson(res, schemaPath, {
      items,
      nextCursor: start + items.length < all.length ? items.at(-1).id : null,
    });
    return true;
  }
  if (path === "/rpc/pages/get") {
    if (!pages.has(input.pageId)) return bad(res, "Not found");
    const detail = pageDetail(input.pageId, input.version, input.link);
    outputJson(res, schemaPath, detail);
    return true;
  }
  if (path === "/rpc/pages/rename") {
    const row = pages.get(input.pageId);
    if (!row) return bad(res, "Not found");
    row.title = input.title;
    outputJson(res, schemaPath, pageSummary(input.pageId, row));
    return true;
  }
  if (path === "/rpc/pages/pin") {
    const row = pages.get(input.pageId);
    if (!row) return bad(res, "Not found");
    const destination = input.destination ?? "sidebar";
    if (destination === "sidebar") row.pinned = input.pinned;
    if (destination === "chat") row.chatPinned = input.pinned;
    outputJson(res, schemaPath, pageSummary(input.pageId, row));
    return true;
  }
  if (path === "/rpc/pages/remove") {
    pages.delete(input.pageId);
    reviewList = reviewList.filter((item) => item.id !== input.pageId);
    outputJson(res, schemaPath, { ok: true });
    return true;
  }
  if (path === "/rpc/pages/setVisibility") {
    const row = pages.get(input.pageId);
    if (!row) return bad(res, "Not found");
    row.visibility = input.visibility;
    row.spaceAccess = input.visibility === "people" ? (input.spaceAccess ?? null) : null;
    row.spaceWide = Boolean(row.spaceAccess);
    if (input.visibility !== "people") grants.delete(input.pageId);
    outputJson(res, schemaPath, {
      visibility: row.visibility,
      shareUrl: row.visibility === "link" ? link : null,
    });
    return true;
  }
  if (path === "/rpc/pages/chatPins") {
    const items = [...pages.entries()]
      .filter(([, row]) => row.chatPinned && forChat(row))
      .map(([id, row]) => ({ id, title: row.title ?? pageSummary(id, row).title }));
    outputJson(res, schemaPath, items);
    return true;
  }
  if (path === "/rpc/pageReviews/list") {
    outputJson(res, schemaPath, { items: reviewList, nextCursor: null });
    return true;
  }
  if (path === "/rpc/pageReviews/get") {
    if (!pages.has(input.pageId)) return bad(res, "Not found");
    const summary = pageDetail(input.pageId, input.version);
    outputJson(res, schemaPath, {
      id: input.pageId,
      title: summary.title,
      code: summary.code,
      images: summary.images,
      currentVersion: summary.currentVersion,
      version: input.version ?? summary.currentVersion,
      owner: true,
      canRequestRevision: true,
      readerState: summary.readerState,
    });
    return true;
  }
  if (path === "/rpc/pageReviews/grants") {
    outputJson(res, schemaPath, grants.get(input.pageId) ?? []);
    return true;
  }
  if (path === "/rpc/pageReviews/grant") {
    const list = grants.get(input.pageId) ?? [];
    const existing = list.find((entry) => entry.email === input.email);
    if (existing) existing.access = input.access ?? existing.access;
    else
      list.push({
        id: `grant-${list.length + 1}`,
        email: input.email,
        access: input.access ?? "view",
      });
    grants.set(input.pageId, list);
    outputJson(res, schemaPath, existing ?? list[list.length - 1]);
    return true;
  }
  if (path === "/rpc/pageReviews/revoke") {
    grants.set(
      input.pageId,
      (grants.get(input.pageId) ?? []).filter((entry) => entry.id !== input.grantId),
    );
    outputJson(res, schemaPath, { ok: true });
    return true;
  }
  if (path === "/rpc/pageReviews/comments") {
    outputJson(res, schemaPath, { items: comments.get(input.pageId) ?? [], nextCursor: null });
    return true;
  }
  if (path === "/rpc/pageReviews/comment") {
    const items = comments.get(input.pageId) ?? [];
    if (!items.some((item) => item.id === input.submissionId))
      items.push({
        id: input.submissionId,
        version: input.version,
        section: input.section,
        sectionOccurrence: input.sectionOccurrence,
        body: input.body,
        author: "Ada",
        mine: true,
        createdAt: time,
        resolvedAt: null,
        revision: null,
      });
    comments.set(input.pageId, items);
    outputJson(res, schemaPath, { id: input.submissionId });
    return true;
  }
  if (path === "/rpc/pageReviews/draft") {
    if (
      !comments
        .get(input.pageId)
        ?.some((row) => row.revision?.id === input.requestId && row.revision.status === "ready")
    )
      return bad(res, "No ready draft");
    outputJson(res, schemaPath, draft);
    return true;
  }
  if (path === "/rpc/pageReviews/image") {
    // Only the picture page-1 names, at the version that holds it.
    if (input.pageId !== "page-1" || input.imageId !== "image-1" || input.version !== 2) {
      return bad(res, "Not found");
    }
    outputJson(res, schemaPath, { src: IMAGE_SRC });
    return true;
  }
  if (path === "/rpc/pageReviews/publish") {
    const page = pages.get(input.pageId);
    const comment = comments.get(input.pageId)?.find((row) => row.revision?.id === input.requestId);
    if (comment?.revision.status !== "ready") return bad(res, "No ready draft");
    comment.revision = { ...comment.revision, status: "published", resultVersion: 3 };
    page.currentVersion = 3;
    published = true;
    outputJson(res, schemaPath, { version: 3 });
    return true;
  }
  if (path === "/rpc/pageReviews/saveState") {
    saved.set(input.pageId, { ...pageDetail(input.pageId).readerState, ...input.values });
    outputJson(res, schemaPath, { ok: true });
    return true;
  }
  if (path === "/rpc/pageReviews/resolve") {
    const list = comments.get(input.pageId) ?? [];
    const found = list.find((entry) => entry.id === input.commentId);
    if (!found) return bad(res, "Comment not found");
    found.resolvedAt = input.resolved ? "2026-12-30T10:00:00.000Z" : null;
    outputJson(res, schemaPath, { ok: true });
    return true;
  }
  if (path === "/rpc/pageReviews/askRevision") {
    const list = comments.get(input.pageId) ?? [];
    const found = list.find((entry) => entry.id === input.commentId);
    if (!found) return bad(res, "Comment not found");
    found.revision = { id: "revision-1", status: "ready", resultVersion: null };
    outputJson(res, schemaPath, { ok: true });
    return true;
  }
  if (path === "/rpc/pages/readSource") {
    reads++;
    outputJson(res, schemaPath, {
      value: { rows: [1, 2, 3] },
      asOf: "2026-12-30T10:00:00.000Z",
    });
    return true;
  }
  if (path === "/rpc/pages/readCollection") {
    outputJson(res, schemaPath, {
      name: "Tasks",
      fields: [{ id: "title", name: "Title", type: "text" }],
      records: [...records.values()]
        .filter((row) => !row.deleted)
        .map(({ deleted, ...row }) => row),
      nextCursor: null,
      can: ["create", "update", "delete"],
    });
    return true;
  }
  if (path === "/rpc/pages/writeCollection") {
    const change = input.change;
    const id = change.kind === "create" ? change.clientNonce : change.recordId;
    const old = records.get(id);
    if (!old && change.kind !== "create") return bad(res, "Unknown record");
    const record = {
      id,
      values: { ...old?.values, ...change.values },
      createdAt: time,
      updatedAt: time,
    };
    const deleted = change.kind === "delete";
    records.set(id, { ...record, deleted });
    outputJson(res, schemaPath, { record: deleted ? null : record });
    for (const listener of collections) emit(listener, PageCollectionsTickSchema, { type: "tick" });
    return true;
  }
  if (path === "/rpc/pages/routineAction") {
    outputJson(res, schemaPath, { name: "Daily brief", revision: "a".repeat(64) });
    return true;
  }
  if (path === "/rpc/routines/runFromPage") {
    outputJson(res, schemaPath, { runId: "run-page-1", groupId: null });
    return true;
  }
  if (path === "/rpc/pins/list") {
    outputJson(res, schemaPath, pins());
    return true;
  }
  if (path === "/rpc/pins/unpin") {
    if (input.pageId) pages.get(input.pageId).pinned = false;
    outputJson(res, schemaPath, { ok: true });
    return true;
  }
  return false;
}

function emit(res, schema, event) {
  res.write(`data: ${JSON.stringify({ json: schema.parse(event) })}\n\n`);
}

function handlePagesEvents(path, res) {
  if (!["/rpc/pages/ask", "/rpc/pages/followSource", "/rpc/pages/followCollections"].includes(path))
    return false;
  res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-cache" });
  if (path === "/rpc/pages/ask") {
    emit(res, PageAskEventSchema, { kind: "working" });
    emit(res, PageAskEventSchema, { kind: "answer", text: "Fixture answer" });
    res.end("data: [DONE]\n\n");
    return true;
  }
  const source = path === "/rpc/pages/followSource";
  const tick = () =>
    source
      ? emit(res, PageSourceTickSchema, { type: "tick", everySeconds: 15 })
      : emit(res, PageCollectionsTickSchema, { type: "heartbeat" });
  if (source) tick();
  else {
    emit(res, PageCollectionsTickSchema, { type: "tick" });
    collections.add(res);
  }
  const timer = setInterval(tick, 15000);
  res.once("close", () => {
    clearInterval(timer);
    collections.delete(res);
  });
  return true;
}

const writes = new Set([
  "pages.rename",
  "pages.pin",
  "pages.remove",
  "pages.setVisibility",
  "pins.unpin",
  "pageReviews.grant",
  "pageReviews.revoke",
  "pageReviews.resolve",
  "pageReviews.comment",
  "pageReviews.askRevision",
  "pageReviews.publish",
]);

export function dispatchPagesSpike(req, res, body, signal) {
  if (handlePagesControl(req, res) || handlePagesHttp(req, res)) return true;
  if (!handlePagesRpc(req, res, body)) return false;
  if (res.statusCode === 200 && writes.has(PAGES_PROCEDURES.get(req.url))) signal?.("pages");
  return true;
}
