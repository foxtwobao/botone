// Offline B15 fixture: tickets, collections, pins, and bots import routes.
import { tsImport } from "tsx/esm/api";
import { seededBot } from "../bots/fixture.mjs";
import { outputJson, parseInput } from "../bots/fixture-contract.mjs";
import { bearer, json, rpcError } from "../fixture-http.mjs";
import { resetGroups, restoreFixtureGroup } from "../group-fixture.mjs";

const SPACE = "space-fake";
const BOARD_ID = "board-fake";

let state = null;
const {
  parseAgentImport,
  importedInstructions,
  agentImportSelection,
  agentImportUncheckedByDefault,
} = await tsImport("@rakazo/core", import.meta.url);
const { ticketInScope, GROUP_MEMBER_MIN, GROUP_MEMBER_MAX } = await tsImport(
  "@rakazo/contracts",
  import.meta.url,
);
const procedures = new Set([
  "tickets/list",
  "tickets/create",
  "tickets/move",
  "tickets/update",
  "collections/list",
  "collections/create",
  "collections/archive",
  "collections/records/list",
  "collections/records/save",
  "collections/records/archive",
  "pins/pin",
  "pins/unpin",
  "bots/importPreview",
  "bots/importCreate",
  "bots/importMany",
  "bots/importGroups",
]);

function now() {
  return "2026-11-21T10:00:00.000Z";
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

export function resetTasksFixture(bots) {
  if (!bots) {
    bots = [seededBot("bot-1", "Alpha"), seededBot("bot-2", "Beta")];
    resetGroups(bots);
  }
  state = {
    bots,
    imports: new Map(),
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
    nextBot: 1,
    nextTicket: 4,
    nextCollection: 3,
    nextRecord: 2,
  };
}

function refusal(status, code, reason, message) {
  return { status, code, message, ...(reason ? { data: { reason } } : {}) };
}

function importBot(request, batch) {
  const { importKey, ...payload } = request;
  const previous = state.imports.get(importKey);
  const digest = JSON.stringify(payload);
  if (previous) {
    if (previous.digest === digest) return { bot: previous.bot };
    return refusal(
      412,
      "PRECONDITION_FAILED",
      "import_reused",
      "This import was already used with different files or choices.",
    );
  }
  const plan = parseAgentImport(request.files, request.skillFiles);
  if ("error" in plan) return refusal(400, "BAD_REQUEST", null, plan.error);
  const name = request.name ?? plan.suggestedName;
  if (!name.trim()) return refusal(400, "BAD_REQUEST", "name_required", "This bot has no name.");
  const unchecked = new Set(agentImportUncheckedByDefault(plan));
  for (const id of request.workspaceFiles ?? []) unchecked.delete(id);
  const selection =
    request.selection ??
    agentImportSelection(plan, {
      unchecked,
      destinations: {},
      modelUsable: plan.model?.status === "ready",
    });
  for (const [key, items] of Object.entries(selection)) {
    if (!Array.isArray(items)) continue;
    const ids = items.map((item) => (typeof item === "string" ? item : item.id));
    if (
      new Set(ids).size !== ids.length ||
      ids.some((id) => !plan[key]?.some((entry) => entry.id === id))
    ) {
      return refusal(
        400,
        "BAD_REQUEST",
        "selection_mismatch",
        "The selection does not match the files.",
      );
    }
  }
  if (!batch && state.bots.some((bot) => bot.name === name && !bot.archivedAt)) {
    return refusal(
      409,
      "CONFLICT",
      "name_just_taken",
      "Something with the same name was just added. Try again.",
    );
  }
  const bot = seededBot(`import-bot-${state.nextBot++}`, name, {
    description: request.description ?? plan.suggestedDescription,
    instructions: importedInstructions(
      plan.source,
      plan.instructions.filter((item) => selection.instructions.includes(item.id)),
    ),
    instructionHistory: [],
  });
  if (importKey) state.imports.set(importKey, { digest, bot });
  state.bots.push(bot);
  return { bot };
}

function importGroup({ name, botIds }) {
  const ids = [...new Set(botIds)];
  if (ids.length < GROUP_MEMBER_MIN)
    return {
      error: "A group needs at least 2 imported bots.",
      data: { reason: "group_too_few_members" },
    };
  if (ids.length > GROUP_MEMBER_MAX)
    return {
      error: `A group can have at most ${GROUP_MEMBER_MAX} bots.`,
      data: { reason: "group_too_many_members" },
    };
  const bots = ids.map((id) => state.bots.find((bot) => bot.id === id && !bot.archivedAt));
  if (bots.some((bot) => !bot)) return { error: "Bot not found" };
  return { group: restoreFixtureGroup(name, bots) };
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
  const proc = path.slice(5);
  if (!path.startsWith("/rpc/") || !procedures.has(proc)) return false;
  if (bearer(req) !== "fake-token") {
    rpcError(res, 401, "UNAUTHORIZED", "Session expired");
    return true;
  }
  const contract = proc.replaceAll("/", ".");
  let input;
  try {
    input = parseInput(contract, JSON.parse(body || "{}").json);
  } catch (error) {
    if (!(error instanceof SyntaxError) && error.name !== "ZodError") throw error;
    rpcError(res, 400, "BAD_REQUEST", "Input validation failed");
    return true;
  }
  if (path === "/rpc/tickets/list") {
    const rows = state.tickets.filter(
      (row) =>
        ticketInScope(row, input.scope ?? "board") &&
        (!input.status || row.status === input.status),
    );
    outputJson(res, contract, { tickets: rows });
    return true;
  }
  if (path === "/rpc/collections/list") {
    outputJson(
      res,
      contract,
      state.collections.filter((row) => !row.archivedAt),
    );
    return true;
  }
  if (input.collectionId || proc.startsWith("pins/")) {
    const collection = state.collections.find(
      (row) => row.id === input.collectionId && !row.archivedAt,
    );
    if (!collection) {
      rpcError(res, 404, "NOT_FOUND", "List not found");
      return true;
    }
    if (proc === "collections/archive" && collection.kind === "calendar") {
      rpcError(res, 400, "BAD_REQUEST", "Cannot delete a calendar");
      return true;
    }
    if (proc === "collections/records/list") {
      outputJson(
        res,
        contract,
        state.records[input.collectionId].filter((row) => !row.archivedAt || input.includeArchived),
      );
      return true;
    }
  }
  if (proc === "bots/importPreview") {
    const plan = parseAgentImport(input.files, input.skillFiles);
    if ("error" in plan) rpcError(res, 400, "BAD_REQUEST", plan.error);
    else outputJson(res, contract, plan);
    return true;
  }
  state.writes.push(proc.startsWith("bots/") ? { path } : { path, input });
  if (path === "/rpc/tickets/create") {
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
  if (path === "/rpc/collections/create") {
    const created = collection(`collection-${state.nextCollection++}`, input.name, input.kind);
    created.recordCount = 0;
    if (input.memberOnly) created.memberUserId = "user-fake";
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
    row.archivedAt = input.archived ? now() : null;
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
  if (proc === "bots/importCreate") {
    const result = importBot(input, false);
    if (!result.bot) {
      json(res, result.status, { json: result });
      return true;
    }
    outputJson(res, contract, result.bot);
  } else if (proc === "bots/importMany") {
    outputJson(
      res,
      contract,
      input.agents.map((agent) => {
        const result = importBot(agent, true);
        return result.bot ? result : { error: result.message, data: result.data };
      }),
    );
  } else if (proc === "bots/importGroups") {
    outputJson(res, contract, input.groups.map(importGroup));
  } else return false;
  signal?.("roster");
  return true;
}
