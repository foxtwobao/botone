import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import {
  parseBotEmailName as upstreamParseBotEmailName,
  suggestedEmailName as upstreamSuggestedEmailName,
} from "@rakazo/contracts";
import { appContract } from "@rakazo/contracts/app-contract";
import {
  ENGLISH_CRON_LABELS,
  botChatApps as upstreamBotChatApps,
  chatConnections as upstreamChatConnections,
  cronFromPreset as upstreamCronFromPreset,
  defaultRoutineEndDay as upstreamDefaultEndDay,
  defaultCronPreset as upstreamDefaultPreset,
  formatCron as upstreamFormatCron,
  formatRoutineEnd as upstreamFormatRoutineEnd,
  routineHistoryPage as upstreamHistoryPage,
  mergeRoutineRunPages as upstreamMergePages,
  routineMessagingApp as upstreamMessagingApp,
  nextCronDate as upstreamNextCronDate,
  nextCronDateAcross as upstreamNextCronDateAcross,
  presetFromCron as upstreamPresetFromCron,
  messagingProviderName as upstreamProviderName,
  routineCopy as upstreamRoutineCopy,
} from "@rakazo/core";
import {
  routineRowDetail as upstreamRowDetail,
  routineTriggerRows as upstreamTriggerRows,
} from "@rakazo/mobile/lib/routines/routine.js";
import { routineSaveRequest as upstreamSaveRequest } from "@rakazo/mobile/lib/routines/routine-draft.js";
import { afterAll, describe, expect, it, vi } from "vitest";
import type * as decoderPort from "../entry/src/main/ets/contract/decode-routines.ets";
import type * as emailPort from "../entry/src/main/ets/features/routines/routine-email-rules.ets";
import type * as rulesPort from "../entry/src/main/ets/features/routines/routine-rules.ets";
import type * as schedulePort from "../entry/src/main/ets/features/routines/routine-schedule.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-routine-rules-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));
async function loadPort<T>(name: string, ...imports: string[]): Promise<T> {
  for (const each of [name, ...imports]) {
    const file = path.join(outDir, `${each}.ts`);
    mkdirSync(path.dirname(file), { recursive: true });
    writeFileSync(
      file,
      readFileSync(path.join(appRoot, `entry/src/main/ets/${each}.ets`), "utf8").replace(
        /from '(\.[^']*?)'/g,
        "from '$1.ts'",
      ),
    );
  }
  return (await import(pathToFileURL(path.join(outDir, `${name}.ts`)).href)) as T;
}
const schedule = await loadPort<typeof schedulePort>("features/routines/routine-schedule");
const rules = await loadPort<typeof rulesPort>(
  "features/routines/routine-rules",
  "features/routines/routine-schedule",
);
const decoder = await loadPort<typeof decoderPort>("contract/decode-routines", "contract/decode");
const email = await loadPort<typeof emailPort>("features/routines/routine-email-rules");

function schema(pathname: string) {
  const value = pathname
    .split(".")
    .reduce<Record<string, unknown>>(
      (current, key) => current[key] as Record<string, unknown>,
      appContract as unknown as Record<string, unknown>,
    );
  return (
    value["~orpc"] as { inputSchema: { safeParse: (input: unknown) => { success: boolean } } }
  ).inputSchema;
}

const rawRoutine = (id = "routine-daily", over: Record<string, unknown> = {}) => ({
  id,
  botId: "bot-1",
  name: "Daily brief",
  prompt: "Send the brief.",
  crons: ["0 9 * * *"],
  timezone: "UTC",
  active: true,
  notify: true,
  inChat: false,
  sendToMessagingApp: false,
  webhookEnabled: true,
  githubEnabled: true,
  messageProvider: "slack",
  emailSenders: "owner",
  eventFilters: {
    chat: { contains: ["invoice"], where: { from: ["ada@example.com"], channel: ["general"] } },
    webhook: { where: { action: ["created"] } },
  },
  modelProvider: null,
  modelId: null,
  thinkingLevel: null,
  watch: null,
  watchState: null,
  lastRunAt: "2026-12-26T09:00:00.000Z",
  nextRunAt: "2027-01-01T09:00:00.000Z",
  endsAt: null,
  createdAt: "2026-12-20T09:00:00.000Z",
  editable: true,
  canUseInboundTriggers: true,
  ...over,
});

