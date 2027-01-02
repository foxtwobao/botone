// B09a deterministic fixture: all RPC inputs and outputs cross the real appContract zod schemas.

import { outputJson } from "../bots/fixture-contract.mjs";
import { bearer, json, rpcError } from "../fixture-http.mjs";
import { schemaFor } from "./fixture-contract.mjs";

const paths = {
  "/rpc/botSections/create": "botSections.create",
  "/rpc/botSections/update": "botSections.update",
  "/rpc/botSections/remove": "botSections.remove",
  "/rpc/bots/update": "bots.update",
  "/rpc/bots/archive": "bots.archive",
  "/rpc/bots/reorder": "bots.reorder",
  "/rpc/groups/update": "groups.update",
  "/rpc/groups/remove": "groups.remove",
  "/rpc/groups/restore": "groups.restore",
  "/rpc/groups/archive": "groups.archive",
  "/rpc/threads/markUnread": "threads.markUnread",
  "/rpc/threads/markRead": "threads.markRead",
  "/rpc/threads/snooze": "threads.snooze",
  "/rpc/search/query": "search.query",
  "/rpc/runs/list": "runs.list",
  "/rpc/spaces/create": "spaces.create",
};
let state = null;

export function resetInboxFixture(bots, groups) {
  state = {
    bots,
    groups,
    writes: [],
    searchFails: 0,
    search: [],
    sections: [],
    sectionCounter: 0,
    spacesCreated: 0,
    extraSpaces: [],
  };
}

