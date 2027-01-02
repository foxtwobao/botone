// The Space surface of the offline fixture server (A1): spaces/list answers per selected Space
// (x-rakazo-space-id), every answer carries the Space list, a deleted Space answers 401, and a
// hold control keeps one spaces/list answer in flight so a switch can be driven under it.
// Every id and name here is a fake
// probe, never a real one.

import { seededBot } from "./bots/fixture.mjs";
import { outputJson } from "./bots/fixture-contract.mjs";
import { bearer, json, rpcError } from "./fixture-http.mjs";
import { activeGroups, archivedGroups } from "./group-fixture.mjs";
import { inboxCreatedSpaces, inboxSectionsFor, resetInboxFixture } from "./inbox/fixture.mjs";
import { schemaFor } from "./inbox/fixture-contract.mjs";

const SPACE_FAKE = "space-fake";
const SPACE_SECOND = "space-second";
const STALE = new Set(["space-stale"]);

// The server's current roster array; resetRoster rebuilds it, so resetSpaces re-points this.
let bots = [];
// One answer held in flight (the in-flight switch case); released on demand or dropped on reset.
let holdNext = false;
let failNext = false;
let held = [];
let failArchiveSpace = "";
let holdArchiveSpace = "";
const heldArchiveWrites = [];
let archiveWrites = [];
let secondBots = [];

function secondBot(id = "bot-s1", over = {}) {
  return seededBot(id, "Solo", {
    spaceId: SPACE_SECOND,
    color: "#6A6BF5",
    preview: "Only chat",
    updatedAt: "2026-11-21T09:30:00.000Z",
    archivedAt: null,
    ...over,
  });
}

function seedSecondBots() {
  return [
    secondBot(),
    secondBot("bot-s2", {
      name: "Second Archive",
      preview: "Archived elsewhere",
      archivedAt: "2026-11-20T09:00:00.000Z",
    }),
  ];
}

/** Every Space carries its own inbox rows, as the real SpaceNavigation schema does. */
function spaces() {
  return [
    {
      id: SPACE_FAKE,
      name: "Ada’s Space",
      inboxOrganizationId: "org-home",
      inboxOrganization: { id: "org-home", name: "Home organization" },
      isDefault: true,
      hasContent: true,
      hasGuests: false,
      canDelete: false,
      botCount: bots.length,
      bots: bots.filter((bot) => bot.archivedAt === null),
      groups: activeGroups(),
      externalConversations: [],
      botSections: inboxSectionsFor(SPACE_FAKE),
    },
    {
      id: SPACE_SECOND,
      name: "Second Space",
      inboxOrganizationId: "org-second",
      inboxOrganization: { id: "org-second", name: "Second organization" },
      isDefault: false,
      hasContent: true,
      hasGuests: false,
      canDelete: true,
      botCount: secondBots.length,
      bots: secondBots.filter((bot) => bot.archivedAt === null),
      groups: [],
      externalConversations: [],
      botSections: inboxSectionsFor(SPACE_SECOND),
    },
    ...inboxCreatedSpaces(),
  ];
}

export function navigation(spaceId) {
  const all = spaces();
  const current = all.find((space) => space.id === spaceId) ?? all[0];
  return { current, spaces: all, firstBotDue: false };
}

/** Re-points this fixture at the server's rebuilt roster array; drops a leftover held answer. */
export function resetSpaces(rosterBots) {
  bots = rosterBots;
  secondBots = seedSecondBots();
  resetInboxFixture(bots, activeGroups);
  failArchiveSpace = "";
  holdArchiveSpace = "";
  archiveWrites = [];
  for (const entry of heldArchiveWrites.splice(0)) entry.res.destroy();
  holdNext = false;
  failNext = false;
  for (const entry of held.splice(0)) entry.res.destroy();
}

function answerSpacesList(req, res, body) {
  const input = JSON.parse(body || "{}").json ?? {};
  const parsed = schemaFor("spaces.list", "input").safeParse(input);
  if (!parsed.success) {
    rpcError(res, 400, "BAD_REQUEST", "Invalid request");
    return;
  }
  if (bearer(req) !== "fake-token") {
    return rpcError(res, 401, "UNAUTHORIZED", "Session expired");
  }
  const space = req.headers["x-rakazo-space-id"] ?? "";
  if (STALE.has(space)) {
    return rpcError(res, 401, "UNAUTHORIZED", "Space inaccessible");
  }
  if (failNext) {
    res.destroy();
    return;
  }
  if (holdNext) {
    holdNext = false;
    held.push({ res, space });
    res.on("close", () => {
      held = held.filter((entry) => entry.res !== res);
    });
    return;
  }
  outputJson(res, "spaces.list", navigation(space));
}

