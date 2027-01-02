// Bot CRUD, sharing, email, memory and scratchpad fixture. Routes not owned here stay in the
// roster/model/thread fixtures (notably bots/get, bots/update, bots/list and bots/archive).
import { tsImport } from "tsx/esm/api";
import { bearer, json, rpcError } from "../fixture-http.mjs";
import { activeGroups, groupsRemovedByBot, removeBotFromGroups } from "../group-fixture.mjs";
import { outputJson, validInput } from "./fixture-contract.mjs";

// Keep the documented plain-node fixture entry while resolving the real TS contract sources.
const { BOT_TEMPLATES } = await tsImport("@rakazo/core", import.meta.url);

const SPACE = "space-fake";
const AVATAR_SETS = ["organic", "graphic", "matte", "birds", "rakazo"];
let state = null;
const now = () => new Date().toISOString();

function baseBot(id, name, over = {}) {
  return {
    id,
    spaceId: SPACE,
    ownerId: "user-fake",
    name,
    title: "",
    description: "",
    instructions: "",
    instructionHistory: [],
    color: "#A97EFE",
    avatarSet: "organic",
    notifyOnFinish: true,
    dailyCheckIns: true,
    fleetManagement: true,
    crossSpaceCommunication: true,
    replyMode: "chat",
    conversationMode: "shared",
    access: "space",
    canChangeConversationMode: true,
    canEdit: true,
    canManageAccess: true,
    meetingVoiceAvailable: true,
    speakInInternalMeetings: false,
    speakInExternalMeetings: false,
    modelProvider: null,
    modelId: null,
    modelCredentialId: null,
    thinkingLevel: null,
    computerMode: "team",
    createdAt: now(),
    updatedAt: now(),
    voiceId: null,
    autoSpeak: false,
    threadId: `thread-${id}`,
    teamChatAmbientEnabled: false,
    teamChatRules: "",
    disabledBuiltinTools: [],
    webhookConfigured: false,
    spawnKey: null,
    memoryScope: null,
    pinned: false,
    sectionId: null,
    unread: false,
    snoozedUntil: null,
    parentBotId: null,
    preview: "",
    status: "idle",
    runErrorId: null,
    archivedAt: null,
    ...over,
  };
}

export function seededBot(id, name, over = {}) {
  return baseBot(id, name, {
    description: "A helpful test bot",
    instructions: "Be concise and helpful.",
    instructionHistory: [
      {
        id: `instructions-${id}-1`,
        instructions: "Answer briefly.",
        reason: "Initial version",
        createdAt: "2026-11-20T10:00:00.000Z",
      },
    ],
    color: "#3EC5A8",
    createdAt: "2026-11-01T10:00:00.000Z",
    updatedAt: "2026-11-21T10:00:00.000Z",
    ...over,
  });
}

function defaultAccess(botId) {
  return {
    botId,
    access: "space",
    spaceRole: "user",
    members: [],
    owners: [
      {
        userId: "user-fake",
        name: "Ada",
        email: "ada@example.com",
        isBotOwner: true,
        isSpaceOwner: true,
      },
    ],
    spaceMembers: [
      { userId: "user-fake", name: "Ada", email: "ada@example.com" },
      { userId: "user-ben", name: "Ben", email: "ben@example.com" },
    ],
    organizationSharing: {
      spaceName: "Fake Space",
      people: [{ userId: "user-cara", name: "Cara", email: "cara@example.com" }],
    },
    canRestrictReason: null,
    updatedAt: "2026-11-21T10:00:00.000Z",
  };
}

function seedMemory(botId) {
  return [
    {
      id: `memory-${botId}-index`,
      scope: "bot",
      botId,
      path: "MEMORY.md",
      content: `# ${botId === "bot-1" ? "Alpha" : "Bot"}\n\nProject Falcon uses native previews.`,
      revision: 1,
      updatedAt: "2026-11-21T10:00:00.000Z",
    },
    {
      id: `memory-${botId}-note`,
      scope: "bot",
      botId,
      path: "NOTES.md",
      content: "Remember to keep exports human readable.",
      revision: 1,
      updatedAt: "2026-11-21T10:00:00.000Z",
    },
  ];
}

