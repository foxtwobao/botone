// Offline B15 fixture: tickets, collections, pins, and bots import routes.
import { seededBot } from "../bots/fixture.mjs";
import { outputJson, validInput } from "../bots/fixture-contract.mjs";
import { bearer, json, rpcError } from "../fixture-http.mjs";

const SPACE = "space-fake";
const BOARD_ID = "board-fake";

let state = null;
let importKeys = new Set();

function now() {
  return new Date().toISOString();
}

function ticket(id, number, title, status, archivedAt = null) {
  return {
    id,
    boardId: BOARD_ID,
    spaceId: SPACE,
    number,
    ref: `T-${number}`,
    title,
    description: null,
    status,
    priority: "normal",
    assigneeBotId: "bot-1",
    createdByBotId: null,
    createdByUserId: "user-fake",
    createdAt: "2026-11-20T10:00:00.000Z",
    updatedAt: now(),
    completedAt: status === "done" || status === "closed" ? now() : null,
    archivedAt,
  };
}

function collection(id, name, kind = null, pinned = false) {
  return {
    id,
    spaceId: SPACE,
    name,
    icon: null,
    iconColor: null,
    createdByBotId: null,
    createdByUserId: "user-fake",
    memberUserId: null,
    kind,
    fields: [
      { id: "title", name: "Title", type: "text", primary: true, required: true },
      {
        id: "status",
        name: "Status",
        type: "select",
        options: [
          { id: "open", label: "Open" },
          { id: "in_progress", label: "In progress" },
          { id: "done", label: "Done" },
        ],
      },
      { id: "notes", name: "Notes", type: "text" },
    ],
    views: [],
    archivedAt: null,
    createdAt: "2026-11-01T10:00:00.000Z",
    updatedAt: now(),
    recordCount: 1,
    pinned,
  };
}

function record(id, collectionId, values) {
  return {
    id,
    collectionId,
    spaceId: SPACE,
    values,
    startsAt: null,
    endsAt: null,
    allDay: false,
    keys: [],
    relations: [],
    createdByBotId: null,
    createdByUserId: "user-fake",
    archivedAt: null,
    createdAt: "2026-11-10T10:00:00.000Z",
    updatedAt: now(),
  };
}

export function resetTasksFixture() {
  importKeys = new Set();
  state = {
    tickets: [
      ticket("ticket-1", 1, "Ship B15 board", "todo"),
      ticket("ticket-2", 2, "Review lists", "doing"),
      ticket("ticket-3", 3, "Archived note", "closed", "2026-11-19T09:00:00.000Z"),
    ],
    collections: [
      collection("collection-1", "Deals", null, true),
      collection("collection-2", "Calendar", "calendar"),
    ],
    records: {
      "collection-1": [
        record("record-1", "collection-1", { title: "Acme", status: "open", notes: "Follow up" }),
      ],
      "collection-2": [],
    },
    writes: [],
    nextTicket: 4,
    nextCollection: 3,
    nextRecord: 2,
  };
}

resetTasksFixture();

function previewPlan(name) {
  return {
    source: "grok_bot",
    suggestedName: name,
    suggestedDescription: "Imported from Grok",
    instructions: [{ id: "i1", title: "Persona", content: "Be helpful.", role: "persona" }],
    memory: [],
    skills: [],
    model: null,
    mcpServers: [],
    routines: [],
    apiKeys: [],
    leftovers: [],
    workspaceFiles: [],
    skipped: [],
  };
}

function importContent(input) {
  const files = input.files ?? [];
  const file = files[0];
  return typeof file?.content === "string" ? file.content : "";
}

