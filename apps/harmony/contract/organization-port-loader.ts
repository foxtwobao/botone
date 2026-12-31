// Loads the real ArkTS organization sources as erasable TypeScript for differential tests: the
// pure rules beside the i18n presenters, with the real ICU-lite formatter behind t(), so the
// ports are compared with the core, contracts and i18n they were ported from.
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { afterAll } from "vitest";
import type * as decodePort from "../entry/src/main/ets/contract/decode.ets";
import type * as decodeModelsPort from "../entry/src/main/ets/contract/decode-models.ets";
import type * as decodeOrganizationsPort from "../entry/src/main/ets/contract/decode-organizations.ets";
import type * as modelRulesPort from "../entry/src/main/ets/features/organizations/organization-model-rules.ets";
import type * as presenterPort from "../entry/src/main/ets/features/organizations/organization-presenter.ets";
import type * as rulesPort from "../entry/src/main/ets/features/organizations/organization-rules.ets";

const appRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const sourceRoot = path.join(appRoot, "entry/src/main/ets");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-organization-port-"));
afterAll(() => rmSync(outDir, { recursive: true, force: true }));

/** Every relative module one source imports at runtime, so the copied tree stays self-contained. */
function runtimeImports(source: string): string[] {
  const specifiers: string[] = [];
  for (const statement of source.matchAll(/^import\s+(type\s+)?[^;]*?from\s+'([^']+)';/gm)) {
    if (statement[1] || !statement[2]!.startsWith(".")) continue;
    specifiers.push(statement[2]!);
  }
  return specifiers;
}

/** Rewrites one source into the copied tree, following the modules it needs at runtime. */
const seen = new Set<string>();
function copyTree(relative: string): void {
  if (seen.has(relative)) return;
  seen.add(relative);
  const target = path.join(outDir, relative.replace(/\.ets$/, ".ts"));
  mkdirSync(path.dirname(target), { recursive: true });
  let source = readFileSync(path.join(sourceRoot, relative), "utf8");
  // The device runtime's t() is the ICU-lite evaluator over the msgid; English is the msgid itself.
  source = source.replace(
    /import \{ t \} from '([./]+)i18n\/i18n';/,
    "import { formatIcu } from '$1i18n/icu';\n" +
      "const t = (msgid: string, values?: Record<string, string | number>): string => " +
      "formatIcu(msgid, values ?? {}, 'en');",
  );
  for (const specifier of runtimeImports(source)) {
    const dependency = path.posix.normalize(
      path.posix.join(path.posix.dirname(relative), specifier),
    );
    copyTree(`${dependency}.ets`);
    source = source.replaceAll(`from '${specifier}'`, `from '${specifier}.ts'`);
  }
  writeFileSync(target, source);
}

for (const entry of [
  "contract/decode.ets",
  "contract/decode-models.ets",
  "contract/decode-organizations.ets",
  "features/organizations/organization-rules.ets",
  "features/organizations/organization-model-rules.ets",
  "features/organizations/organization-presenter.ets",
]) {
  copyTree(entry);
}

async function port<T>(relative: string): Promise<T> {
  return (await import(
    pathToFileURL(path.join(outDir, relative.replace(/\.ets$/, ".ts"))).href
  )) as T;
}

export const decode = await port<typeof decodePort>("contract/decode.ets");
export const decodeModels = await port<typeof decodeModelsPort>("contract/decode-models.ets");
export const decodeOrganizations = await port<typeof decodeOrganizationsPort>(
  "contract/decode-organizations.ets",
);
export const rules = await port<typeof rulesPort>("features/organizations/organization-rules.ets");
export const modelRules = await port<typeof modelRulesPort>(
  "features/organizations/organization-model-rules.ets",
);
export const presenter = await port<typeof presenterPort>(
  "features/organizations/organization-presenter.ets",
);
