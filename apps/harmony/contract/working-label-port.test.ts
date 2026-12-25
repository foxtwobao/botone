// Differential check for the working row's words. working-label.ets says what a bot at work is
// doing exactly as core's live-activity.ts and i18n's working-label.ts / run-error.ts do: the
// newest status line while one shows, else a retry any live row announces, else the last tool
// step, else that it is thinking. The port returns the catalog msgid and its values, so the check
// also pins that every msgid it can return is translated in the three shipped catalogs.
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { i18n } from "@lingui/core";
import * as core from "@rakazo/core";
import { modelRetryLabel } from "@rakazo/i18n/run-error";
import { workingFallback } from "@rakazo/i18n/working-label";
import { afterAll, describe, expect, it, vi } from "vitest";
import type * as workingLabelPort from "../entry/src/main/ets/thread/working-label.ets";
import { readCatalog } from "../scripts/po.ts";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-working-label-port-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));

// The upstream words come from lingui's macro; English source strings are what it falls back to.
i18n.load("en", {});
i18n.activate("en");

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

const port = await loadPort<typeof workingLabelPort>("working-label", "live-blocks");

type Live = Parameters<typeof core.liveActivityLine>[0][number];
type Blocks = Record<string, object>[];
type Label = { msgid: string; text: string; values: Record<string, string | number> };

const NOW = Date.UTC(2026, 0, 15, 12, 0, 0);
const NO_LABEL: Label = { msgid: "", text: "", values: {} };

const catalogs = Object.fromEntries(
  ["en", "zh-CN", "zh-TW"].map((locale) => [
    locale,
    readCatalog(path.join(appRoot, "../../packages/i18n/locales"), locale),
  ]),
) as Record<string, Record<string, string>>;

/** Every shipped catalog carries a translation for the msgid. */
function expectTranslated(msgid: string): void {
  for (const [locale, catalog] of Object.entries(catalogs)) {
    expect(
      catalog[msgid],
      `${locale} has no translation for ${JSON.stringify(msgid)}`,
    ).toBeDefined();
  }
}

/** The port's words as the device's t() prints them. */
function render(label: Label): string {
  return label.msgid === ""
    ? label.text
    : label.msgid.replace(/\{(\w+)\}/g, (_match, key: string) => String(label.values[key]));
}

function live(id: string, blocks: Blocks): Live {
  return { id, blocks } as unknown as Live;
}

const STEPS: Record<string, object>[] = [
  { label: "Web Search", count: 1 },
  { label: "web_search", count: 3 },
  { label: " web  fetch ", count: 2 },
  { label: "Web Fetch", count: 1 },
  { label: "browser_navigate", count: 1 },
  { label: "Browser Snapshot", count: 1 },
  { label: "browser_act", count: 5 },
  { label: "Read File", count: 1 },
  { label: "write_file", count: 1 },
  { label: "list_files", count: 1 },
  { label: "shell", count: 1 },
  { label: "user_computer_shell", count: 1 },
  { label: "Send Email", count: 1 },
  { label: "", count: 1 },
];

const TAILS: Blocks = [
  { kind: "thinking", text: "weighing" },
  { kind: "progress", text: "Here is the answer so far." },
  { kind: "progress", text: "Reading: notes.txt", activity: true },
  { kind: "progress", text: "  ", activity: true },
  { kind: "progress", text: "Retrying", activity: true, modelRetry: true },
  { kind: "progress", text: "Waiting", activity: true, quotaRetryAt: NOW + 3_600_000 },
  { kind: "progress", text: "Waiting", activity: true, quotaRetryAt: NOW - 259_200_000 },
  { kind: "progress", text: "Calling", pendingToolNames: ["web_search"] },
  { kind: "progress", text: "", pendingToolNames: [] },
  { kind: "text", text: "Saved words" },
  { kind: "steps", steps: [] },
];

/** Every tail alone, behind reasoning, and behind one and two tool steps. */
function cases(): { name: string; messages: Live[] }[] {
  const sets: Blocks[] = [];
  for (const tail of TAILS) {
    sets.push([tail]);
    sets.push([{ kind: "thinking", text: "weighing" }, tail]);
    for (const step of STEPS) {
      sets.push([{ kind: "thinking", text: "weighing" }, { kind: "steps", steps: [step] }, tail]);
      sets.push([{ kind: "steps", steps: [{ label: "Web Search", count: 1 }, step] }, tail]);
    }
  }
  const cases = [
    { name: "no messages", messages: [] },
    { name: "a saved message", messages: [live("m1", [{ kind: "text", text: "Done" }])] },
    { name: "a subagent row", messages: [live("subagent:1", [{ kind: "subagent", name: "R" }])] },
  ];
  for (const [index, blocks] of sets.entries()) {
    cases.push({ name: `one live row #${index}`, messages: [live("progress:1", blocks)] });
    cases.push({
      name: `two live rows #${index}`,
      messages: [
        live("progress:1", blocks),
        live("progress:2", [TAILS[(index + 3) % TAILS.length]!]),
      ],
    });
    cases.push({
      name: `an older retrying row #${index}`,
      messages: [
        live("progress:1", [
          { kind: "progress", text: "Retrying", activity: true, modelRetry: true },
        ]),
        live("progress:2", blocks),
      ],
    });
  }
  return cases;
}

describe("harmony working label", () => {
  it("says what the bot is doing as the upstream functions do", () => {
    vi.useFakeTimers();
    vi.setSystemTime(NOW);
    try {
      for (const { name, messages } of cases()) {
        const activity = core.liveActivityLine(messages);
        expect(port.liveActivityLine(messages as never), name).toEqual(activity ?? null);
        for (const message of messages) {
          expect(port.isComposingProgress(message as never), name).toBe(
            core.isComposingProgress(message),
          );
          expect(port.liveMessageComposing(message.blocks as never), name).toBe(
            core.liveMessageComposing(message.blocks),
          );
        }
        for (const routine of ["", "Daily digest"]) {
          expect(render(port.workingFallback(messages as never, routine)), name).toBe(
            workingFallback(messages, routine),
          );
          const label = port.workingLabel(messages as never, routine, NOW, "en");
          expect(render(label), name).toBe(
            (modelRetryLabel(activity) ?? activity?.text.trim()) ||
              workingFallback(messages, routine),
          );
          if (label.msgid !== "") expectTranslated(label.msgid);
        }
        const retry = port.modelRetryLabel(
          (activity ?? null) as Record<string, object> | null,
          NOW,
          "en",
        );
        expect(render(retry ?? NO_LABEL), name).toBe(modelRetryLabel(activity) ?? "");
        if (retry !== null) expectTranslated(retry.msgid);
      }
    } finally {
      vi.useRealTimers();
    }
  });
});