function applyArchivedWrite(entry, signal) {
  const { req, res, input, space } = entry;
  if (req.url === "/rpc/bots/restore") {
    const source = space === SPACE_SECOND ? secondBots : bots;
    const bot = source.find((row) => row.id === input.botId);
    if (!bot) {
      rpcError(res, 404, "NOT_FOUND", "Bot not found");
      return;
    }
    bot.archivedAt = null;
    signal("roster");
    outputJson(res, "bots.restore", { ok: true });
    return;
  }
  const index = secondBots.findIndex((row) => row.id === input.botId);
  if (index < 0) {
    rpcError(res, 404, "NOT_FOUND", "Bot not found");
    return;
  }
  secondBots.splice(index, 1);
  signal("roster");
  outputJson(res, "bots.remove", { ok: true, removedGroupIds: [] });
}

/** Archive reads/writes that need a Space other than the globally selected one. */
function handleArchivedRoute(req, res, body, signal) {
  const space = req.headers["x-rakazo-space-id"] ?? "";
  if (req.url === "/rpc/bots/listArchived" || req.url === "/rpc/groups/listArchived") {
    if (bearer(req) !== "fake-token") {
      rpcError(res, 401, "UNAUTHORIZED", "Session expired");
      return true;
    }
    if (failArchiveSpace === space) {
      res.destroy();
      return true;
    }
    if (req.url === "/rpc/bots/listArchived") {
      const source = space === SPACE_SECOND ? secondBots : bots;
      outputJson(
        res,
        "bots.listArchived",
        source.filter((bot) => bot.archivedAt !== null),
      );
    } else {
      outputJson(res, "groups.listArchived", space === SPACE_SECOND ? [] : archivedGroups());
    }
    return true;
  }
  if (req.url === "/rpc/bots/restore") {
    const input = JSON.parse(body || "{}").json ?? {};
    const parsed = schemaFor("bots.restore", "input").safeParse(input);
    if (!parsed.success) {
      rpcError(res, 400, "BAD_REQUEST", "Invalid request");
      return true;
    }
    archiveWrites.push({ path: req.url, space, input: parsed.data });
    const entry = { req, res, input: parsed.data, space };
    if (holdArchiveSpace === space) heldArchiveWrites.push(entry);
    else applyArchivedWrite(entry, signal);
    return true;
  }
  if (space === SPACE_SECOND && req.url === "/rpc/bots/removePreview") {
    const input = JSON.parse(body || "{}").json ?? {};
    if (!schemaFor("bots.removePreview", "input").safeParse(input).success) {
      rpcError(res, 400, "BAD_REQUEST", "Invalid request");
      return true;
    }
    if (!secondBots.some((bot) => bot.id === input.botId)) {
      rpcError(res, 404, "NOT_FOUND", "Bot not found");
      return true;
    }
    outputJson(res, "bots.removePreview", []);
    return true;
  }
  if (space === SPACE_SECOND && req.url === "/rpc/bots/remove") {
    const input = JSON.parse(body || "{}").json ?? {};
    if (!schemaFor("bots.remove", "input").safeParse(input).success) {
      rpcError(res, 400, "BAD_REQUEST", "Invalid request");
      return true;
    }
    archiveWrites.push({ path: req.url, space, input });
    const entry = { req, res, input, space };
    if (holdArchiveSpace === space) heldArchiveWrites.push(entry);
    else applyArchivedWrite(entry, signal);
    return true;
  }
  if (req.url === "/__archiveControl") {
    const input = body ? JSON.parse(body) : {};
    if (typeof input.failSpace === "string") failArchiveSpace = input.failSpace;
    if (typeof input.holdSpace === "string") holdArchiveSpace = input.holdSpace;
    if (input.release === true) {
      holdArchiveSpace = "";
      for (const entry of heldArchiveWrites.splice(0)) applyArchivedWrite(entry, signal);
    }
    json(res, 200, { ok: true, failSpace: failArchiveSpace, held: heldArchiveWrites.length });
    return true;
  }
  if (req.url === "/__archiveState") {
    json(res, 200, { writes: archiveWrites, secondBots, held: heldArchiveWrites.length });
    return true;
  }
  return false;
}

/** spaces/list, archive controls and the two hold controls. */
export function handleSpaceRoute(req, res, body, signal) {
  if (handleArchivedRoute(req, res, body, signal)) return true;
  if (req.url === "/rpc/spaces/list") {
    answerSpacesList(req, res, body);
    return true;
  }
  if (req.url === "/__spacesState") {
    json(res, 200, { held: held.length, failNext });
    return true;
  }
  if (req.url === "/__failSpacesList") {
    failNext = true;
    json(res, 200, { ok: true });
    return true;
  }
  if (req.url === "/__holdSpacesList") {
    holdNext = true;
    json(res, 200, { ok: true });
    return true;
  }
  if (req.url === "/__releaseSpacesList") {
    failNext = false;
    for (const entry of held.splice(0)) {
      if (!entry.res.destroyed) {
        outputJson(entry.res, "spaces.list", navigation(entry.space));
      }
    }
    json(res, 200, { ok: true });
    return true;
  }
  return false;
}