const view = (raw: Record<string, unknown>) => {
  const decoded = decoder.decodeRoutine(raw as never);
  if (!decoded) throw new Error("test routine does not decode");
  return decoded;
};
const clean = (value: unknown) => JSON.parse(JSON.stringify(value));
const translate = (msgid: string, values?: Record<string, string | number>) =>
  msgid.replace(/\{(\w+)\}/g, (match, key) => String(values?.[key] ?? match));

function normalizedUpstream(request: ReturnType<typeof upstreamSaveRequest>) {
  if ("error" in request) return { kind: "error", error: request.error, body: null };
  if ("unchanged" in request) return { kind: "unchanged", error: "", body: null };
  if ("create" in request) return { kind: "create", error: "", body: clean(request.create) };
  return { kind: "update", error: "", body: clean(request.update) };
}

function compareSave(
  draft: rulesPort.MobileRoutineDraft,
  base: Record<string, unknown> | null,
  copyOf: Record<string, unknown> | null = null,
  zone = "UTC",
) {
  const actual = rules.routineSaveRequest(
    draft,
    base ? view(base) : null,
    "bot-1",
    zone,
    copyOf ? view(copyOf) : null,
  );
  const expected = upstreamSaveRequest(
    draft as never,
    base as never,
    "bot-1",
    zone,
    copyOf as never,
  );
  expect(clean(actual)).toEqual(clean(normalizedUpstream(expected)));
  return actual;
}

describe("Harmony routine schedules match @rakazo/core", () => {
  it("round-trips every preset and describes preset and advanced schedules identically", () => {
    expect(schedule.defaultCronPreset()).toEqual(upstreamDefaultPreset());
    const presets = [
      { freq: "Every hour", n: 3, unit: "minutes", time: "9:00 AM", cron: "" },
      { freq: "Every day", n: 3, unit: "minutes", time: "12:05 AM", cron: "" },
      { freq: "Weekdays", n: 3, unit: "minutes", time: "9:30 PM", cron: "" },
      { freq: "Every week", n: 3, unit: "minutes", time: "6:00 AM", cron: "" },
      { freq: "Every month", n: 3, unit: "minutes", time: "12:00 PM", cron: "" },
      { freq: "Interval", n: 45, unit: "minutes", time: "9:00 AM", cron: "" },
      { freq: "Interval", n: 3, unit: "hours", time: "9:00 AM", cron: "" },
      { freq: "Interval", n: 2, unit: "days", time: "9:00 AM", cron: "" },
      { freq: "Advanced", n: 3, unit: "minutes", time: "9:00 AM", cron: "15 2 * * 1,3" },
    ];
    for (const preset of presets) {
      const cron = schedule.cronFromPreset(preset);
      expect(cron).toBe(upstreamCronFromPreset(preset as never));
      expect(schedule.presetFromCron(cron)).toEqual(upstreamPresetFromCron(cron));
      expect(schedule.formatCron(cron, ENGLISH_CRON_LABELS as never)).toBe(
        upstreamFormatCron(cron, ENGLISH_CRON_LABELS),
      );
    }
    for (const cron of [
      "0 9 * * *",
      "30 18 * * 1-5",
      "0 9 15 * *",
      "15 6,12,18 * * 1,3,5",
      "7 9 * * 0,6",
      "5 */2 * * *",
      "30 4 * * *",
      "0 0 * JAN MON",
    ]) {
      expect(schedule.formatCron(cron, ENGLISH_CRON_LABELS as never)).toBe(
        upstreamFormatCron(cron, ENGLISH_CRON_LABELS),
      );
    }
  });

  it("rejects malformed cron before save and accepts the shared parser's common forms", () => {
    for (const cron of [
      "*/5 * * * *",
      "0 9 * * 1-5",
      "15 2 1 * *",
      "0 0 * JAN MON",
      "0 9-17/2 * * 1-5",
      "0 0 L * *",
    ]) {
      expect(schedule.validCronExpression(cron), cron).toBe(true);
      expect(() => upstreamNextCronDate(cron, new Date("2026-12-27T00:00:00.000Z"))).not.toThrow();
    }
    for (const cron of [
      "",
      "* * * *",
      "61 * * * *",
      "0 25 * * *",
      "0 0 32 * *",
      "*/0 * * * *",
      "0 0 * FOO *",
      "@once extra",
    ]) {
      expect(schedule.validCronExpression(cron), cron).toBe(false);
    }
    expect(schedule.validRoutineCrons(["@once"], true)).toBe(true);
    expect(schedule.validRoutineCrons(["@once"], false)).toBe(false);
    expect(schedule.validRoutineCrons(["@once", "0 9 * * *"], true)).toBe(false);
  });

  it("computes next runs and default end days in IANA zones like core", () => {
    const now = new Date("2026-12-27T10:15:00.000Z");
    for (const crons of [["0 9 * * *"], ["0 9 * * 1"], ["0 9 1 * *"], ["*/15 * * * *"]]) {
      const actual = schedule.nextCronDateAcross(crons, now, "America/New_York");
      const expected = upstreamNextCronDateAcross(crons, now, "America/New_York");
      expect(actual?.toISOString() ?? null).toBe(expected?.toISOString() ?? null);
      expect(schedule.defaultRoutineEndDay(crons, "America/New_York", now)).toBe(
        upstreamDefaultEndDay(crons, "America/New_York", now),
      );
    }
    const end = "2027-02-03T04:59:59.999Z";
    expect(schedule.isEndOfZonedDay(new Date(end), "America/New_York")).toBe(true);
  });
});

