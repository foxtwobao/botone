// Differential check for the thread block ports. live-blocks.ets folds a live message's blocks
// exactly as core's reduceLiveMessageBlocks does: the committed layer-2 fixture first, then seeded
// update sequences against the real core, so drift goes red here and not only on a device. It also
// pins what block-view.ets shows for the blocks this device cannot answer, and what a choice tap
// sends. The ports are the .ets sources loaded as erasable TS, the same trick the other harmony
// port tests use.
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { MessageBlock, RoutineEventChange } from "@rakazo/contracts";
import * as core from "@rakazo/core";
import { routineEventLabel } from "@rakazo/mobile/lib/messages/routine-event-label.js";
import { afterAll, describe, expect, it } from "vitest";
import type * as blockViewPort from "../entry/src/main/ets/thread/block-view.ets";
import type * as choiceAnswerPort from "../entry/src/main/ets/thread/choice-answer.ets";
import type * as liveBlocksPort from "../entry/src/main/ets/thread/live-blocks.ets";
import { readCatalog } from "../scripts/po.ts";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
// A directory of this run's own: two runs (another worktree, another worker) must not read each
// other's copy of the port.
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-blocks-port-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));

/** One port as erasable TS; a port that imports a sibling port gets its own copy of it. */
async function loadPort<T>(name: string, ...imports: string[]): Promise<T> {
  for (const each of [name, ...imports]) {
    writeFileSync(
      path.join(outDir, `${each}.ts`),
      readFileSync(path.join(appRoot, `entry/src/main/ets/thread/${each}.ets`), "utf8")
        .replace(/from '\.\/([a-z-]+)'/g, "from './$1.ts'")
        .replace(/Record<string, Object>/g, "Record<string, object>"),
    );
  }
  return (await import(pathToFileURL(path.join(outDir, `${name}.ts`)).href)) as T;
}

type Blocks = Record<string, object>[];
type Update =
  | { type: "progress"; payload: Record<string, unknown> }
  | { type: "tool"; name: string };

const live = await loadPort<typeof liveBlocksPort>("live-blocks");
const view = await loadPort<typeof blockViewPort>("block-view", "choice-answer", "approval-view");
const choice = await loadPort<typeof choiceAnswerPort>("choice-answer");

function fold(blocks: Blocks, update: Update): Blocks {
  return update.type === "progress"
    ? live.reduceLiveMessageBlocks(blocks, "progress", update.payload, "")
    : live.reduceLiveMessageBlocks(blocks, "tool", {}, update.name);
}

const fixture = JSON.parse(
  readFileSync(path.join(appRoot, "contract/fixtures/thread.json"), "utf8"),
) as { blocks: { name: string; current: Blocks; updates: Update[]; expected: Blocks[] }[] };

// One update of every kind the reducer branches on, in the shapes the server sends.
const UPDATES: Update[] = [
  { type: "progress", payload: { delta: "Checking the" } },
  { type: "progress", payload: { delta: " file now." } },
  { type: "progress", payload: { delta: " Next one" } },
  { type: "progress", payload: { shown: true, delta: " shown" } },
  { type: "tool", name: "read_file" },
  { type: "tool", name: "web_search" },
  { type: "progress", payload: { thinkingDelta: "weighing " } },
  { type: "progress", payload: { thinkingDelta: "options" } },
  { type: "progress", payload: { activity: true, text: "Reading: notes.txt" } },
  {
    type: "progress",
    payload: {
      activity: true,
      text: "Retrying",
      modelRetry: true,
      quotaRetryAt: 1_767_225_600_000,
    },
  },
  { type: "progress", payload: { reset: true } },
  { type: "progress", payload: { text: "Checking the file now. Full replacement." } },
];

const catalogs = Object.fromEntries(
  ["en", "zh-CN", "zh-TW"].map((locale) => [
    locale,
    readCatalog(path.join(appRoot, "../../packages/i18n/locales"), locale),
  ]),
) as Record<string, Record<string, string>>;

/** Every shipped catalog carries a translation for the msgid. */
function expectTranslated(msgid: string): void {
  expect(msgid).not.toBe("");
  for (const [locale, catalog] of Object.entries(catalogs)) {
    expect(
      catalog[msgid],
      `${locale} has no translation for ${JSON.stringify(msgid)}`,
    ).toBeDefined();
  }
}