export function resetBotsFixture(bots) {
  if (state) for (const entry of state.heldRemoves) entry.res.destroy();
  state = {
    bots,
    creates: 0,
    writes: [],
    work: new Map(),
    memories: new Map(),
    memberMemories: new Map(),
    suggestions: new Map(),
    access: new Map(),
    templates: BOT_TEMPLATES.map((template) => ({ ...template, botId: null, community: false })),
    shares: new Map(),
    failTemplates: false,
    emptyRoster: false,
    holdRemove: false,
    heldRemoves: [],
  };
  for (const bot of bots) {
    state.work.set(bot.id, [
      {
        id: `work-${bot.id}-1`,
        botId: bot.id,
        title: "Review the native preview",
        status: "open",
        notes: "Check both themes.",
        createdAt: now(),
        updatedAt: now(),
      },
      {
        id: `work-${bot.id}-2`,
        botId: bot.id,
        title: "Parked research",
        status: "parked",
        notes: "Resume after the settings pass.",
        createdAt: now(),
        updatedAt: now(),
      },
    ]);
    state.memories.set(bot.id, seedMemory(bot.id));
    state.memberMemories.set(bot.id, [
      {
        id: `memory-${bot.id}-member-index`,
        scope: "member",
        botId: bot.id,
        path: "MEMORY.md",
        content: "",
        revision: 1,
        updatedAt: now(),
      },
      {
        id: `memory-${bot.id}-member`,
        scope: "member",
        botId: bot.id,
        path: "MEMBER.md",
        content: "This member prefers concise replies.",
        revision: 1,
        updatedAt: now(),
      },
    ]);
    state.suggestions.set(bot.id, [
      {
        id: `suggestion-${bot.id}-1`,
        botId: bot.id,
        content: "Prefer deterministic offline tests.",
        mine: false,
        createdAt: now(),
      },
    ]);
    state.access.set(bot.id, defaultAccess(bot.id));
  }
}

function botOf(res, id) {
  const bot = state.bots.find((entry) => entry.id === id);
  if (!bot) rpcError(res, 404, "NOT_FOUND", "Bot not found");
  return bot;
}

function templateFingerprint(bot) {
  return `fingerprint-${bot.id}-${bot.updatedAt}`;
}

function sharingFor(bot) {
  const share = state.shares.get(bot.id) ?? { latest: null, listed: false };
  return { fingerprint: templateFingerprint(bot), latest: share.latest, listed: share.listed };
}

function sharedListings() {
  const listings = [];
  for (const [botId, share] of state.shares) {
    if (!share.listed || share.latest?.status !== "approved") continue;
    listings.push({
      ...share.latest.template,
      id: `shared-${botId}`,
      version: 1,
      botId: null,
      community: true,
    });
  }
  return listings;
}

function initializeNewBot(bot) {
  state.work.set(bot.id, []);
  state.memories.set(bot.id, seedMemory(bot.id));
  state.memberMemories.set(bot.id, []);
  state.suggestions.set(bot.id, []);
  state.access.set(bot.id, defaultAccess(bot.id));
}

function memoryRows(botId, scope) {
  if (scope === "member") return state.memberMemories.get(botId) ?? [];
  return state.memories.get(botId) ?? [];
}

function replaceMemory(botId, scope, document) {
  const rows = memoryRows(botId, scope);
  const index = rows.findIndex((entry) => entry.id === document.id);
  if (index >= 0) rows[index] = document;
  else rows.push(document);
}

