// B05 in-memory routines, runs and auxiliary messaging/email RPCs. All ids are fake probes.
import { createRequire } from "node:module";
import { BotEmailNameSchema } from "@rakazo/contracts/bot-email";
import { tsImport } from "tsx/esm/api";
import { bearer, json, rpcError } from "../fixture-http.mjs";

const { legacyRoutineFromSubscriptions, subscriptionsFromLegacyRoutine } = await tsImport(
  "@rakazo/contracts",
  import.meta.url,
);
const require = createRequire(new URL("../../../../packages/core/package.json", import.meta.url));
const { Cron } = require("croner");

const RUN_STATUSES = new Set([
  "queued",
  "leased",
  "running",
  "waiting_input",
  "waiting_takeover",
  "completed",
  "failed",
  "cancelled",
]);

let routines = [];
let runs = new Map();
let writes = [];
let emails = new Map();
let recipients = new Map();
let failReads = false;
let failWrites = false;
let historyError = false;
let testRunError = false;
let nextTestStatus = "completed";
let runSequence = 0;

function baseRoutine(id, botId, name, over = {}) {
  return {
    id,
    botId,
    name,
    prompt: `Run ${name}.`,
    crons: ["0 9 * * *"],
    timezone: "UTC",
    active: false,
    notify: true,
    inChat: false,
    webhookEnabled: false,
    githubEnabled: false,
    messageProvider: null,
    emailSenders: null,
    eventFilters: {},
    modelProvider: null,
    modelId: null,
    thinkingLevel: null,
    watch: null,
    watchState: null,
    lastRunAt: null,
    nextRunAt: null,
    endsAt: null,
    createdAt: "2026-12-20T09:00:00.000Z",
    ...over,
  };
}

function seedRun(id, botId, createdAt, over = {}) {
  return {
    id,
    botId,
    groupId: null,
    status: "completed",
    error: null,
    createdAt,
    startedAt: createdAt,
    lateSince: null,
    completedAt: createdAt,
    messageId: `message-${id}`,
    ...over,
  };
}

function seedRoutines() {
  const next = new Date(Date.now() + 3_600_000).toISOString();
  return [
    baseRoutine("routine-daily", "bot-1", "Daily brief", {
      active: true,
      nextRunAt: next,
      lastRunAt: "2026-12-26T09:00:00.000Z",
      createdAt: "2026-12-20T09:00:00.000Z",
      prompt: "Send the morning brief.",
      webhookEnabled: true,
      githubEnabled: true,
      messageProvider: "slack",
      emailSenders: "owner",
      sendToMessagingApp: false,
      eventFilters: {
        chat: { contains: ["invoice"], where: { from: ["ada@example.com"], channel: ["general"] } },
        webhook: { where: { action: ["created"] } },
      },
      editable: true,
      canUseInboundTriggers: true,
      runsAs: { name: "Ada", isViewer: true },
      scheduleDelayed: false,
    }),
    baseRoutine("routine-computer", "bot-1", "Computer checklist", {
      crons: ["0 9 * * 1"],
      createdAt: "2026-12-21T09:00:00.000Z",
      prompt: "Check this computer and report changes.",
      useComputer: false,
      sendToMessagingApp: true,
      editable: true,
      canUseInboundTriggers: true,
    }),
    baseRoutine("routine-once", "bot-1", "One-time reminder", {
      crons: ["@once"],
      createdAt: "2026-12-22T09:00:00.000Z",
      nextRunAt: next,
      prompt: "Send the reminder once.",
      editable: true,
    }),
    baseRoutine("routine-watch", "bot-1", "Stock watcher", {
      crons: [],
      active: true,
      nextRunAt: next,
      createdAt: "2026-12-23T09:00:00.000Z",
      prompt: "Report price changes.",
      watch: {
        kind: "http",
        url: "https://example.com/stock",
        track: ["price"],
        everyMinutes: 15,
        loud: false,
      },
      editable: true,
    }),
    baseRoutine("routine-shared", "bot-1", "Team digest", {
      crons: ["0 8 * * 1"],
      createdAt: "2026-12-24T09:00:00.000Z",
      prompt: "Send the team digest.",
      webhookEnabled: true,
      githubEnabled: true,
      emailSenders: "owner",
      editable: false,
      canUseInboundTriggers: false,
      runsAs: { name: "Sam", isViewer: false },
    }),
  ];
}