describe("harmony live blocks", () => {
  it("folds the committed fixture like the device replay does", () => {
    for (const scenario of fixture.blocks) {
      let blocks = scenario.current;
      scenario.updates.forEach((update, index) => {
        blocks = fold(blocks, update);
        expect(blocks, `${scenario.name} #${index}`).toEqual(scenario.expected[index]);
      });
    }
  });

  it("folds seeded update sequences like core", () => {
    // A linear congruential generator: the same sequences every run, on every machine.
    let seed = 20_261_121;
    const next = (bound: number): number => {
      seed = (seed * 1_103_515_245 + 12_345) % 2_147_483_648;
      return seed % bound;
    };
    for (let run = 0; run < 300; run += 1) {
      let port: Blocks = [];
      let reference: ReturnType<typeof core.reduceLiveMessageBlocks> = [];
      const trace: string[] = [];
      for (let step = 0; step < 10; step += 1) {
        const update = UPDATES[next(UPDATES.length)]!;
        trace.push(JSON.stringify(update));
        port = fold(port, update);
        reference = core.reduceLiveMessageBlocks(reference, update);
        expect(port, trace.join(" → ")).toEqual(reference);
      }
    }
  });
});

describe("harmony block views", () => {
  it("decodes a schema-parsed computer block into the native card", () => {
    const block = MessageBlock.parse({
      kind: "computer",
      state: "Needs you",
      text: "Please **sign in** to [Example](https://example.com)",
    });
    const decoded = view.blockView(block as Record<string, object>);
    expect(decoded.tier).toBe(view.TIER_FULL);
    expect(decoded.computer).toEqual({ state: "Needs you", text: block.text });
    expect(view.drawsNothing([block as Record<string, object>])).toBe(false);
    expect(view.blockView({ kind: "computer", text: "missing state" }).tier).toBe(
      view.TIER_PLACEHOLDER,
    );
  });

  it("keeps desktop questions read-only even when the run is active", () => {
    const pending = view.blockView({
      kind: "ask",
      text: "Which file?",
      nativeRequestId: "id",
      nativeDelivery: "pending",
      status: "pending",
      input: "text",
    });
    expect(pending.ask).toMatchObject({ answerable: false, answered: false, textInput: false });
  });

  it("shows a protected ask read-only and never its answer", () => {
    const pending = view.blockView({
      kind: "ask",
      text: "Password?",
      detail: "For example.com",
      input: "secret",
      status: "pending",
    });
    expect(pending.tier).toBe(view.TIER_FULL);
    expect(pending.text).toBe("Password?");
    expect(pending.ask?.detail).toBe("For example.com");
    expect(pending.ask?.answerable).toBe(false);

    const answered = view.blockView({
      kind: "ask",
      text: "Password?",
      input: "secret",
      status: "answered",
      answer: "hunter2",
    });
    expect(answered.ask?.answered).toBe(true);
    expect(answered.ask?.answer).toBe("");

    // An approval still answers here, and keeps its answer to show.
    const approval = view.blockView({
      kind: "ask",
      text: "Allow?",
      status: "answered",
      answer: "allow",
      actions: [{ id: "allow", label: "Allow" }],
    });
    expect(approval.ask?.answer).toBe("allow");

    // A card that says nothing is still the placeholder.
    expect(view.blockView({ kind: "ask", input: "secret", status: "pending" }).tier).toBe(
      view.TIER_PLACEHOLDER,
    );
  });

  it("renders thinking and a cloud agent as text", () => {
    expect(view.blockView({ kind: "thinking", text: "weighing" }).tier).toBe(view.TIER_FULL);
    const agent = view.blockView({ kind: "cloud_agent", title: "Fix login", status: "running" });
    expect(agent.tier).toBe(view.TIER_TEXT);
    expect(agent.title).toBe("Fix login");
    expect(agent.text).toBe("running");
  });

  it("decodes MCP approvals and keeps terminal cards visible", () => {
    const pending = view.blockView({
      kind: "mcp_approval",
      name: "Example MCP",
      serverId: "server-1",
      transport: "streamable-http",
      endpoint: "https://example.com/mcp",
      needsOAuth: true,
      status: "pending",
    });
    expect(pending.tier).toBe(view.TIER_FULL);
    expect(pending.mcp).toEqual({
      name: "Example MCP",
      serverId: "server-1",
      transport: "streamable-http",
      endpoint: "https://example.com/mcp",
      needsOAuth: true,
      status: "pending",
    });
    expect(
      view.drawsNothing([
        {
          kind: "mcp_approval",
          name: "Example MCP",
          serverId: "server-1",
          transport: "stdio",
          endpoint: null,
          needsOAuth: false,
          status: "dismissed",
        },
      ]),
    ).toBe(false);
    expect(view.blockView({ kind: "mcp_approval", name: "Missing server" }).tier).toBe(
      view.TIER_PLACEHOLDER,
    );
  });

  it("keeps expired and dismissed asks read-only with their exact state", () => {
    const expired = view.blockView({
      kind: "ask",
      text: "Continue?",
      status: "pending",
      expired: true,
      actions: [
        { id: "allow", label: "Allow" },
        { id: "deny", label: "Deny" },
      ],
    });
    expect(expired.ask?.answerable).toBe(false);
    expect(expired.ask?.expired).toBe(true);
    const dismissed = view.blockView({
      kind: "ask",
      text: "Continue?",
      status: "answered",
      dismissed: true,
      answer: "deny",
      actions: [
        { id: "allow", label: "Allow" },
        { id: "deny", label: "Deny" },
      ],
    });
    expect(dismissed.ask?.dismissed).toBe(true);
    expect(dismissed.ask?.answer).toBe("deny");
  });

  it("reads every routine change and cloud agent status through a catalog msgid", () => {
    for (const change of RoutineEventChange.options) {
      const msgid = view.routineEventMsgid(change);
      expectTranslated(msgid);
      expect(msgid).toBe(routineEventLabel({ kind: "routine_event", change, name: "{name}" }));
    }
    expect(view.routineEventMsgid("archived")).toBe("");
    for (const status of ["running", "finished", "failed", "cancelled", "expired"]) {
      expectTranslated(view.cloudAgentStatusMsgid(status));
    }
    expect(view.cloudAgentStatusMsgid("paused")).toBe("");
  });

  it("draws nothing for a message with no block, empty lines, only quiet blocks, or a dismissed card", () => {
    const dismissed = {
      kind: "choice",
      question: "Pick one",
      options: [{ id: "a", letter: "A", label: "Alpha" }],
      answerId: choice.DISMISSED_CHOICE_ANSWER_ID,
    };
    // The row the transcript drops: nothing yet, a tool line with no words, a dismissed card.
    expect(view.drawsNothing([])).toBe(true);
    expect(view.drawsNothing([{ kind: "progress", text: "", activity: true }])).toBe(true);
    expect(view.drawsNothing([dismissed])).toBe(true);
    // Quiet blocks say what the bot is doing, not what it says: the working row speaks for them,
    // so a message of only those leaves no row (core isToolActivityBlock).
    expect(view.drawsNothing([{ kind: "thinking", text: "weighing" }])).toBe(true);
    expect(view.drawsNothing([{ kind: "steps", steps: [{ label: "Read", count: 2 }] }])).toBe(true);
    expect(view.drawsNothing([{ kind: "progress", text: "Reading", activity: true }])).toBe(true);
    expect(
      view.drawsNothing([
        { kind: "thinking", text: "weighing" },
        { kind: "text", text: "" },
      ]),
    ).toBe(true);
    // Anything with words or a surface of its own stays.
    expect(view.drawsNothing([{ kind: "text", text: "hi" }])).toBe(false);
    expect(view.drawsNothing([{ kind: "progress", text: "Writing", activity: false }])).toBe(false);
    expect(
      view.drawsNothing([
        { kind: "thinking", text: "weighing" },
        { kind: "text", text: "hi" },
      ]),
    ).toBe(false);
    expect(view.drawsNothing([{ kind: "text", text: "hi" }, dismissed])).toBe(false);
    // A titled row with no words yet (a subagent that has not reported) still shows its name.
    expect(view.drawsNothing([{ kind: "subagent", name: "Researcher" }])).toBe(false);
    expect(view.drawsNothing([{ ...dismissed, answerId: "a" }])).toBe(false);
    expect(view.drawsNothing([{ kind: "ask", text: "", status: "pending" }])).toBe(false);
    expect(view.drawsNothing([{ kind: "image", name: "photo.png" }])).toBe(false);
    // A block this device cannot render still says so.
    expect(view.drawsNothing([{ kind: "hologram_v9" }])).toBe(false);
  });

  it("has catalog copy for the chat words the bubble shows", () => {
    for (const msgid of [
      "Cite",
      "Type your answer",
      "Answered: {answer}",
      "Dismiss",
      "Could not complete action",
      "Please try again.",
      "Done",
    ]) {
      expectTranslated(msgid);
    }
  });
});

describe("harmony choice answers", () => {
  it("sends a tapped option, or the dismissal, to the onboarding RPC", () => {
    expect(choice.choiceRequest("bot-1", "focus-2")).toEqual({
      proc: "onboarding/choose",
      body: { botId: "bot-1", optionId: "focus-2" },
    });
    expect(choice.choiceRequest("bot-1", choice.DISMISSED_CHOICE_ANSWER_ID)).toEqual({
      proc: "onboarding/dismissFocus",
      body: { botId: "bot-1" },
    });
    expect(choice.choiceRequest("", "focus-2")).toBeNull();
    expect(choice.choiceRequest("bot-1", "")).toBeNull();
  });
});
