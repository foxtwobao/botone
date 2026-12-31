// Loads the real ArkTS task/list/import rule sources as erasable TypeScript for differential tests.
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { afterAll } from "vitest";
import type * as selectionPort from "../entry/src/main/ets/features/bots/import/agent-import-selection.ets";
import type * as boardPort from "../entry/src/main/ets/features/tasks/board-rules.ets";
import type * as recordDraftPort from "../entry/src/main/ets/features/tasks/record-draft-rules.ets";
import type * as recordFormatPort from "../entry/src/main/ets/features/tasks/record-format-rules.ets";

const appRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const sourceRoot = path.join(appRoot, "entry/src/main/ets");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-tasks-port-"));
afterAll(() => rmSync(outDir, { recursive: true, force: true }));

function copySource(relative: string): void {
  const target = path.join(outDir, relative.replace(/\.ets$/, ".ts"));
  mkdirSync(path.dirname(target), { recursive: true });
  const source = readFileSync(path.join(sourceRoot, relative), "utf8").replace(
    /from '\.\/([a-z-]+)'/g,
    "from './$1.ts'",
  );
  writeFileSync(target, source);
}

for (const relative of [
  "features/tasks/board-rules.ets",
  "features/tasks/record-format-rules.ets",
  "features/tasks/record-draft-rules.ets",
  "features/bots/import/agent-import-selection.ets",
]) {
  copySource(relative);
}

export const board = (await import(
  pathToFileURL(path.join(outDir, "features/tasks/board-rules.ts")).href
)) as typeof boardPort;
export const recordFormat = (await import(
  pathToFileURL(path.join(outDir, "features/tasks/record-format-rules.ts")).href
)) as typeof recordFormatPort;
export const recordDraft = (await import(
  pathToFileURL(path.join(outDir, "features/tasks/record-draft-rules.ts")).href
)) as typeof recordDraftPort;
export const selection = (await import(
  pathToFileURL(path.join(outDir, "features/bots/import/agent-import-selection.ts")).href
)) as typeof selectionPort;