function seedRuns() {
  const byRoutine = new Map();
  const rows = [
    seedRun("run-daily-7", "bot-1", "2026-12-27T09:00:00.000Z"),
    seedRun("run-daily-6", "bot-1", "2026-12-26T09:00:00.000Z", {
      status: "failed",
      error: "Model provider rate limit exceeded. Try again later.",
      messageId: null,
    }),
    seedRun("run-daily-5", "bot-1", "2026-12-25T09:00:00.000Z", { messageId: null }),
    seedRun("run-daily-4", "bot-1", "2026-12-24T09:00:00.000Z", {
      status: "running",
      completedAt: null,
      messageId: null,
    }),
    seedRun("run-daily-3", "bot-1", "2026-12-23T09:00:00.000Z", {
      status: "queued",
      startedAt: null,
      completedAt: null,
      messageId: null,
    }),
    seedRun("run-daily-2", "bot-1", "2026-12-22T09:00:00.000Z", {
      status: "cancelled",
      completedAt: null,
      messageId: null,
    }),
    seedRun("run-daily-1", "bot-1", "2026-12-21T09:00:00.000Z", {
      groupId: "group-1",
      messageId: "group-message-1",
      lateSince: "2026-12-21T07:00:00.000Z",
    }),
  ];
  byRoutine.set("routine-daily", rows);
  return byRoutine;
}

function seedEmails() {
  return new Map([
    ["bot-1", { domain: "example.com", address: "alpha@example.com" }],
    ["bot-2", { domain: "example.com", address: "beta@example.com" }],
    ["market-topic-watch", { domain: "example.com", address: "topic-watch@example.com" }],
  ]);
}

function emailFor(botId) {
  return emails.get(botId) ?? { domain: "example.com", address: null };
}

function recipientsFor(botId) {
  return recipients.get(botId) ?? ["ada@example.com"];
}

export function resetRoutinesFixture() {
  routines = seedRoutines();
  runs = seedRuns();
  writes = [];
  emails = seedEmails();
  recipients = new Map();
  failReads = false;
  failWrites = false;
  historyError = false;
  testRunError = false;
  nextTestStatus = "completed";
  runSequence = 0;
}

function bad(res, message) {
  rpcError(res, 400, "BAD_REQUEST", message);
  return true;
}

function validCron(cron) {
  if (typeof cron !== "string" || !cron.trim()) return false;
  if (cron.trim() === "@once") return true;
  if (cron.trim().split(/\s+/).length !== 5) return false;
  try {
    new Cron(cron, { paused: true });
    return true;
  } catch {
    return false;
  }
}

function validTrigger(input, res) {
  if (!Array.isArray(input.crons) || input.crons.some((cron) => !validCron(cron))) {
    bad(res, "Invalid cron expression");
    return false;
  }
  if (input.crons.length > 1 && input.crons.some((cron) => cron.trim() === "@once")) {
    bad(res, "A one-time schedule can't be combined with other schedules.");
    return false;
  }
  return true;
}

function mergeDefined(target, input, keys) {
  for (const key of keys) if (input[key] !== undefined) target[key] = input[key];
}

// The API's stableStringify (packages/adapters), which the Harmony scripts cannot import.
function stableStringify(value) {
  if (Array.isArray(value)) return `[${value.map(stableStringify).join(",")}]`;
  if (value && typeof value === "object") {
    return `{${Object.keys(value)
      .sort()
      .map((key) => `${JSON.stringify(key)}:${stableStringify(value[key])}`)
      .join(",")}}`;
  }
  return JSON.stringify(value) ?? "null";
}

function publicRoutine(routine) {
  return {
    ...routine,
    subscriptions: routine.subscriptions ?? subscriptionsFromLegacyRoutine(routine),
    eventFilters: structuredClone(routine.eventFilters ?? {}),
  };
}

export function installRoutineTemplate(templateRoutines, botId) {
  if (routines.some((routine) => routine.botId === botId)) return;
  const createdAt = Date.now();
  templateRoutines.forEach((template, index) => {
    const routine = baseRoutine(`market-routine-${botId}-${index + 1}`, botId, template.name, {
      prompt: template.prompt,
      crons: [...template.crons],
      timezone: "UTC",
      active: false,
      createdAt: new Date(createdAt + index).toISOString(),
      editable: true,
      canUseInboundTriggers: true,
      sendToMessagingApp: false,
      useComputer: false,
    });
    routines.push(routine);
    runs.set(routine.id, []);
  });
}