describe("Harmony routine draft and write rules match Expo", () => {
  it("builds create/update requests with schedules, triggers, preferences and timezone", () => {
    const created = rules.emptyRoutineDraft();
    created.name = "  Morning brief  ";
    created.prompt = "  Send the brief.  ";
    created.schedules = [
      { freq: "Every day", n: 3, unit: "minutes", time: "9:00 AM", cron: "" },
      { freq: "Advanced", n: 3, unit: "minutes", time: "9:00 AM", cron: "15 2 * * 1,3" },
    ];
    created.endsOn = "2027-02-01";
    created.sendToMessagingApp = true;
    const request = compareSave(created, null, null, "America/New_York");
    expect(request.kind).toBe("create");
    expect(request.body).toMatchObject({ endsAt: "2027-02-02T04:59:59.999Z" });
    expect(schema("routines.create").safeParse(request.body).success).toBe(true);

    const base = rawRoutine();
    const renamed = rules.draftFromRoutine(view(base));
    renamed.name = "Renamed brief";
    const update = compareSave(renamed, base);
    expect(update.kind).toBe("update");
    expect(schema("routines.update").safeParse(update.body).success).toBe(true);
    expect(update.body).toEqual({ routineId: "routine-daily", name: "Renamed brief" });
  });

  it("freezes the edit baseline across external refreshes and clears it on cancel", () => {
    const initial = view(rawRoutine());
    const session = new rules.RoutineEditSession();
    session.start(initial);
    const draft = rules.draftFromRoutine(session.value(initial.id)!);
    const refreshed = view(
      rawRoutine(initial.id, {
        prompt: "Edited elsewhere",
        crons: ["0 10 * * *"],
        active: false,
      }),
    );
    expect(refreshed.prompt).toBe("Edited elsewhere");
    expect(session.value(refreshed.id)).toEqual(initial);
    draft.name = "Renamed";
    const update = rules.routineSaveRequest(
      draft,
      session.value(refreshed.id),
      "bot-1",
      "UTC",
      null,
    );
    expect(update.kind).toBe("update");
    expect(update.body).toEqual({ routineId: initial.id, name: "Renamed" });
    expect(update.body).not.toHaveProperty("prompt");
    expect(update.body).not.toHaveProperty("crons");
    expect(update.body).not.toHaveProperty("active");
    expect(schema("routines.update").safeParse(update.body).success).toBe(true);
    expect(session.value("another-routine")).toBeNull();
    session.clear();
    expect(session.active()).toBe(false);
    expect(session.value(initial.id)).toBeNull();
  });

  it("preserves every web-only trigger on unrelated edits and removes only the chosen one", () => {
    const base = rawRoutine("routine-watch", {
      crons: [],
      watch: { kind: "http", url: "https://example.com/stock", everyMinutes: 15, loud: false },
    });
    const renamed = rules.draftFromRoutine(view(base));
    renamed.name = "Renamed watcher";
    const update = compareSave(renamed, base);
    expect(update.body).toEqual({ routineId: "routine-watch", name: "Renamed watcher" });
    expect(update.body).not.toHaveProperty("watch");
    expect(update.body).not.toHaveProperty("githubEnabled");

    const chatRemoved = rules.draftFromRoutine(view(rawRoutine()));
    chatRemoved.messageProvider = null;
    const removal = compareSave(chatRemoved, rawRoutine());
    expect(removal.body?.subscriptions?.map((row) => row.kind)).toEqual([
      "webhook",
      "git",
      "email",
    ]);
    expect(removal.body?.expectedSubscriptions?.map((row) => row.kind)).toEqual([
      "webhook",
      "git",
      "email",
      "chat",
    ]);
    expect(schema("routines.update").safeParse(removal.body).success).toBe(true);
  });

  it("preserves opaque Space and app subscriptions when another trigger changes", () => {
    const subscriptions = [
      { kind: "event", topic: "news.alert", contains: ["invoice"] },
      { kind: "app", provider: "example", app: "demo", event: "created", accountId: "account-1" },
    ];
    const base = rawRoutine("routine-events", {
      crons: [],
      webhookEnabled: false,
      githubEnabled: false,
      messageProvider: null,
      emailSenders: null,
      eventFilters: {},
      subscriptions,
    });
    const draft = rules.draftFromRoutine(view(base));
    expect(compareSave(draft, null, base).body?.subscriptions).toEqual(subscriptions);
    const update = compareSave(rules.addRoutineTrigger(draft, "webhook"), base);
    expect(update.body?.expectedSubscriptions).toEqual(subscriptions);
    expect(update.body?.subscriptions).toEqual([{ kind: "webhook" }, ...subscriptions]);
    expect(schema("routines.update").safeParse(update.body).success).toBe(true);
    const copy = rules.routineCopy(
      view({ ...base, canUseInboundTriggers: false }),
      "Copy",
      Date.now(),
    );
    expect(copy?.subscriptions).toEqual([]);
  });

  it("locks one-shot schedules and applies copy pause, expiry and inbound-trigger rules", () => {
    const oneShot = rawRoutine("routine-once", { crons: ["@once"] });
    expect(rules.routineScheduleLocked(view(oneShot))).toBe(true);
    expect(rules.routineCopy(view(oneShot), "Copy", Date.now())).toBeNull();
    const edited = rules.draftFromRoutine(view(oneShot));
    edited.prompt = "Changed once";
    expect(compareSave(edited, oneShot).body).toEqual({
      routineId: "routine-once",
      prompt: "Changed once",
    });

    const shared = rawRoutine("routine-shared", {
      editable: false,
      canUseInboundTriggers: false,
      endsAt: "2020-01-01T00:00:00.000Z",
      runsAs: { name: "Sam", isViewer: false },
    });
    const now = Date.parse("2026-12-27T00:00:00.000Z");
    const actualCopy = rules.routineCopy(view(shared), "Team digest (copy)", now);
    const expectedCopy = upstreamRoutineCopy(shared as never, "Team digest (copy)", now);
    expect(actualCopy?.active).toBe(false);
    expect(actualCopy?.endsAt).toBeNull();
    expect(actualCopy?.webhookEnabled).toBe(false);
    expect(actualCopy?.githubEnabled).toBe(false);
    expect(actualCopy?.emailSenders).toBeNull();
    expect(expectedCopy?.active).toBe(false);
    const copyDraft = rules.draftFromRoutine(actualCopy!);
    const upstreamCopyDraft = rules.draftFromRoutine(view(expectedCopy as never));
    expect(copyDraft).toEqual(upstreamCopyDraft);
    const request = compareSave(copyDraft, null, expectedCopy as never);
    expect(request.kind).toBe("create");
    expect(schema("routines.create").safeParse(request.body).success).toBe(true);
  });

  it("retains computer approval with events and serializes end dates only for schedules", () => {
    const base = rawRoutine("routine-computer", {
      webhookEnabled: false,
      githubEnabled: false,
      messageProvider: null,
      emailSenders: null,
      eventFilters: {},
      useComputer: false,
      sendToMessagingApp: true,
    });
    const draft = rules.draftFromRoutine(view(base));
    draft.useComputer = true;
    draft.endsOn = "2027-02-01";
    const request = compareSave(draft, base);
    expect(request.body).toMatchObject({
      routineId: "routine-computer",
      useComputer: true,
      prompt: base.prompt,
      endsAt: "2027-02-01T23:59:59.999Z",
    });
    expect(schema("routines.update").safeParse(request.body).success).toBe(true);
    const eventDraft = rules.addRoutineTrigger(draft, "webhook");
    expect(rules.routineDraftEventTriggered(eventDraft, view(base))).toBe(true);
    expect(eventDraft.useComputer).toBe(true);
    expect(compareSave(eventDraft, base).body).toEqual({
      routineId: "routine-computer",
      useComputer: true,
      prompt: base.prompt,
      expectedSubscriptions: [],
      subscriptions: [{ kind: "webhook" }],
    });
  });

  it("refuses empty fields, missing triggers and invalid cron without producing an RPC body", () => {
    for (const [name, prompt, error] of [
      ["", "Do it", "name"],
      ["Named", " ", "prompt"],
    ] as const) {
      const draft = rules.emptyRoutineDraft();
      draft.name = name;
      draft.prompt = prompt;
      draft.schedules = [upstreamDefaultPreset()];
      expect(rules.routineSaveRequest(draft, null, "bot-1", "UTC", null)).toMatchObject({
        kind: "error",
        error,
      });
    }
    const missing = rules.emptyRoutineDraft();
    missing.name = "Named";
    missing.prompt = "Do it";
    expect(rules.routineSaveRequest(missing, null, "bot-1", "UTC", null)).toMatchObject({
      kind: "error",
      error: "trigger",
    });
    missing.schedules = [{ ...upstreamDefaultPreset(), freq: "Advanced", cron: "not cron" }];
    expect(rules.routineSaveRequest(missing, null, "bot-1", "UTC", null)).toMatchObject({
      kind: "error",
      error: "cron",
    });
  });
});