export function handleInboxRpc(req, res, body, signal) {
  const path = req.url;
  if (path === "/rpc/spaces/list") {
    // space-fixture owns this route, but uses these shared sections and created Spaces.
    return false;
  }
  if (!paths[path] && !path.startsWith("/__b09a")) return false;
  if (path.startsWith("/__b09a")) {
    const input = body ? JSON.parse(body) : {};
    if (path === "/__b09aState") return json(res, 200, state);
    if (path === "/__b09aSearch") {
      state.search = Array.isArray(input.hits) ? input.hits : [];
      state.searchFails = Math.max(0, Number(input.fail) || 0);
      return json(res, 200, { ok: true });
    }
    if (path === "/__b09aBot") {
      const bot = state.bots.find((row) => row.id === input.botId);
      if (bot) Object.assign(bot, input);
      return json(res, 200, { ok: true });
    }
    if (path === "/__b09aGroup") {
      const group = state.groups().find((row) => row.id === input.groupId);
      if (group) Object.assign(group, input);
      return json(res, 200, { ok: true });
    }
    return json(res, 200, { ok: true });
  }
  if (bearer(req) !== "fake-token") return rpcError(res, 401, "UNAUTHORIZED", "Session expired");
  const input = JSON.parse(body || "{}").json ?? {};
  const procedure = paths[path];
  const parsed = schemaFor(procedure, "input").safeParse(input);
  if (!parsed.success) return rpcError(res, 400, "BAD_REQUEST", "Invalid request");
  // Full profile/settings updates remain owned by their existing fixtures. This module handles
  // only the compact row writes so a B09a route cannot weaken the older bot-settings scenarios.
  if (path === "/rpc/bots/update" || path === "/rpc/groups/update") {
    const keys = Object.keys(parsed.data);
    const rowOnly =
      ["pinned", "sectionId"].some((key) => keys.includes(key)) ||
      (path === "/rpc/bots/update" && keys.length === 2 && keys.includes("notifyOnFinish"));
    if (!rowOnly) return false;
  }
  const spaceId = req.headers["x-rakazo-space-id"] || "space-fake";
  state.writes.push({ path, spaceId, input: parsed.data });
  if (path === "/rpc/search/query") {
    if (state.searchFails > 0) {
      state.searchFails -= 1;
      res.destroy();
      return;
    }
    const q = parsed.data.q.toLowerCase();
    return outputJson(res, procedure, {
      hits: state.search.filter((hit) => `${hit.title} ${hit.snippet}`.toLowerCase().includes(q)),
    });
  }
  if (path === "/rpc/runs/list") {
    const active = parsed.data.filter === "active";
    const runs = state.bots
      .filter((bot) =>
        active
          ? ["queued", "leased", "running", "waiting_input", "waiting_takeover"].includes(
              bot.status,
            )
          : bot.status !== "idle",
      )
      .map((bot) => ({
        runId: `run-${bot.id}`,
        botId: bot.id,
        botName: bot.name,
        groupId: null,
        groupName: null,
        threadId: `thread-${bot.id}`,
        status: bot.status,
        trigger: "user",
        notificationsEnabled: bot.notifyOnFinish,
        promptSnippet: bot.preview,
        agentMessage: null,
        updatedAt: bot.updatedAt,
      }));
    return outputJson(res, procedure, { runs });
  }
  if (path === "/rpc/spaces/create") {
    state.spacesCreated += 1;
    const id = `space-created-${state.spacesCreated}`;
    const space = {
      id,
      name: parsed.data.name,
      isDefault: false,
      hasContent: false,
      bots: [],
      groups: [],
      externalConversations: [],
      botSections: [],
      canDelete: true,
      hasGuests: false,
      botCount: 0,
      inboxOrganizationId: "org-home",
      inboxOrganization: { id: "org-home", name: "Home organization" },
    };
    state.extraSpaces.push(space);
    signal("roster");
    return outputJson(res, procedure, space);
  }
  if (path === "/rpc/botSections/create") {
    const now = new Date().toISOString();
    const section = {
      id: `section-${++state.sectionCounter}`,
      name: parsed.data.name,
      position: state.sections.length,
      createdAt: now,
      updatedAt: now,
    };
    if (parsed.data.botId) {
      const bot = state.bots.find((row) => row.id === parsed.data.botId);
      if (bot) bot.sectionId = section.id;
    }
    if (parsed.data.groupId) {
      const group = state.groups().find((row) => row.id === parsed.data.groupId);
      if (group) group.sectionId = section.id;
    }
    state.sections.push({ ...section, spaceId });
    signal("roster");
    return outputJson(res, procedure, section);
  }
  if (path === "/rpc/botSections/update") {
    const section = state.sections.find(
      (row) => row.id === parsed.data.sectionId && row.spaceId === spaceId,
    );
    if (!section) return rpcError(res, 404, "NOT_FOUND", "Section not found");
    section.name = parsed.data.name;
    section.updatedAt = new Date().toISOString();
    signal("roster");
    return outputJson(res, procedure, section);
  }
  if (path === "/rpc/botSections/remove") {
    const section = state.sections.find(
      (row) => row.id === parsed.data.sectionId && row.spaceId === spaceId,
    );
    if (!section) return rpcError(res, 404, "NOT_FOUND", "Section not found");
    let releasedBots = 0;
    let releasedGroups = 0;
    for (const bot of state.bots)
      if (bot.sectionId === section.id) {
        bot.sectionId = null;
        releasedBots += 1;
      }
    for (const group of state.groups())
      if (group.sectionId === section.id) {
        group.sectionId = null;
        releasedGroups += 1;
      }
    state.sections = state.sections.filter((row) => row.id !== section.id);
    signal("roster");
    return outputJson(res, procedure, { id: section.id, releasedBots, releasedGroups });
  }
  if (path === "/rpc/bots/update") {
    const bot = state.bots.find((row) => row.id === parsed.data.botId);
    if (!bot) return rpcError(res, 404, "NOT_FOUND", "Bot not found");
    for (const key of ["pinned", "notifyOnFinish", "sectionId"])
      if (parsed.data[key] !== undefined) bot[key] = parsed.data[key];
    bot.updatedAt = new Date().toISOString();
    signal("roster");
    return outputJson(res, procedure, bot);
  }
  if (path === "/rpc/bots/archive") {
    const bot = state.bots.find((row) => row.id === parsed.data.botId);
    if (!bot) return rpcError(res, 404, "NOT_FOUND", "Bot not found");
    bot.archivedAt = new Date().toISOString();
    signal("roster");
    return outputJson(res, procedure, { ok: true });
  }
  if (path === "/rpc/groups/update") {
    const group = state.groups().find((row) => row.id === parsed.data.groupId);
    if (!group) return rpcError(res, 404, "NOT_FOUND", "Group not found");
    for (const key of ["pinned", "sectionId"])
      if (parsed.data[key] !== undefined) group[key] = parsed.data[key];
    group.updatedAt = new Date().toISOString();
    signal("roster");
    return outputJson(res, procedure, group);
  }
  if (path === "/rpc/groups/archive") {
    const group = state.groups().find((row) => row.id === parsed.data.groupId);
    if (!group) return rpcError(res, 404, "NOT_FOUND", "Group not found");
    group.archivedAt = new Date().toISOString();
    signal("roster");
    return outputJson(res, procedure, { ok: true });
  }
  // The group fixture owns the backing array, including archived rows, not the active view.
  if (path === "/rpc/groups/remove" || path === "/rpc/groups/restore") return false;
  if (path === "/rpc/bots/reorder") {
    const expected = parsed.data.expectedBotIds;
    const actual = state.bots.filter((bot) => bot.archivedAt === null).map((bot) => bot.id);
    if (expected.join(",") !== actual.join(","))
      return rpcError(res, 409, "CONFLICT", "Bots changed");
    state.bots.sort((a, b) => parsed.data.botIds.indexOf(a.id) - parsed.data.botIds.indexOf(b.id));
    signal("roster");
    return outputJson(res, procedure, { ok: true });
  }
  if (path === "/rpc/threads/snooze") {
    const bot = state.bots.find((row) => row.id === parsed.data.botId);
    if (bot) bot.snoozedUntil = parsed.data.until;
    const group = state.groups().find((row) => row.id === parsed.data.groupId);
    if (group) group.snoozedUntil = parsed.data.until;
    signal("roster");
    return outputJson(res, procedure, { ok: true });
  }
  // Read/unread writes carry the same chat target; keep the row state truthful for the next read.
  if (path === "/rpc/threads/markUnread" || path === "/rpc/threads/markRead") {
    const unread = path === "/rpc/threads/markUnread";
    const bot = state.bots.find((row) => row.id === parsed.data.botId);
    const group = state.groups().find((row) => row.id === parsed.data.groupId);
    const chat = bot ?? group;
    if (chat && chat.unread !== unread) {
      chat.unread = unread;
      signal("roster");
    }
    // Let the thread fixture consume its one-shot unread divider boundary.
    if (!unread) return false;
    return outputJson(res, procedure, { ok: true });
  }
  return false;
}

export function inboxSectionsFor(spaceId) {
  return state.sections
    .filter((section) => section.spaceId === spaceId)
    .map(({ spaceId: _spaceId, ...section }) => section);
}

export function inboxCreatedSpaces() {
  return state.extraSpaces;
}