function listHistory(res, input) {
  const routine = routines.find((row) => row.id === input.routineId);
  if (!routine) return bad(res, "Routine not found");
  const all = (runs.get(routine.id) ?? []).slice().sort((a, b) => {
    return Date.parse(b.createdAt) - Date.parse(a.createdAt) || b.id.localeCompare(a.id);
  });
  const limit = input.limit ?? 20;
  if (!Number.isInteger(limit) || limit < 1 || limit > 20) return bad(res, "Invalid history limit");
  let start = 0;
  if (input.before !== undefined) {
    if (
      !input.before ||
      typeof input.before.id !== "string" ||
      typeof input.before.createdAt !== "string"
    ) {
      return bad(res, "Invalid history cursor");
    }
    const index = all.findIndex(
      (run) => run.id === input.before.id && run.createdAt === input.before.createdAt,
    );
    if (index < 0) return bad(res, "Unknown history cursor");
    start = index + 1;
  }
  const page = all.slice(start, start + limit);
  const last = page.at(-1);
  json(res, 200, {
    json: {
      runs: page,
      nextCursor:
        start + limit < all.length && last ? { id: last.id, createdAt: last.createdAt } : null,
    },
  });
  return true;
}

export function handleRoutinesRpc(req, res, body) {
  const path = req.url;
  if (
    !path.startsWith("/rpc/routines/") &&
    path !== "/rpc/bots/emailAddress" &&
    path !== "/rpc/bots/claimEmailAddress" &&
    path !== "/rpc/bots/setEmailRecipient" &&
    path !== "/rpc/bots/ensureWebhookSecret" &&
    path !== "/rpc/messaging/status" &&
    path !== "/rpc/messaging/installations/list"
  ) {
    return false;
  }
  if (bearer(req) !== "fake-token") {
    rpcError(res, 401, "UNAUTHORIZED", "Session expired");
    return true;
  }
  if (failReads && (path === "/rpc/routines/list" || path === "/rpc/routines/history")) {
    res.destroy();
    return true;
  }
  if (historyError && path === "/rpc/routines/history") {
    return bad(res, "Could not load run history");
  }
  if (failWrites && path !== "/rpc/routines/list" && path !== "/rpc/routines/history") {
    return bad(res, "Routine write failed");
  }
  const input = JSON.parse(body || "{}").json ?? {};
  if (path === "/rpc/bots/emailAddress") {
    if (typeof input.botId !== "string" || !input.botId) return bad(res, "botId is required");
    json(res, 200, {
      json: { ...emailFor(input.botId), allowedRecipients: recipientsFor(input.botId) },
    });
    return true;
  }
  if (path === "/rpc/bots/claimEmailAddress") {
    if (typeof input.botId !== "string" || !input.botId) return bad(res, "botId is required");
    const parsed = BotEmailNameSchema.safeParse(input.name);
    if (!parsed.success) return bad(res, parsed.error.issues[0]?.message ?? "Invalid email name");
    const current = emailFor(input.botId);
    if (!current.domain) return bad(res, "This server does not receive email");
    if (current.address !== null) {
      rpcError(res, 409, "CONFLICT", "This bot already has an address.");
      return true;
    }
    const address = `${parsed.data}@${current.domain}`;
    const taken = [...emails.values()].some((email) => email.address === address);
    if (taken) {
      rpcError(res, 409, "CONFLICT", "That address isn't available");
      return true;
    }
    emails.set(input.botId, { domain: current.domain, address });
    writes.push({ procedure: path, input: { botId: input.botId, name: parsed.data } });
    json(res, 200, { json: { address } });
    return true;
  }
  if (path === "/rpc/bots/setEmailRecipient") {
    if (typeof input.botId !== "string" || !input.botId) return bad(res, "botId is required");
    if (
      typeof input.address !== "string" ||
      !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(input.address) ||
      typeof input.allow !== "boolean"
    ) {
      return bad(res, "Invalid recipient");
    }
    const separator = input.address.lastIndexOf("@");
    const normalized = `${input.address.slice(0, separator)}@${input.address.slice(separator + 1).toLowerCase()}`;
    const next = new Set(recipientsFor(input.botId));
    if (input.allow) next.add(normalized);
    else next.delete(normalized);
    recipients.set(input.botId, [...next]);
    writes.push({ procedure: path, input });
    json(res, 200, { json: [...next] });
    return true;
  }
  if (path === "/rpc/messaging/status") {
    json(res, 200, {
      json: {
        enabled: true,
        providers: ["slack"],
        addresses: {},
        openSignup: false,
        identities: [
          {
            id: "identity-alpha",
            provider: "slack",
            address: "ada",
            displayName: "Ada",
            botId: "bot-1",
            botName: "Alpha",
          },
          {
            id: "identity-topic-watch",
            provider: "slack",
            address: "ada",
            displayName: "Ada",
            botId: "market-topic-watch",
            botName: "Topic Watch",
          },
        ],
        channelBots: [],
        workspaceProviders: [],
      },
    });
    return true;
  }
  if (path === "/rpc/messaging/installations/list") {
    json(res, 200, { json: { available: false, personalLinkAvailable: false, installations: [] } });
    return true;
  }
  if (path === "/rpc/bots/ensureWebhookSecret") {
    if (typeof input.botId !== "string" || !input.botId) return bad(res, "botId is required");
    writes.push({ procedure: path, input, space: req.headers["x-rakazo-space-id"] ?? "" });
    json(res, 200, {
      json: { path: `/api/v1/bots/${input.botId}/webhook`, webhookConfigured: true },
    });
    return true;
  }
  if (path === "/rpc/routines/list") {
    if (typeof input.botId !== "string" || !input.botId) return bad(res, "botId is required");
    json(res, 200, {
      json: routines.filter((routine) => routine.botId === input.botId).map(publicRoutine),
    });
    return true;
  }
  if (path === "/rpc/routines/history") {
    if (typeof input.routineId !== "string") return bad(res, "routineId is required");
    return listHistory(res, input);
  }
  if (path === "/rpc/routines/create") {
    if (
      typeof input.botId !== "string" ||
      !input.botId ||
      typeof input.name !== "string" ||
      !input.name.trim() ||
      input.name.length > 80 ||
      typeof input.prompt !== "string" ||
      !input.prompt.trim() ||
      typeof input.timezone !== "string" ||
      !input.timezone
    ) {
      return bad(res, "Missing routine fields");
    }
    const candidate = {
      crons: input.crons ?? [],
      ...legacyRoutineFromSubscriptions(input.subscriptions ?? [], input.eventFilters?.watch),
      subscriptions: input.subscriptions ?? [],
      watch: input.watch ?? null,
    };
    if (!validTrigger(candidate, res)) return true;
    if (candidate.crons.includes("@once"))
      return bad(res, "One-shot schedules must be created from chat.");
    if (candidate.crons.length === 0 && candidate.subscriptions.length === 0 && !candidate.watch) {
      return bad(res, "Add a trigger");
    }
    if (candidate.watch && candidate.crons.length > 0)
      return bad(res, "A change trigger cannot share a schedule");
    if (candidate.emailSenders !== null && !["owner", "domain"].includes(candidate.emailSenders)) {
      return bad(res, "Invalid email senders");
    }
    const id = `routine-created-${routines.length + 1}`;
    const routine = baseRoutine(id, input.botId, input.name.trim(), {
      prompt: input.prompt.trim(),
      crons: candidate.crons,
      timezone: input.timezone,
      active: input.active ?? false,
      notify: input.notify ?? true,
      inChat: input.inChat ?? false,
      sendToMessagingApp: input.sendToMessagingApp,
      webhookEnabled: candidate.webhookEnabled,
      githubEnabled: candidate.githubEnabled,
      messageProvider: candidate.messageProvider,
      emailSenders: candidate.emailSenders,
      eventFilters: candidate.eventFilters,
      subscriptions: candidate.subscriptions,
      watch: candidate.watch,
      endsAt: input.endsAt ?? null,
      nextRunAt:
        input.active && candidate.crons.length
          ? new Date(Date.now() + 3_600_000).toISOString()
          : null,
      createdAt: new Date().toISOString(),
      editable: true,
      canUseInboundTriggers: true,
      useComputer: false,
    });
    if (routine.sendToMessagingApp === undefined) delete routine.sendToMessagingApp;
    routines.push(routine);
    runs.set(id, []);
    writes.push({ procedure: path, input, space: req.headers["x-rakazo-space-id"] ?? "" });
    json(res, 200, { json: publicRoutine(routine) });
    return true;
  }
  if (path === "/rpc/routines/update") {
    const routine = routines.find((row) => row.id === input.routineId);
    if (!routine) return bad(res, "Routine not found");
    // Same precondition as the API: the editor saves against the triggers it opened with.
    if (
      input.expectedSubscriptions !== undefined &&
      stableStringify(input.expectedSubscriptions) !==
        stableStringify(publicRoutine(routine).subscriptions)
    ) {
      rpcError(
        res,
        409,
        "CONFLICT",
        "Routine triggers changed. Reopen the routine to review them.",
      );
      return true;
    }
    if (input.name !== undefined && (typeof input.name !== "string" || !input.name.trim())) {
      return bad(res, "Name is required");
    }
    if (input.prompt !== undefined && (typeof input.prompt !== "string" || !input.prompt.trim())) {
      return bad(res, "Instruction is required");
    }
    if (input.active !== undefined && typeof input.active !== "boolean")
      return bad(res, "Invalid active value");
    if (input.crons !== undefined) {
      const candidate = { ...routine, crons: input.crons };
      if (!validTrigger(candidate, res)) return true;
      if (candidate.crons.includes("@once") && routine.crons.join(",") !== "@once") {
        return bad(res, "One-shot schedules must be created from chat.");
      }
    }
    if (input.useComputer === true && typeof input.prompt !== "string") {
      return bad(res, "Approving computer use requires the shown instruction");
    }
    const next = { ...routine };
    mergeDefined(next, input, [
      "name",
      "prompt",
      "crons",
      "timezone",
      "active",
      "notify",
      "inChat",
      "sendToMessagingApp",
      "useComputer",
      "subscriptions",
      "eventFilters",
      "watch",
      "endsAt",
    ]);
    if (input.subscriptions !== undefined) {
      Object.assign(
        next,
        legacyRoutineFromSubscriptions(input.subscriptions, next.eventFilters?.watch),
      );
    }
    if (!validTrigger(next, res)) return true;
    if (
      next.crons.length === 0 &&
      (next.subscriptions ?? subscriptionsFromLegacyRoutine(next)).length === 0 &&
      !next.watch
    ) {
      return bad(res, "Add a trigger");
    }
    if (next.watch && next.crons.length > 0)
      return bad(res, "A change trigger cannot share a schedule");
    if (input.active !== undefined || input.crons !== undefined) {
      next.nextRunAt =
        next.active && next.crons.length ? new Date(Date.now() + 3_600_000).toISOString() : null;
    }
    Object.assign(routine, next);
    writes.push({ procedure: path, input, space: req.headers["x-rakazo-space-id"] ?? "" });
    json(res, 200, { json: publicRoutine(routine) });
    return true;
  }
  if (path === "/rpc/routines/remove") {
    const index = routines.findIndex((row) => row.id === input.routineId);
    if (index < 0) return bad(res, "Routine not found");
    routines.splice(index, 1);
    runs.delete(input.routineId);
    writes.push({ procedure: path, input, space: req.headers["x-rakazo-space-id"] ?? "" });
    json(res, 200, { json: { ok: true } });
    return true;
  }
  if (path === "/rpc/routines/testRun") {
    const routine = routines.find((row) => row.id === input.routineId);
    if (!routine) return bad(res, "Routine not found");
    if (testRunError) return bad(res, "Could not run routine");
    runSequence += 1;
    const createdAt = new Date(Date.now() + runSequence).toISOString();
    const id = `run-test-${runSequence}`;
    const status = RUN_STATUSES.has(nextTestStatus) ? nextTestStatus : "completed";
    const run = seedRun(id, routine.botId, createdAt, {
      status,
      error: status === "failed" ? "Fixture routine failure" : null,
      messageId: status === "completed" ? `message-${id}` : null,
      completedAt: ["completed", "failed", "cancelled"].includes(status) ? createdAt : null,
    });
    runs.set(routine.id, [run, ...(runs.get(routine.id) ?? [])]);
    writes.push({ procedure: path, input, space: req.headers["x-rakazo-space-id"] ?? "" });
    json(res, 200, { json: { runId: id, groupId: null } });
    return true;
  }
  return false;
}

