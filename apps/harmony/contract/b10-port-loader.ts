// Loads the real ArkTS B10 sources as erasable TypeScript for differential tests: the decoders
// and pure rules, with the real ICU-lite formatter behind t() and in-memory stand-ins for the
// device kits and the signed-in session, so the ports are compared with the core, contracts,
// chat-ui and i18n they were ported from.
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { afterAll } from "vitest";
import type * as decodePort from "../entry/src/main/ets/contract/decode.ets";
import type * as decodeModelsPort from "../entry/src/main/ets/contract/decode-models.ets";
import type * as decodeSettingsPort from "../entry/src/main/ets/contract/decode-settings.ets";
import type * as markdownRunsPort from "../entry/src/main/ets/features/chat/markdown-runs.ets";
import type * as devicePreferencesPort from "../entry/src/main/ets/features/settings/device/device-preferences.ets";
import type * as labsPort from "../entry/src/main/ets/features/settings/labs-rules.ets";
import type * as adminCopyPort from "../entry/src/main/ets/features/settings/server-admin-copy.ets";
import type * as supportLinksPort from "../entry/src/main/ets/features/settings/support/support-links.ets";
import type * as usageLabelsPort from "../entry/src/main/ets/features/settings/usage/usage-model-labels.ets";
import type * as usageRulesPort from "../entry/src/main/ets/features/settings/usage/usage-rules.ets";
import type * as uiLocalePort from "../entry/src/main/ets/i18n/ui-locale.ets";
import type * as linkSitesPort from "../entry/src/main/ets/net/link-sites.ets";
import type * as linkTrustPort from "../entry/src/main/ets/net/link-trust.ets";
import type * as highlightPort from "../entry/src/main/ets/thread/markdown-code-highlight.ets";
import type * as markdownImagesPort from "../entry/src/main/ets/thread/markdown-images.ets";
import type * as markdownTypesPort from "../entry/src/main/ets/thread/markdown-types.ets";
import type * as textDirectionPort from "../entry/src/main/ets/thread/text-direction.ets";
import { settingsDefaults } from "../scripts/settings/fixture.mjs";

const appRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const sourceRoot = path.join(appRoot, "entry/src/main/ets");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-b10-port-"));
afterAll(() => rmSync(outDir, { recursive: true, force: true }));

/** What the device gives these modules; a test has no kits, no server and one signed-in session. */
const STAND_INS: Record<string, string> = {
  "net/rpc": "export const rpc = async (): Promise<Object> => { throw new Error('offline'); };",
  "net/server-store": "export const currentApiBase = (): string => 'https://app.example.com';",
  "net/endpoint": "export const defaultApiBase = (): string => 'http://127.0.0.1:3100';",
  "net/session": [
    "export const currentSessionGeneration = (): number => 0;",
    "export const selectedSpaceId = (): string => '';",
  ].join("\n"),
  "kits/ark-ts": [
    "export const url = {",
    "  URL: { parseURL: (value: string, base?: string): URL => new URL(value, base) },",
    "};",
    "export const util = {};",
  ].join("\n"),
  "kits/ark-data": "export const preferences = {};\n",
  "kits/ability-kit": "export const bundleManager = {};\n",
};

/** Every relative module one source imports at runtime, so the copied tree stays self-contained. */
function runtimeImports(source: string): string[] {
  const specifiers: string[] = [];
  for (const statement of source.matchAll(/^import\s+(type\s+)?[^;]*?from\s+'([^']+)';/gm)) {
    if (statement[1]) continue;
    specifiers.push(statement[2]!);
  }
  return specifiers;
}

const KIT_STAND_IN: Record<string, string> = {
  "@kit.ArkTS": "kits/ark-ts",
  "@kit.ArkData": "kits/ark-data",
  "@kit.AbilityKit": "kits/ability-kit",
};

