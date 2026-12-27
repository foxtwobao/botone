import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { afterAll, afterEach, beforeEach, describe, expect, it } from "vitest";
import type * as focusPromptPort from "../entry/src/main/ets/thread/focus-prompt.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-focus-prompt-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));
writeFileSync(
  path.join(outDir, "focus-prompt.ts"),
  readFileSync(path.join(appRoot, "entry/src/main/ets/thread/focus-prompt.ets"), "utf8"),
);
const focus = (await import(
  pathToFileURL(path.join(outDir, "focus-prompt.ts")).href
)) as typeof focusPromptPort;

class FakeTimers {
  readonly delays: number[] = [];
  private next = 0;
  private callbacks = new Map<number, () => void>();
  readonly timers: focusPromptPort.FocusPromptTimers = {
    set: (callback: () => void, delayMs: number): number => {
      const id = ++this.next;
      this.delays.push(delayMs);
      this.callbacks.set(id, callback);
      return id;
    },
    clear: (id: number): void => {
      this.callbacks.delete(id);
    },
  };

  get size(): number {
    return this.callbacks.size;
  }

  fireAll(): void {
    const callbacks = [...this.callbacks.values()];
    this.callbacks.clear();
    for (const callback of callbacks) callback();
  }
}

let fake: FakeTimers;
let sent: { procedure: string; input: unknown }[];
const send: focusPromptPort.FocusPromptSend = async (procedure, input) => {
  sent.push({ procedure, input });
  return {};
};

beforeEach(() => {
  fake = new FakeTimers();
  sent = [];
  focus.setFocusPromptTimers(fake.timers);
});

afterEach(() => {
  focus.setFocusPromptTimers(null);
});

describe("Harmony onboarding focus prompt scheduling", () => {
  it("prompts the first bot immediately without creating a timer", () => {
    focus.allowFocusPrompt("bot-new");
    focus.scheduleFocusPrompt("bot-new", true, send);
    expect(fake.size).toBe(0);
    expect(sent).toEqual([{ procedure: "onboarding/promptFocus", input: { botId: "bot-new" } }]);
  });

  it("delays a later bot and sends once when the injected timer fires", () => {
    focus.allowFocusPrompt("bot-new");
    focus.scheduleFocusPrompt("bot-new", false, send);
    expect(sent).toEqual([]);
    expect(fake.delays).toEqual([focus.FOCUS_PROMPT_DELAY_MS]);
    fake.fireAll();
    expect(sent).toEqual([{ procedure: "onboarding/promptFocus", input: { botId: "bot-new" } }]);
  });

  it("cancels on thread switch or departure and drops a late onboarding start", () => {
    focus.allowFocusPrompt("bot-new");
    focus.scheduleFocusPrompt("bot-new", false, send);
    focus.focusPromptThreadActive("bot-other");
    expect(fake.size).toBe(0);
    fake.fireAll();
    expect(sent).toEqual([]);

    focus.allowFocusPrompt("bot-new");
    focus.cancelFocusPrompt("bot-new");
    focus.scheduleFocusPrompt("bot-new", true, send);
    focus.scheduleFocusPrompt("bot-new", false, send);
    expect(fake.size).toBe(0);
    expect(sent).toEqual([]);
  });
});
