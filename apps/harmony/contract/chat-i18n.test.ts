// Every literal t('…') on the chat pages is a msgid the shipped catalogs translate. A missing key
// is not an error at runtime: t() falls back to the English source string, so a word quietly
// stays English for everyone reading Chinese, and nothing else would notice.
import { readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import { readCatalog } from "../scripts/po.ts";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const chatDir = path.join(appRoot, "entry/src/main/ets/features/chat");
const LOCALES = ["en", "zh-CN", "zh-TW"];

function etsFiles(dir: string): string[] {
  return readdirSync(dir, { withFileTypes: true }).flatMap((entry) =>
    entry.isDirectory()
      ? etsFiles(path.join(dir, entry.name))
      : entry.name.endsWith(".ets")
        ? [path.join(dir, entry.name)]
        : [],
  );
}

const catalogs = Object.fromEntries(
  LOCALES.map((locale) => [
    locale,
    readCatalog(path.join(appRoot, "../../packages/i18n/locales"), locale),
  ]),
) as Record<string, Record<string, string>>;

/** The copy harmony-strings.ets declares itself: no catalog entry, rendered in English. */
const harmonyOnly = new Set(
  [
    ...readFileSync(
      path.join(appRoot, "entry/src/main/ets/i18n/harmony-strings.ets"),
      "utf8",
    ).matchAll(/^export const \w+ = '([^']+)';$/gm),
  ].map((match) => match[1]!),
);

/** The msgid of each t('literal') / t("literal") call; t(variable) names no msgid here. */
function literalMsgids(source: string): string[] {
  return [...source.matchAll(/\bt\(\s*(['"])((?:\\.|(?!\1)[^\\\n])*)\1/g)].map(
    (match) => match[2]!,
  );
}

describe("harmony chat copy", () => {
  it("translates every literal msgid the chat pages ask for", () => {
    const missing: string[] = [];
    const msgids = new Set<string>();
    for (const file of etsFiles(chatDir)) {
      for (const msgid of literalMsgids(readFileSync(file, "utf8"))) {
        msgids.add(msgid);
        if (harmonyOnly.has(msgid)) continue;
        for (const locale of LOCALES) {
          if (catalogs[locale]![msgid] === undefined) {
            missing.push(
              `${path.relative(appRoot, file)}: ${locale} has no translation for ${JSON.stringify(msgid)}`,
            );
          }
        }
      }
    }
    expect(missing).toEqual([]);
    // A scan that stopped matching would otherwise pass with nothing.
    expect(msgids.size).toBeGreaterThan(50);
  });
});