/** Rewrites one source into the copied tree, following the modules it needs at runtime. */
const seen = new Set<string>();
function copyTree(relative: string): void {
  if (seen.has(relative)) return;
  seen.add(relative);
  const standIn = STAND_INS[relative.replace(/\.ets$/, "")];
  if (standIn !== undefined) {
    writeIfMissing(path.join(outDir, `${relative.replace(/\.ets$/, "")}.ts`), standIn);
    return;
  }
  const target = path.join(outDir, relative.replace(/\.ets$/, ".ts"));
  mkdirSync(path.dirname(target), { recursive: true });
  let source = readFileSync(path.join(sourceRoot, relative), "utf8");
  // A store's traced fields are plain fields without ArkUI; its class still constructs.
  source = source.replace(/@(ObservedV2|Trace)\s*/g, "");
  // The device runtime's t() is the ICU-lite evaluator over the msgid; English is the msgid itself.
  source = source.replace(
    /import \{([^}]*)\} from '([./]+)i18n\/i18n';/,
    (_match, names: string, up: string) => {
      const provided = names
        .split(",")
        .map((name) => name.trim())
        .filter(Boolean);
      if (provided.some((name) => name !== "t" && name !== "currentLocale")) {
        throw new Error(`No test stand-in for ${provided.join(", ")} from i18n/i18n`);
      }
      return (
        `import { formatIcu } from '${up}i18n/icu';\n` +
        "const t = (msgid: string, values?: Record<string, string | number>): string => " +
        "formatIcu(msgid, values ?? {}, 'en');\n" +
        "const currentLocale = (): string => 'en';"
      );
    },
  );
  for (const [kit, standInPath] of Object.entries(KIT_STAND_IN)) {
    if (!source.includes(`from '${kit}'`)) continue;
    copyTree(`${standInPath}.ets`);
    const from = path.dirname(relative);
    const to = path.posix.relative(from, standInPath);
    source = source.replaceAll(`from '${kit}'`, `from '${to.startsWith(".") ? "" : "./"}${to}.ts'`);
  }
  for (const specifier of runtimeImports(source)) {
    if (specifier.endsWith(".ts")) continue;
    const dependency = path.posix.normalize(
      path.posix.join(path.posix.dirname(relative), specifier),
    );
    copyTree(`${dependency}.ets`);
    source = source.replaceAll(`from '${specifier}'`, `from '${specifier}.ts'`);
  }
  writeFileSync(target, source);
}

function writeIfMissing(target: string, source: string): void {
  if (seen.has(target)) return;
  seen.add(target);
  mkdirSync(path.dirname(target), { recursive: true });
  writeFileSync(target, source);
}

for (const entry of [
  "contract/decode.ets",
  "contract/decode-settings.ets",
  "contract/decode-models.ets",
  "net/link-sites.ets",
  "net/link-trust.ets",
  "i18n/ui-locale.ets",
  "features/settings/usage/usage-rules.ets",
  "features/settings/usage/usage-model-labels.ets",
  "features/settings/labs-rules.ets",
  "features/settings/server-admin-copy.ets",
  "features/settings/support/support-links.ets",
  "features/settings/device/device-preferences.ets",
  "thread/markdown-code-highlight.ets",
  "thread/markdown-types.ets",
  "thread/text-direction.ets",
  "thread/markdown-images.ets",
  "features/chat/markdown-runs.ets",
]) {
  copyTree(entry);
}

async function port<T>(relative: string): Promise<T> {
  return (await import(
    pathToFileURL(path.join(outDir, relative.replace(/\.ets$/, ".ts"))).href
  )) as T;
}

export const decode = await port<typeof decodePort>("contract/decode.ets");
export const decodeSettings = await port<typeof decodeSettingsPort>("contract/decode-settings.ets");
export const decodeModels = await port<typeof decodeModelsPort>("contract/decode-models.ets");
export const linkSites = await port<typeof linkSitesPort>("net/link-sites.ets");
export const linkTrust = await port<typeof linkTrustPort>("net/link-trust.ets");
export const uiLocale = await port<typeof uiLocalePort>("i18n/ui-locale.ets");
export const usageRules = await port<typeof usageRulesPort>(
  "features/settings/usage/usage-rules.ets",
);
export const usageLabels = await port<typeof usageLabelsPort>(
  "features/settings/usage/usage-model-labels.ets",
);
export const labs = await port<typeof labsPort>("features/settings/labs-rules.ets");
export const adminCopy = await port<typeof adminCopyPort>(
  "features/settings/server-admin-copy.ets",
);
export const supportLinks = await port<typeof supportLinksPort>(
  "features/settings/support/support-links.ets",
);
export const devicePreferences = await port<typeof devicePreferencesPort>(
  "features/settings/device/device-preferences.ets",
);
export const highlight = await port<typeof highlightPort>("thread/markdown-code-highlight.ets");
export const textDirection = await port<typeof textDirectionPort>("thread/text-direction.ets");
export const markdownImages = await port<typeof markdownImagesPort>("thread/markdown-images.ets");
export const markdownRuns = await port<typeof markdownRunsPort>("features/chat/markdown-runs.ets");
export const markdownTypes = await port<typeof markdownTypesPort>("thread/markdown-types.ets");

export { settingsDefaults };
