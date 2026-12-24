// The thread page's two layout rules as pure functions: when the transcript's tail shows the
// typing indicator, and when the transcript counts as at its end. The port is the .ets source
// loaded as erasable TS, the same trick the other harmony port tests use.
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { afterAll, describe, expect, it } from "vitest";
import type * as threadWindowPort from "../entry/src/main/ets/thread/thread-window.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
// A directory of this run's own: two runs (another worktree, another worker) must not read each
// other's copy of the port.
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-window-port-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));

writeFileSync(
  path.join(outDir, "thread-window.ts"),
  readFileSync(path.join(appRoot, "entry/src/main/ets/thread/thread-window.ets"), "utf8"),
);
const port = (await import(
  pathToFileURL(path.join(outDir, "thread-window.ts")).href
)) as typeof threadWindowPort;

describe("harmony thread window", () => {
  it("counts the transcript at its end by where the last row ends", () => {
    // The last row is taller than the viewport and the first row is on screen: its bottom edge
    // is below the viewport, so the end is out of sight.
    expect(port.isAtBottom(1400, 551, 56, true)).toBe(false);
    expect(port.isAtBottom(551, 551, 56, false)).toBe(true);
    expect(port.isAtBottom(500, 551, 56, false)).toBe(true);
    expect(port.isAtBottom(494, 551, 56, false)).toBe(false);
    // A transcript shorter than the viewport: the end is in sight above the band.
    expect(port.isAtBottom(300, 551, 56, true)).toBe(true);
    // The same edge, with the residue of computing it from pixels.
    expect(port.isAtBottom(265.00000000000006, 265, 56, false)).toBe(true);
    expect(port.isAtBottom(266, 265, 56, false)).toBe(false);
  });
});