function handleMemoryRpc(req, res, input) {
  if (req.url === "/rpc/memory/list") {
    const bot = botOf(res, input.botId);
    if (!bot) return true;
    outputJson(res, "memory.list", memoryRows(bot.id, input.scope === "member" ? "member" : "bot"));
    return true;
  }
  if (req.url === "/rpc/memory/suggestions") {
    const bot = botOf(res, input.botId);
    if (!bot) return true;
    outputJson(res, "memory.suggestions", {
      canReview: true,
      suggestions: state.suggestions.get(bot.id) ?? [],
    });
    return true;
  }
  if (req.url === "/rpc/memory/reviewSuggestion") {
    if (typeof input.suggestionId !== "string" || !["approve", "reject"].includes(input.decision)) {
      rpcError(res, 400, "BAD_REQUEST", "Invalid suggestion review");
      return true;
    }
    for (const [botId, suggestions] of state.suggestions) {
      const suggestion = suggestions.find((entry) => entry.id === input.suggestionId);
      if (!suggestion) continue;
      if (input.decision === "approve") {
        const content =
          typeof input.content === "string" ? input.content.trim() : suggestion.content;
        if (!content || content.length > 1000) {
          rpcError(res, 400, "BAD_REQUEST", "Invalid suggestion content");
          return true;
        }
        replaceMemory(botId, "bot", {
          id: `memory-${botId}-approved-${Date.now()}`,
          scope: "bot",
          botId,
          path: "LEARNINGS.md",
          content,
          revision: 1,
          updatedAt: now(),
        });
      }
      state.suggestions.set(
        botId,
        suggestions.filter((entry) => entry.id !== input.suggestionId),
      );
      outputJson(res, "memory.reviewSuggestion", { ok: true });
      return true;
    }
    rpcError(res, 404, "NOT_FOUND", "Suggestion not found");
    return true;
  }
  if (req.url === "/rpc/memory/update") {
    if (typeof input.documentId !== "string" || typeof input.content !== "string") {
      rpcError(res, 400, "BAD_REQUEST", "Invalid memory update");
      return true;
    }
    for (const [botId] of state.memories) {
      for (const scope of ["bot", "member"]) {
        const rows = memoryRows(botId, scope);
        const document = rows.find((entry) => entry.id === input.documentId);
        if (!document) continue;
        if (input.expectedRevision !== undefined && input.expectedRevision !== document.revision) {
          rpcError(res, 409, "CONFLICT", "This note changed");
          return true;
        }
        document.content = input.content;
        document.revision += 1;
        document.updatedAt = now();
        outputJson(res, "memory.update", document);
        return true;
      }
    }
    rpcError(res, 404, "NOT_FOUND", "This note no longer exists");
    return true;
  }
  if (req.url === "/rpc/memory/remove") {
    for (const [botId] of state.memories) {
      for (const scope of ["bot", "member"]) {
        const rows = memoryRows(botId, scope);
        const index = rows.findIndex((entry) => entry.id === input.documentId);
        if (index < 0) continue;
        if (rows[index].path === "MEMORY.md") {
          rpcError(res, 400, "BAD_REQUEST", "The memory index cannot be deleted");
          return true;
        }
        rows.splice(index, 1);
        json(res, 200, { json: { ok: true } });
        return true;
      }
    }
    rpcError(res, 404, "NOT_FOUND", "This note no longer exists");
    return true;
  }
  return false;
}

function handleScratchpadRpc(req, res, input) {
  if (req.url === "/rpc/scratchpad/list") {
    const bot = botOf(res, input.botId);
    if (!bot) return true;
    outputJson(
      res,
      "scratchpad.list",
      (state.work.get(bot.id) ?? []).filter((item) => item.status !== "done"),
    );
    return true;
  }
  if (req.url === "/rpc/scratchpad/create") {
    const bot = botOf(res, input.botId);
    if (!bot) return true;
    if (typeof input.title !== "string" || !input.title.trim() || input.title.trim().length > 200) {
      rpcError(res, 400, "BAD_REQUEST", "Invalid open-work title");
      return true;
    }
    const item = {
      id: `work-${bot.id}-${Date.now()}`,
      botId: bot.id,
      title: input.title.trim(),
      status: "open",
      notes: "",
      createdAt: now(),
      updatedAt: now(),
    };
    state.work.get(bot.id).unshift(item);
    outputJson(res, "scratchpad.create", item);
    return true;
  }
  if (req.url === "/rpc/scratchpad/update") {
    if (!["open", "parked", "done"].includes(input.status)) {
      rpcError(res, 400, "BAD_REQUEST", "Invalid open-work status");
      return true;
    }
    for (const items of state.work.values()) {
      const item = items.find((entry) => entry.id === input.itemId);
      if (!item) continue;
      item.status = input.status;
      item.updatedAt = now();
      outputJson(res, "scratchpad.update", item);
      return true;
    }
    rpcError(res, 404, "NOT_FOUND", "Open work not found");
    return true;
  }
  return false;
}

