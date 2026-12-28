import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { afterAll, describe, expect, it } from "vitest";
import type * as gatePort from "../entry/src/main/ets/features/chat/thread-write-gate.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-thread-write-gate-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));
writeFileSync(
  path.join(outDir, "thread-write-gate.ts"),
  readFileSync(
    path.join(appRoot, "entry/src/main/ets/features/chat/thread-write-gate.ets"),
    "utf8",
  ),
);
const gate = (await import(
  pathToFileURL(path.join(outDir, "thread-write-gate.ts")).href
)) as typeof gatePort;

describe("Harmony read-only thread write gate", () => {
  it("closes answer, reply and retry controls only for a read-only route", () => {
    expect(gate.threadInteractions(true, false)).toEqual({
      canReply: false,
      canAnswer: false,
      canRetry: false,
    });
    expect(gate.threadInteractions(false, false)).toEqual({
      canReply: true,
      canAnswer: true,
      canRetry: true,
    });
    expect(gate.threadInteractions(false, true).canReply).toBe(false);
    expect(gate.threadInteractions(false, true).canAnswer).toBe(true);
  });

  it("does not invoke write callbacks for a read-only route and restores them for a normal chat", async () => {
    let calls = 0;
    gate.runThreadWrite(true, () => {
      calls += 1;
    });
    await expect(
      gate.answerThreadWrite(true, async () => {
        calls += 1;
        return true;
      }),
    ).resolves.toBe(false);
    expect(calls).toBe(0);

    gate.runThreadWrite(false, () => {
      calls += 1;
    });
    await expect(
      gate.answerThreadWrite(false, async () => {
        calls += 1;
        return true;
      }),
    ).resolves.toBe(true);
    expect(calls).toBe(2);
  });
});
