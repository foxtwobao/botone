// Loads the real ArkTS model-account sources as erasable TypeScript for differential tests.
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { afterAll } from "vitest";
import type * as runErrorPort from "../entry/src/main/ets/features/chat/run-error-classify.ets";
import type * as recoveryPort from "../entry/src/main/ets/features/models/account/account-authorization-recovery.ets";
import type * as cachePort from "../entry/src/main/ets/features/models/account/model-account-cache.ets";
import type * as protocolPort from "../entry/src/main/ets/features/models/account/model-account-protocol.ets";
import type * as rulesPort from "../entry/src/main/ets/features/models/account/model-account-rules.ets";
import type * as marksPort from "../entry/src/main/ets/features/models/model-marks.ets";

const appRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const sourceRoot = path.join(appRoot, "entry/src/main/ets");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-model-account-port-"));
afterAll(() => rmSync(outDir, { recursive: true, force: true }));
const urlShim = `const url = { URL: { parseURL: (value: string): URL & { params: URLSearchParams } => {
  const parsed = new URL(value);
  return Object.assign(parsed, { params: parsed.searchParams });
} } };`;

function copy(relative: string): void {
  const target = path.join(outDir, relative.replace(/\.ets$/, ".ts"));
  mkdirSync(path.dirname(target), { recursive: true });
  const source = readFileSync(path.join(sourceRoot, relative), "utf8").replace(
    "import { url } from '@kit.ArkTS';",
    urlShim,
  );
  writeFileSync(target, source);
}

for (const relative of [
  "contract/decode.ets",
  "features/models/model-providers.ets",
  "features/models/settings/model-settings-form.ets",
  "features/models/account/model-account-protocol.ets",
  "features/models/account/model-account-cache.ets",
  "features/chat/run-error-classify.ets",
  "features/models/account/model-account-rules.ets",
  "features/models/account/account-authorization-recovery.ets",
  "features/models/model-marks.ets",
]) {
  copy(relative);
}

const protocol = (await import(
  pathToFileURL(path.join(outDir, "features/models/account/model-account-protocol.ts")).href
)) as typeof protocolPort;
const rules = (await import(
  pathToFileURL(path.join(outDir, "features/models/account/model-account-rules.ts")).href
)) as typeof rulesPort;
const cache = (await import(
  pathToFileURL(path.join(outDir, "features/models/account/model-account-cache.ts")).href
)) as typeof cachePort;
const runError = (await import(
  pathToFileURL(path.join(outDir, "features/chat/run-error-classify.ts")).href
)) as typeof runErrorPort;
const recovery = (await import(
  pathToFileURL(path.join(outDir, "features/models/account/account-authorization-recovery.ts")).href
)) as typeof recoveryPort;
const marks = (await import(
  pathToFileURL(path.join(outDir, "features/models/model-marks.ts")).href
)) as typeof marksPort;

export { cache, marks, protocol, recovery, rules, runError };
