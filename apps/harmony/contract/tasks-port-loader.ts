// Loads the real ArkTS task/list/import rule sources as erasable TypeScript for differential tests.
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { afterAll } from "vitest";
import type * as selectionPort from "../entry/src/main/ets/features/bots/import/agent-import-selection.ets";
import type grok from "../entry/src/main/ets/features/bots/import/grok-core.generated";
import type * as enginePort from "../entry/src/main/ets/features/bots/import/grok-import-engine.ets";
import type * as boardPort from "../entry/src/main/ets/features/tasks/board-rules.ets";
import type * as recordDraftPort from "../entry/src/main/ets/features/tasks/record-draft-rules.ets";
import type * as recordFormatPort from "../entry/src/main/ets/features/tasks/record-format-rules.ets";
import type * as workspacePort from "../entry/src/main/ets/features/tasks/workspace-rules.ets";
import { buildGrokImportParser } from "../scripts/tasks/build-grok-import-parser.mjs";

const appRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const sourceRoot = path.join(appRoot, "entry/src/main/ets");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-tasks-port-"));
afterAll(() => rmSync(outDir, { recursive: true, force: true }));

function copySource(relative: string): void {
  const target = path.join(outDir, relative.replace(/\.ets$/, ".ts"));
  mkdirSync(path.dirname(target), { recursive: true });
  const source = readFileSync(path.join(sourceRoot, relative), "utf8")
    .replaceAll("'./grok-core.generated'", "'./grok-core.generated.mjs'")
    .replace(/from '\.\/([a-z-]+)'/g, "from './$1.ts'");
  writeFileSync(target, source);
}

for (const relative of [
  "features/tasks/board-rules.ets",
  "features/tasks/workspace-rules.ets",
  "features/tasks/record-format-rules.ets",
  "features/tasks/record-draft-rules.ets",
  "features/bots/import/agent-import-selection.ets",
  "features/bots/import/grok-import-engine.ets",
]) {
  copySource(relative);
}

const bundle = path.join(outDir, "features/bots/import/grok-core.generated.mjs");
const { js } = await buildGrokImportParser();
writeFileSync(bundle, `${js}\nexport default grokImport;\n`);
export const parser = (await import(pathToFileURL(bundle).href)).default as typeof grok;
export const engine = (await import(
  pathToFileURL(path.join(outDir, "features/bots/import/grok-import-engine.ts")).href
)) as typeof enginePort;
export const workspace = (await import(
  pathToFileURL(path.join(outDir, "features/tasks/workspace-rules.ts")).href
)) as typeof workspacePort;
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
