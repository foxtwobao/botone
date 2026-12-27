import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { appContract } from "@rakazo/contracts";
import { afterAll, describe, expect, it } from "vitest";
import type * as decoderPort from "../entry/src/main/ets/contract/decode-routines.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-routine-decode-"));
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
const decoder = await loadPort<typeof decoderPort>("contract/decode-routines", "contract/decode");

function procedure(pathname: string) {
  const value = pathname
    .split(".")
    .reduce<Record<string, unknown>>(
      (current, key) => current[key] as Record<string, unknown>,
      appContract as unknown as Record<string, unknown>,
    );
  return value["~orpc"] as {
    inputSchema: { safeParse: (input: unknown) => { success: boolean } };
    outputSchema: { safeParse: (input: unknown) => { success: boolean } };
  };
}

const routine = (id = "routine-daily", over: Record<string, unknown> = {}) => ({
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
  rememberItems: false,
  webhookEnabled: true,
  githubEnabled: true,
  messageProvider: "slack",
  emailSenders: "owner",
  eventFilters: { chat: { contains: ["invoice"], where: { from: ["ada@example.com"] } } },
  modelProvider: null,
  modelId: null,
  thinkingLevel: null,
  watch: null,
  watchState: null,
  lastRunAt: "2026-12-26T09:00:00.000Z",
  nextRunAt: "2027-01-01T09:00:00.000Z",
  endsAt: null,
  scheduleDelayed: false,
  createdAt: "2026-12-20T09:00:00.000Z",
  editable: true,
  canUseInboundTriggers: true,
  runsAs: { name: "Ada", isViewer: true },
  useComputer: false,
  ...over,
});

const run = (id: string, over: Record<string, unknown> = {}) => ({
  id,
  botId: "bot-1",
  groupId: null,
  status: "completed",
  error: null,
  createdAt: "2026-12-27T09:00:00.000Z",
  startedAt: "2026-12-27T09:00:00.000Z",
  lateSince: null,
  completedAt: "2026-12-27T09:01:00.000Z",
  messageId: `message-${id}`,
  ...over,
});

