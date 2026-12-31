// Every literal t('…') the B14 pages ask for is a msgid the shipped catalogs translate (the
// chat copy check covers features/chat; this covers the pages feature and its entry points).
import { readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import { readCatalog } from "../scripts/po.ts";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const LOCALES = ["en", "zh-CN", "zh-TW"];
const etsRoot = path.join(appRoot, "entry/src/main/ets");

function etsFiles(dir: string): string[] {
  return readdirSync(path.join(etsRoot, dir), { withFileTypes: true }).flatMap((entry) =>
    entry.isDirectory()
      ? etsFiles(path.join(dir, entry.name))
      : entry.name.endsWith(".ets")
        ? [path.join(dir, entry.name)]
        : [],
  );
}

const files = [
  ...etsFiles("features/pages"),
  "features/web/sandboxed-html/PageSandboxedHtmlPreview.ets",
];

const catalogs = Object.fromEntries(
  LOCALES.map((locale) => [
    locale,
    readCatalog(path.join(appRoot, "../../packages/i18n/locales"), locale),
  ]),
) as Record<string, Record<string, string>>;

const shipped = Object.fromEntries(
  LOCALES.map((locale) => [
    locale,
    JSON.parse(
      readFileSync(
        path.join(appRoot, `entry/src/main/resources/rawfile/i18n/${locale}.json`),
        "utf8",
      ),
    ),
  ]),
) as Record<string, Record<string, string>>;

/** The msgid of each t('literal') / t("literal") call; t(variable) names no msgid here. */
function literalMsgids(source: string): string[] {
  return [...source.matchAll(/\bt\(\s*(['"])((?:\\.|(?!\1)[^\\\n])*)\1/g)].map(
    (match) => match[2]!,
  );
}

describe("harmony pages copy", () => {
  it("translates every literal msgid the pages ask for", () => {
    const missing: string[] = [];
    const msgids = new Set<string>();
    for (const file of files) {
      for (const msgid of literalMsgids(readFileSync(path.join(etsRoot, file), "utf8"))) {
        msgids.add(msgid);
        for (const locale of LOCALES) {
          const translation = catalogs[locale]![msgid];
          if (!translation || shipped[locale]?.[msgid] !== translation) {
            missing.push(`${file}: ${locale} has no translation for ${JSON.stringify(msgid)}`);
          }
        }
      }
    }
    expect(missing).toEqual([]);
    // A scan that stopped matching would otherwise pass with nothing.
    expect(msgids.size).toBeGreaterThan(60);
  });
});