describe("Harmony bot email names match the shared contract", () => {
  it("suggests the same claimable local part as Expo", () => {
    for (const name of [
      "Research Helper",
      "Müller's Bot!",
      "  Zoë  ",
      "研究",
      "Support Bot",
      "A",
      "Al",
      "a".repeat(80),
    ]) {
      expect(email.suggestedEmailName(name)).toBe(upstreamSuggestedEmailName(name));
    }
  });

  it("normalizes valid names and reports length, character and reserved-name problems", () => {
    for (const raw of [
      " Scout ",
      "a",
      "a".repeat(65),
      "not ok!",
      "double..dot",
      "postmaster",
      "support.ts",
      "rakazobot",
      "helper",
      "admiral",
      "scout-team",
      "my-support",
    ]) {
      const expected = upstreamParseBotEmailName(raw);
      const actual = email.parseBotEmailName(raw);
      expect(actual.problem || undefined).toBe(expected.problem);
      expect(actual.name || undefined).toBe(expected.name);
      expect(
        schema("bots.claimEmailAddress").safeParse({ botId: "bot-1", name: raw }).success,
      ).toBe(!expected.problem);
    }
  });
});

describe("Harmony routine summaries, messaging and history match upstream", () => {
  it("renders row details, trigger filters and owner/delayed states identically", ({
    onTestFinished,
  }) => {
    vi.setSystemTime(new Date("2026-12-27T00:00:00.000Z"));
    onTestFinished(() => vi.useRealTimers());
    for (const raw of [
      rawRoutine(),
      rawRoutine("paused", { active: false }),
      rawRoutine("delayed", { scheduleDelayed: true }),
      rawRoutine("shared", {
        editable: false,
        runsAs: { name: "Sam", isViewer: false },
        timezone: "America/New_York",
      }),
    ]) {
      expect(
        rules.routineRowDetail(
          view(raw),
          "UTC",
          "en",
          translate,
          ENGLISH_CRON_LABELS as never,
          new Date(),
        ),
      ).toBe(upstreamRowDetail(raw as never, "UTC"));
      expect(
        rules.routineTriggerRows(view(raw), "UTC", "en", translate, ENGLISH_CRON_LABELS as never),
      ).toEqual(upstreamTriggerRows(raw as never, "UTC"));
    }
    expect(upstreamFormatRoutineEnd("2027-02-01T04:59:59.999Z", "America/New_York", "en")).toBe(
      rules.formatRoutineEnd(
        "2027-02-01T04:59:59.999Z",
        "America/New_York",
        "en",
        new Date("2026-12-27T00:00:00.000Z"),
      ),
    );
  });

  it("matches chat app selection and provider labels", () => {
    const identities = [
      { botId: "bot-1", provider: "slack", replyOnly: false, workspaceSpaceId: "" },
      { botId: "bot-2", provider: "telegram-work", replyOnly: false, workspaceSpaceId: "" },
    ];
    const status = {
      identities,
      channelBots: [{ botId: "bot-1", provider: "slack", replyOnly: false, workspaceSpaceId: "" }],
      workspaceProviders: [],
    };
    expect(rules.routineMessagingApp("bot-1", identities)).toBe(
      upstreamMessagingApp("bot-1", identities),
    );
    expect(rules.botChatApps("bot-1", rules.chatConnections(status, []), ["slack"])).toEqual(
      upstreamBotChatApps("bot-1", upstreamChatConnections(status, []), ["slack"]),
    );
    for (const provider of ["slack", "telegram-work", "photon-home", "linq", "lark", "other"]) {
      expect(rules.messagingProviderName(provider)).toBe(upstreamProviderName(provider));
    }
  });

  it("uses first-page 5/older-page 20 cursors and de-duplicates shifted runs", () => {
    const run = (id: string) => ({
      id,
      botId: "bot-1",
      groupId: null,
      status: "completed",
      error: null,
      createdAt: "2026-12-27T09:00:00.000Z",
      startedAt: "2026-12-27T09:00:00.000Z",
      lateSince: null,
      completedAt: "2026-12-27T09:01:00.000Z",
      messageId: null,
    });
    const first = { runs: [run("a"), run("b")], nextCursor: null };
    const older = { runs: [run("b"), run("c")], nextCursor: null };
    expect(rules.mergeRoutineRunPages([first, older])).toEqual(upstreamMergePages([first, older]));
    expect(rules.routineHistoryPage("routine-1", null)).toEqual(
      upstreamHistoryPage("routine-1", null),
    );
    const cursor = { id: "b", createdAt: "2026-12-27T09:00:00.000Z" };
    expect(rules.routineHistoryPage("routine-1", cursor)).toEqual(
      upstreamHistoryPage("routine-1", cursor),
    );
    expect(rules.routineRunDestination({ ...run("a"), messageId: "message-1" })).toEqual({
      botId: "bot-1",
      groupId: "",
    });
    expect(
      rules.routineRunDestination({ ...run("a"), groupId: "group-1", messageId: "message-1" }),
    ).toEqual({
      botId: "",
      groupId: "group-1",
    });
    expect(rules.routineRunDestination(run("silent"))).toBeNull();
  });
});