describe("Harmony routine decoders stay bound to real appContract schemas", () => {
  it("verifies every consumed procedure and decodes complete routine rows oldest first", () => {
    for (const name of [
      "routines.list",
      "routines.create",
      "routines.update",
      "routines.remove",
      "routines.testRun",
      "routines.history",
      "bots.emailAddress",
      "bots.claimEmailAddress",
      "bots.ensureWebhookSecret",
      "messaging.status",
      "messaging.installations.list",
      "me",
    ]) {
      expect(procedure(name), `${name} exists`).toBeDefined();
    }
    const older = routine("routine-older", { createdAt: "2026-12-19T09:00:00.000Z" });
    const raw = [routine(), older];
    expect(procedure("routines.list").outputSchema.safeParse(raw).success).toBe(true);
    const decoded = decoder.decodeRoutines(raw);
    expect(decoded?.map((row) => row.id)).toEqual(["routine-older", "routine-daily"]);
    expect(decoded?.[1].eventFilters).toEqual([
      {
        trigger: "chat",
        contains: ["invoice"],
        where: [{ field: "from", values: ["ada@example.com"] }],
      },
    ]);
    expect(decoded?.[1].useComputer).toBe(false);
    expect(decoder.decodeRoutine(routine("bad", { active: "yes" }))).toBeNull();
    expect(decoder.decodeRoutine(routine("bad", { emailSenders: "everyone" }))).toBeNull();
    expect(decoder.decodeRoutine(routine("bad", { crons: [9] }))).toBeNull();
    expect(decoder.decodeRoutine(routine("bad", { watch: 9 }))).toBeNull();
  });

  it("decodes watch, event filters, history cursors and every run status", () => {
    const watched = routine("routine-watch", {
      crons: [],
      watch: { kind: "http", url: "https://example.com/stock", everyMinutes: 15, loud: false },
    });
    expect(procedure("routines.list").outputSchema.safeParse([watched]).success).toBe(true);
    expect(decoder.decodeRoutine(watched)?.watch).toEqual(watched.watch);
    const statuses = [
      "queued",
      "leased",
      "running",
      "waiting_input",
      "waiting_takeover",
      "completed",
      "failed",
      "cancelled",
    ];
    const history = {
      runs: statuses.map((status, index) =>
        run(`run-${status}`, {
          status,
          id: `run-${index}`,
          error: status === "failed" ? "Provider failed" : null,
          messageId: status === "completed" ? "message-done" : null,
        }),
      ),
      nextCursor: { id: "run-0", createdAt: "2026-12-27T09:00:00.000Z" },
    };
    expect(procedure("routines.history").outputSchema.safeParse(history).success).toBe(true);
    const decoded = decoder.decodeRoutineHistory(history);
    expect(decoded?.runs.map((row) => row.status)).toEqual(statuses);
    expect(decoded?.nextCursor).toEqual(history.nextCursor);
    expect(decoder.decodeRoutineHistory({ runs: [], nextCursor: { id: "missing" } })).toBeNull();
    expect(decoder.decodeRoutineRun(run("bad", { status: "succeeded" }))).toBeNull();
  });

  it("decodes only the email, messaging and test-run fields the editor consumes", () => {
    const email = { domain: "example.com", address: "alpha@example.com", allowedRecipients: [] };
    expect(procedure("bots.emailAddress").outputSchema.safeParse(email).success).toBe(true);
    expect(decoder.decodeBotEmail(email)).toEqual({
      domain: "example.com",
      address: "alpha@example.com",
    });
    const unclaimed = { domain: "example.com", address: null };
    expect(procedure("bots.emailAddress").outputSchema.safeParse(unclaimed).success).toBe(true);
    expect(decoder.decodeBotEmail(unclaimed)).toEqual(unclaimed);
    const claim = { botId: "bot-1", name: "topic-watch" };
    const claimed = { address: "topic-watch@example.com" };
    expect(procedure("bots.claimEmailAddress").inputSchema.safeParse(claim).success).toBe(true);
    expect(procedure("bots.claimEmailAddress").outputSchema.safeParse(claimed).success).toBe(true);
    expect(decoder.decodeClaimedEmailAddress(claimed)).toBe(claimed.address);
    expect(decoder.decodeClaimedEmailAddress({ address: null })).toBeNull();
    const messaging = {
      enabled: true,
      providers: ["slack"],
      openSignup: false,
      identities: [
        {
          id: "identity-1",
          provider: "slack",
          address: "ada",
          botId: "bot-1",
          botName: "Alpha",
        },
      ],
      channelBots: [],
      workspaceProviders: [],
    };
    expect(procedure("messaging.status").outputSchema.safeParse(messaging).success).toBe(true);
    expect(decoder.decodeMessagingStatus(messaging)?.identities[0].botId).toBe("bot-1");
    const installations = {
      available: false,
      installations: [
        { id: "install-1", provider: "slack", workspaceName: "Example", botId: "bot-1" },
      ],
    };
    expect(
      procedure("messaging.installations.list").outputSchema.safeParse(installations).success,
    ).toBe(true);
    expect(decoder.decodeMessagingInstallations(installations)?.[0].provider).toBe("slack");
    expect(decoder.decodeRoutineTestRun({ runId: "run-1", groupId: null })).toEqual({
      runId: "run-1",
      groupId: null,
    });
    expect(decoder.decodeAccountEmail({ email: "ada@example.com" })).toBe("example.com");
    expect(
      decoder.decodeWebhookReady({ path: "/api/v1/bots/bot-1/webhook", webhookConfigured: true }),
    ).toBe(true);
    expect(
      procedure("bots.ensureWebhookSecret").inputSchema.safeParse({ botId: "bot-1" }).success,
    ).toBe(true);
    expect(
      procedure("routines.testRun").inputSchema.safeParse({ routineId: "routine-daily" }).success,
    ).toBe(true);
  });
});