export function handleRoutinesControl(req, res, body) {
  if (req.url === "/__routineControl") {
    const input = body ? JSON.parse(body) : {};
    if (typeof input.failReads === "boolean") failReads = input.failReads;
    if (typeof input.failWrites === "boolean") failWrites = input.failWrites;
    if (typeof input.historyError === "boolean") historyError = input.historyError;
    if (typeof input.testRunError === "boolean") testRunError = input.testRunError;
    if (typeof input.nextTestStatus === "string" && RUN_STATUSES.has(input.nextTestStatus)) {
      nextTestStatus = input.nextTestStatus;
    }
    if (
      typeof input.emailBotId === "string" &&
      (typeof input.emailAddress === "string" || input.emailAddress === null)
    ) {
      emails.set(input.emailBotId, { domain: "example.com", address: input.emailAddress });
    }
    if (typeof input.scheduleDelayed === "boolean") {
      const routine = routines.find((row) => row.id === "routine-daily");
      if (routine) routine.scheduleDelayed = input.scheduleDelayed;
    }
    json(res, 200, { ok: true });
    return true;
  }
  if (req.url === "/__routineState") {
    json(res, 200, {
      routines: routines.map(publicRoutine),
      runs: Object.fromEntries(runs),
      writes,
      emails: Object.fromEntries(emails),
      failReads,
      failWrites,
      historyError,
      testRunError,
      nextTestStatus,
    });
    return true;
  }
  return false;
}