function applyBotRemoval(res, bot, input, signal) {
  const removedGroupIds = removeBotFromGroups(bot.id);
  state.bots.splice(
    state.bots.findIndex((entry) => entry.id === bot.id),
    1,
  );
  if (input.deleteMemories) {
    state.memories.delete(bot.id);
    state.memberMemories.delete(bot.id);
  }
  signal("roster");
  outputJson(res, "bots.remove", { ok: true, removedGroupIds });
}

export function handleBotsRpc(req, res, body, signal) {
  const botRoute =
    req.url.startsWith("/rpc/bots/") &&
    ![
      "/rpc/bots/get",
      "/rpc/bots/update",
      "/rpc/bots/list",
      "/rpc/bots/listArchived",
      "/rpc/bots/archive",
      "/rpc/bots/restore",
      "/rpc/bots/emailAddress",
      "/rpc/bots/claimEmailAddress",
      "/rpc/bots/setEmailRecipient",
    ].includes(req.url);
  const otherRoute =
    req.url.startsWith("/rpc/memory/") ||
    req.url.startsWith("/rpc/scratchpad/") ||
    req.url === "/rpc/export/bot" ||
    req.url === "/rpc/onboarding/start" ||
    req.url === "/rpc/onboarding/promptFocus";
  if (!botRoute && !otherRoute) return false;
  if (bearer(req) !== "fake-token") {
    rpcError(res, 401, "UNAUTHORIZED", "Session expired");
    return true;
  }
  const input = JSON.parse(body || "{}").json ?? {};
  if (
    (req.url === "/rpc/bots/create" && !validInput("bots.create", input)) ||
    (req.url === "/rpc/bots/removePreview" && !validInput("bots.removePreview", input)) ||
    (req.url === "/rpc/bots/remove" && !validInput("bots.remove", input))
  ) {
    rpcError(res, 400, "BAD_REQUEST", "Invalid request");
    return true;
  }
  if (state.failTemplates && req.url === "/rpc/bots/templates") {
    res.destroy();
    return true;
  }
  state.writes.push({ path: req.url, input });
  if (otherRoute) {
    if (handleMemoryRpc(req, res, input)) return true;
    if (handleScratchpadRpc(req, res, input)) return true;
  }
  if (req.url === "/rpc/onboarding/start") {
    const bot = botOf(res, input.botId);
    if (!bot) return true;
    outputJson(res, "onboarding.start", { ok: true, firstBot: false });
    return true;
  }
  if (req.url === "/rpc/onboarding/promptFocus") {
    if (!validInput("onboarding.promptFocus", input)) {
      rpcError(res, 400, "BAD_REQUEST", "Invalid focus prompt");
      return true;
    }
    const bot = botOf(res, input.botId);
    if (!bot) return true;
    outputJson(res, "onboarding.promptFocus", { ok: true });
    return true;
  }
  if (req.url === "/rpc/export/bot") {
    const bot = botOf(res, input.botId);
    if (!bot) return true;
    json(res, 200, {
      json: {
        version: 1,
        exportedAt: now(),
        bot: {
          name: bot.name,
          description: bot.description ?? "",
          instructions: bot.instructions ?? "",
          color: bot.color,
          avatarSet: bot.avatarSet,
        },
        memory: memoryRows(bot.id, "bot").map((doc) => ({ path: doc.path, content: doc.content })),
        routines: [],
        files: [],
        history: [],
      },
    });
    return true;
  }
  if (req.url === "/rpc/bots/templates") {
    outputJson(res, "bots.templates", [...state.templates, ...sharedListings()]);
    return true;
  }
  if (req.url === "/rpc/bots/createFromTemplate") {
    if (!validInput("bots.createFromTemplate", input)) {
      rpcError(res, 400, "BAD_REQUEST", "Invalid template input");
      return true;
    }
    const template = [...state.templates, ...sharedListings()].find(
      (entry) => entry.id === input.templateId,
    );
    if (!template) {
      rpcError(res, 404, "NOT_FOUND", "Template not found");
      return true;
    }
    const existing = template.botId ? state.bots.find((bot) => bot.id === template.botId) : null;
    if (existing) {
      outputJson(res, "bots.createFromTemplate", { bot: existing, created: false });
      return true;
    }
    if (template.version !== input.version) {
      json(res, 412, {
        json: {
          code: "PRECONDITION_FAILED",
          status: 412,
          message: "This template changed. Check it again.",
          data: { reason: "template_changed" },
        },
      });
      return true;
    }
    const source = template.botId ? state.bots.find((bot) => bot.id === template.botId) : null;
    const id = `bot-template-${template.id}`;
    const bot = baseBot(id, input.name ?? template.name, {
      description: template.description,
      instructions: template.instructions,
      ...(source ? { color: source.color, avatarSet: source.avatarSet } : {}),
    });
    state.bots.push(bot);
    initializeNewBot(bot);
    if (!template.community) {
      const stored = state.templates.find((entry) => entry.id === template.id);
      stored.botId = id;
    }
    signal("roster");
    outputJson(res, "bots.createFromTemplate", { bot, created: true });
    return true;
  }
  if (req.url === "/rpc/bots/templateSharing") {
    const bot = botOf(res, input.botId);
    if (!bot) return true;
    outputJson(res, "bots.templateSharing", sharingFor(bot));
    return true;
  }
  if (req.url === "/rpc/bots/shareTemplate") {
    const bot = botOf(res, input.botId);
    if (!bot) return true;
    if (
      !validInput("bots.shareTemplate", input) ||
      input.fingerprint !== templateFingerprint(bot)
    ) {
      rpcError(res, 409, "CONFLICT", "This bot changed. Refresh and try again.");
      return true;
    }
    const latest = {
      id: `template-share-${bot.id}`,
      status: "pending",
      reason: null,
      template: {
        name: bot.name,
        summary: input.summary,
        description: bot.description ?? "",
        instructions: bot.instructions,
        skills: [],
        routines: [],
        apps: [],
      },
      createdAt: now(),
    };
    state.shares.set(bot.id, { latest, listed: false });
    signal("botTemplates");
    outputJson(res, "bots.shareTemplate", latest);
    return true;
  }
  if (req.url === "/rpc/bots/unshareTemplate") {
    const bot = botOf(res, input.botId);
    if (!bot) return true;
    state.shares.delete(bot.id);
    signal("botTemplates");
    outputJson(res, "bots.unshareTemplate", { ok: true });
    return true;
  }
  if (req.url === "/rpc/bots/create") {
    if (typeof input.name !== "string" || !input.name.trim() || input.name.trim().length > 80) {
      rpcError(res, 400, "BAD_REQUEST", "Invalid bot name");
      return true;
    }
    if (input.avatarSet !== undefined && !AVATAR_SETS.includes(input.avatarSet)) {
      rpcError(res, 400, "BAD_REQUEST", "Invalid bot avatar set");
      return true;
    }
    state.creates += 1;
    const id = input.id ?? `bot-new-${state.creates}`;
    if (state.bots.some((entry) => entry.id === id)) {
      rpcError(res, 409, "CONFLICT", "Bot id already exists");
      return true;
    }
    const template = state.bots[0] ?? baseBot(id, input.name.trim());
    const bot = {
      ...template,
      ...baseBot(id, input.name.trim()),
      name: input.name.trim(),
      color: input.color ?? template.color,
      avatarSet: input.avatarSet ?? template.avatarSet,
      notifyOnFinish: input.notifyOnFinish ?? true,
      instructionHistory: [],
      threadId: `thread-${id}`,
      createdAt: now(),
      updatedAt: now(),
    };
    state.bots.push(bot);
    state.work.set(id, []);
    state.memories.set(id, seedMemory(id));
    state.memberMemories.set(id, []);
    state.suggestions.set(id, []);
    state.access.set(id, defaultAccess(id));
    signal("roster");
    outputJson(res, "bots.create", bot);
    return true;
  }
  if (req.url === "/rpc/bots/duplicate") {
    const source = botOf(res, input.botId);
    if (!source) return true;
    state.creates += 1;
    const id = `bot-copy-${state.creates}`;
    const copy = {
      ...source,
      id,
      name: `${source.name.slice(0, 75)} copy`,
      threadId: `thread-${id}`,
      archivedAt: null,
      preview: "",
      unread: false,
      createdAt: now(),
      updatedAt: now(),
    };
    state.bots.push(copy);
    state.work.set(id, []);
    state.memories.set(id, seedMemory(id));
    state.memberMemories.set(id, []);
    state.suggestions.set(id, []);
    state.access.set(id, defaultAccess(id));
    signal("roster");
    outputJson(res, "bots.duplicate", copy);
    return true;
  }
  if (req.url === "/rpc/bots/removePreview") {
    const bot = botOf(res, input.botId);
    if (!bot) return true;
    outputJson(
      res,
      "bots.removePreview",
      groupsRemovedByBot(bot.id).map((group) => ({ id: group.id, name: group.name })),
    );
    return true;
  }
  if (req.url === "/rpc/bots/remove") {
    const bot = botOf(res, input.botId);
    if (!bot) return true;
    if (typeof input.deleteMemories !== "boolean") {
      rpcError(res, 400, "BAD_REQUEST", "deleteMemories is required");
      return true;
    }
    if (state.holdRemove) {
      state.heldRemoves.push({ res, bot, input, signal });
      return true;
    }
    applyBotRemoval(res, bot, input, signal);
    return true;
  }
  if (req.url === "/rpc/bots/restoreInstructions") {
    const bot = botOf(res, input.botId);
    if (!bot) return true;
    const version = (bot.instructionHistory ?? []).find((entry) => entry.id === input.versionId);
    if (!version || input.expectedInstructions !== (bot.instructions ?? "")) {
      rpcError(res, 409, "CONFLICT", "Instructions changed. Refresh and try again.");
      return true;
    }
    bot.instructions = version.instructions;
    bot.updatedAt = now();
    outputJson(res, "bots.restoreInstructions", bot);
    return true;
  }
  if (req.url === "/rpc/bots/getAccess") {
    const bot = botOf(res, input.botId);
    if (!bot) return true;
    outputJson(res, "bots.getAccess", state.access.get(bot.id));
    return true;
  }
  if (req.url === "/rpc/bots/setAccess") {
    const bot = botOf(res, input.botId);
    if (!bot) return true;
    const access = state.access.get(bot.id);
    if (
      !["space", "selected"].includes(input.access) ||
      (input.spaceRole !== undefined && !["user", "editor"].includes(input.spaceRole)) ||
      (input.expectedUpdatedAt !== undefined && input.expectedUpdatedAt !== access.updatedAt)
    ) {
      rpcError(res, 409, "CONFLICT", "Access changed. Refresh and try again.");
      return true;
    }
    access.access = input.access;
    if (input.spaceRole !== undefined) access.spaceRole = input.spaceRole;
    if (input.members !== undefined) {
      if (
        !Array.isArray(input.members) ||
        input.members.some(
          (member) =>
            typeof member.userId !== "string" ||
            !member.userId ||
            !["user", "editor"].includes(member.role),
        )
      ) {
        rpcError(res, 400, "BAD_REQUEST", "Invalid access members");
        return true;
      }
      access.members = input.members.map((member) => {
        const person = access.spaceMembers.find((entry) => entry.userId === member.userId) ??
          access.organizationSharing.people.find((entry) => entry.userId === member.userId) ?? {
            userId: member.userId,
            name: "Member",
            email: "member@example.com",
          };
        return { ...person, role: member.role };
      });
    }
    access.updatedAt = now();
    outputJson(res, "bots.setAccess", access);
    return true;
  }
  if (req.url === "/rpc/bots/distribute") {
    const bot = botOf(res, input.botId);
    if (!bot) return true;
    const access = state.access.get(bot.id);
    if (input.expectedUpdatedAt !== access.updatedAt) {
      rpcError(res, 409, "CONFLICT", "Access changed. Refresh and try again.");
      return true;
    }
    const person = access.organizationSharing.people.find((entry) => entry.userId === input.userId);
    if (!person) {
      rpcError(res, 404, "NOT_FOUND", "Person not found");
      return true;
    }
    if (!access.spaceMembers.some((entry) => entry.userId === person.userId))
      access.spaceMembers.push(person);
    access.updatedAt = now();
    outputJson(res, "bots.distribute", access);
    return true;
  }
  rpcError(res, 404, "NOT_FOUND", "Not found");
  return true;
}

