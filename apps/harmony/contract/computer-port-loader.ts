// Loads the real ArkTS computer sources as erasable TypeScript for differential tests.
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { afterAll } from "vitest";
import type * as orientationPort from "../entry/src/main/ets/features/computers/computer-orientation.ets";
import type * as rulesPort from "../entry/src/main/ets/features/computers/computer-rules.ets";
import type * as sessionPort from "../entry/src/main/ets/features/computers/computer-session.ets";

const appRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const sourceRoot = path.join(appRoot, "entry/src/main/ets");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-computer-port-"));
afterAll(() => rmSync(outDir, { recursive: true, force: true }));
const urlShim = `const url = { URL: { parseURL: (value: string): URL & { params: URLSearchParams } => {
  const parsed = new URL(value);
  return Object.assign(parsed, { params: parsed.searchParams });
} } };`;

function copy(relative: string): void {
  const target = path.join(outDir, relative.replace(/\.ets$/, ".ts"));
  mkdirSync(path.dirname(target), { recursive: true });
  const source = readFileSync(path.join(sourceRoot, relative), "utf8")
    .replace("import { url } from '@kit.ArkTS';", urlShim)
    .replace("import { common } from '@kit.AbilityKit';", "")
    .replace(
      "import { window } from '@kit.ArkUI';",
      "const window = { getLastWindow: async () => { throw new Error('not on device'); } };",
    )
    .replace(/@(ObservedV2|Trace)\s*/g, "");
  writeFileSync(target, source);
}

for (const relative of [
  "contract/decode.ets",
  "features/computers/computer-rules.ets",
  "features/computers/computer-session.ets",
  "features/computers/computer-orientation.ets",
]) {
  copy(relative);
}

export const rules = (await import(
  pathToFileURL(path.join(outDir, "features/computers/computer-rules.ts")).href
)) as typeof rulesPort;
export const sessions = (await import(
  pathToFileURL(path.join(outDir, "features/computers/computer-session.ts")).href
)) as typeof sessionPort;
export const orientation = (await import(
  pathToFileURL(path.join(outDir, "features/computers/computer-orientation.ts")).href
)) as typeof orientationPort;