export function handleTasksRpc(req, res, body, signal) {
  const path = req.url;
  if (path === "/__tasksState") {
    json(res, 200, {
      writes: state.writes,
      tickets: state.tickets.length,
      collections: state.collections.length,
    });
    return true;
  }
  const inScope =
    path.startsWith("/rpc/tickets/") ||
    path.startsWith("/rpc/collections/") ||
    path.startsWith("/rpc/pins/") ||
    [
      "/rpc/bots/importPreview",
      "/rpc/bots/importCreate",
      "/rpc/bots/importMany",
      "/rpc/bots/importGroups",
    ].includes(path);
  if (!inScope) return false;
  if (bearer(req) !== "fake-token") {
    rpcError(res, 401, "UNAUTHORIZED", "Session expired");
    return true;
  }
  const input = JSON.parse(body || "{}").json ?? {};
  state.writes.push({ path, input });

  if (path === "/rpc/tickets/list") {
    let rows = state.tickets;
    if (input.scope === "archived") rows = rows.filter((row) => row.archivedAt);
    else if (input.scope === "open")
      rows = rows.filter((row) => !row.archivedAt && !["done", "closed"].includes(row.status));
    if (input.status) rows = rows.filter((row) => row.status === input.status);
    outputJson(res, "tickets.list", { tickets: rows });
    signal?.("board");
    return true;
  }
  if (path === "/rpc/tickets/create") {
    if (!validInput("tickets.create", input)) {
      rpcError(res, 400, "BAD_REQUEST", "Invalid ticket");
      return true;
    }
    const created = ticket(
      `ticket-${state.nextTicket++}`,
      state.nextTicket - 1,
      input.title,
      "todo",
    );
    created.assigneeBotId = input.assigneeBotId;
    created.description = input.description ?? null;
    created.priority = input.priority ?? "normal";
    state.tickets.push(created);
    outputJson(res, "tickets.create", created);
    signal?.("board");
    return true;
  }
  if (path === "/rpc/tickets/move") {
    const row = state.tickets.find((ticketRow) => ticketRow.id === input.id);
    if (!row) {
      rpcError(res, 404, "NOT_FOUND", "Missing");
      return true;
    }
    row.status = input.status;
    outputJson(res, "tickets.move", row);
    signal?.("board");
    return true;
  }
  if (path === "/rpc/tickets/update") {
    const row = state.tickets.find((ticketRow) => ticketRow.id === input.id);
    if (!row) {
      rpcError(res, 404, "NOT_FOUND", "Missing");
      return true;
    }
    if (input.archived === true) row.archivedAt = now();
    if (input.archived === false) row.archivedAt = null;
    outputJson(res, "tickets.update", row);
    signal?.("board");
    return true;
  }
  if (path === "/rpc/collections/list") {
    outputJson(
      res,
      "collections.list",
      state.collections.filter((row) => !row.archivedAt),
    );
    signal?.("collections");
    return true;
  }
  if (path === "/rpc/collections/create") {
    const created = collection(`collection-${state.nextCollection++}`, input.name);
    if (input.fields) created.fields = input.fields;
    state.collections.push(created);
    state.records[created.id] = [];
    outputJson(res, "collections.create", created);
    signal?.("collections");
    return true;
  }
  if (path === "/rpc/collections/archive") {
    const row = state.collections.find((entry) => entry.id === input.collectionId);
    if (!row) {
      rpcError(res, 404, "NOT_FOUND", "Missing");
      return true;
    }
    row.archivedAt = input.archived === false ? null : now();
    outputJson(res, "collections.archive", row);
    signal?.("collections");
    return true;
  }
  if (path === "/rpc/collections/records/list") {
    const rows = state.records[input.collectionId] ?? [];
    outputJson(res, "collections.records.list", rows);
    signal?.("collections");
    return true;
  }
  if (path === "/rpc/collections/records/save") {
    const bucket = state.records[input.collectionId] ?? [];
    if (input.recordId) {
      const row = bucket.find((entry) => entry.id === input.recordId);
      if (!row) {
        rpcError(res, 404, "NOT_FOUND", "Missing");
        return true;
      }
      row.values = { ...row.values, ...input.values };
      outputJson(res, "collections.records.save", row);
    } else {
      const created = record(`record-${state.nextRecord++}`, input.collectionId, input.values);
      bucket.push(created);
      state.records[input.collectionId] = bucket;
      outputJson(res, "collections.records.save", created);
    }
    signal?.("collections");
    return true;
  }
  if (path === "/rpc/collections/records/archive") {
    const bucket = state.records[input.collectionId] ?? [];
    const row = bucket.find((entry) => entry.id === input.recordId);
    if (!row) {
      rpcError(res, 404, "NOT_FOUND", "Missing");
      return true;
    }
    bucket.splice(bucket.indexOf(row), 1);
    outputJson(res, "collections.records.archive", row);
    signal?.("collections");
    return true;
  }
  if (path === "/rpc/pins/pin") {
    const row = state.collections.find((entry) => entry.id === input.collectionId);
    if (row) row.pinned = true;
    outputJson(res, "pins.pin", {
      id: `pin-${input.collectionId}`,
      pageId: null,
      collectionId: input.collectionId,
      position: 0,
      createdAt: now(),
      page: null,
      collection: row
        ? { id: row.id, name: row.name, icon: row.icon, iconColor: row.iconColor, kind: row.kind }
        : null,
    });
    signal?.("pins");
    return true;
  }
  if (path === "/rpc/pins/unpin") {
    const row = state.collections.find((entry) => entry.id === input.collectionId);
    if (row) row.pinned = false;
    outputJson(res, "pins.unpin", { ok: true });
    signal?.("pins");
    return true;
  }
  if (path === "/rpc/bots/importPreview") {
    if (!validInput("bots.importPreview", input)) {
      rpcError(res, 400, "BAD_REQUEST", "Invalid import preview");
      return true;
    }
    const content = importContent(input);
    const name = content.includes("Fixture Grok") ? "Fixture Grok" : "Imported bot";
    outputJson(res, "bots.importPreview", previewPlan(name));
    return true;
  }
  if (path === "/rpc/bots/importCreate") {
    if (!validInput("bots.importCreate", input)) {
      rpcError(res, 400, "BAD_REQUEST", "Invalid import create");
      return true;
    }
    if (input.importKey && importKeys.has(input.importKey)) {
      rpcError(res, 409, "CONFLICT", "Import already used");
      return true;
    }
    if (input.importKey) importKeys.add(input.importKey);
    const bot = seededBot(`import-bot-${importKeys.size}`, input.name, {
      title: input.name,
      description: input.description ?? "",
      instructions: "Be helpful.",
      color: "#3EC5A8",
    });
    outputJson(res, "bots.importCreate", bot);
    signal?.("roster");
    return true;
  }
  if (path === "/rpc/bots/importMany") {
    outputJson(
      res,
      "bots.importMany",
      input.agents.map((_agent, index) => ({
        bot: seededBot(`import-many-${index + 1}`, `Imported ${index + 1}`, {
          title: `Imported ${index + 1}`,
        }),
      })),
    );
    signal?.("roster");
    return true;
  }
  if (path === "/rpc/bots/importGroups") {
    outputJson(
      res,
      "bots.importGroups",
      input.groups.map((group, index) => ({
        group: {
          id: `group-import-${index + 1}`,
          threadId: `thread-group-import-${index + 1}`,
          spaceId: SPACE,
          name: group.name,
          members: group.botIds.map((botId) => ({
            botId,
            name: botId,
            color: "#3EC5A8",
            avatarSet: "organic",
            status: "idle",
          })),
          pinned: false,
          sectionId: null,
          preview: "",
          unread: false,
          snoozedUntil: null,
          updatedAt: now(),
          createdAt: now(),
          archivedAt: null,
        },
      })),
    );
    signal?.("roster");
    return true;
  }
  return false;
}