const AVATAR_PNG = Buffer.from(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVQI12P4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC",
  "base64",
);

export function handleBotsHttp(req, res) {
  if (!req.url.startsWith("/api/v1/bot-avatars/")) return false;
  if (bearer(req) !== "fake-token") {
    rpcError(res, 401, "UNAUTHORIZED", "Session expired");
    return true;
  }
  res.writeHead(200, { "content-type": "image/png", "cache-control": "no-store" });
  res.end(AVATAR_PNG);
  return true;
}

export function handleBotsControl(req, res, body) {
  if (req.url === "/__bots") {
    json(res, 200, {
      writes: state.writes,
      bots: state.bots,
      work: Object.fromEntries(state.work),
      memories: Object.fromEntries(state.memories),
      memberMemories: Object.fromEntries(state.memberMemories),
      suggestions: Object.fromEntries(state.suggestions),
      access: Object.fromEntries(state.access),
      groups: activeGroups(),
      templates: [...state.templates, ...sharedListings()],
      shares: Object.fromEntries(state.shares),
      heldRemoves: state.heldRemoves.length,
    });
    return true;
  }
  if (req.url === "/__botControl") {
    const input = body ? JSON.parse(body) : {};
    if (input.emptyRoster === true) state.bots.splice(0, state.bots.length);
    if (typeof input.failTemplates === "boolean") state.failTemplates = input.failTemplates;
    if (typeof input.bumpTemplate === "string") {
      const template = state.templates.find((entry) => entry.id === input.bumpTemplate);
      if (template) template.version += 1;
    }
    if (typeof input.templateBotId === "string" && typeof input.templateStatus === "string") {
      const share = state.shares.get(input.templateBotId);
      if (share?.latest && ["pending", "approved", "rejected"].includes(input.templateStatus)) {
        share.latest.status = input.templateStatus;
        share.latest.reason =
          input.templateStatus === "rejected"
            ? String(input.templateReason ?? "Needs a clearer summary.")
            : null;
        share.listed = input.templateStatus === "approved";
      }
    }
    if (typeof input.avatarBotId === "string") {
      const bot = state.bots.find((entry) => entry.id === input.avatarBotId);
      if (bot) {
        bot.color = `/api/v1/bot-avatars/space-fake/${bot.id}/0123456789abcdef0123456789abcdef`;
      }
    }
    if (typeof input.memoryRevision === "number" && typeof input.documentId === "string") {
      for (const [botId] of state.memories) {
        for (const scope of ["bot", "member"]) {
          const document = memoryRows(botId, scope).find((entry) => entry.id === input.documentId);
          if (document) document.revision = input.memoryRevision;
        }
      }
    }
    if (input.holdRemove === true) state.holdRemove = true;
    if (input.releaseRemove === true) {
      state.holdRemove = false;
      for (const entry of state.heldRemoves.splice(0)) {
        applyBotRemoval(entry.res, entry.bot, entry.input, entry.signal);
      }
    }
    json(res, 200, { ok: true });
    return true;
  }
  return false;
}
