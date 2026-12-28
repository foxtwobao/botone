// Derive market msgids from real t('...') call sites so adding a new label at a call site is
// covered automatically, then assert the embedded runtime catalog matches the PO source and
// ships non-English translations instead of falling back to the English msgid.
import { readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import { readCatalog } from "../scripts/po.ts";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const localesDir = path.join(appRoot, "../../packages/i18n/locales");
const rawfileDir = path.join(appRoot, "entry/src/main/resources/rawfile/i18n");

const marketSources = [
  "entry/src/main/ets/features/market/MarketPage.ets",
  "entry/src/main/ets/features/market/MarketBotPage.ets",
].map((name) => readFileSync(path.join(appRoot, name), "utf8"));

const callSiteMsgids = Array.from(
  new Set(
    marketSources.flatMap((source) =>
      Array.from(source.matchAll(/\bt\(\s*'([^'${}]+)'/g), (match) => match[1]),
    ),
  ),
).sort();

describe("Harmony market runtime translations", () => {
  it("resolves literal t() calls at market call sites without fixed English constants", () => {
    expect(callSiteMsgids.length).toBeGreaterThan(0);
    for (const source of marketSources) {
      expect(source).not.toMatch(/\b(?:MARKET_[A-Z_]+|ADD_BOT)\b/);
    }
  });

  it.each(["en", "zh-CN", "zh-TW"])(
    "resolves every call-site msgid in the embedded %s catalog and matches the PO source",
    (locale) => {
      const poCatalog = readCatalog(localesDir, locale) as Record<string, string>;
      const embeddedCatalog = JSON.parse(
        readFileSync(path.join(rawfileDir, `${locale}.json`), "utf8"),
      ) as Record<string, string>;
      const englishCatalog = readCatalog(localesDir, "en") as Record<string, string>;

      for (const msgid of callSiteMsgids) {
        const english = poCatalog[msgid] ?? englishCatalog[msgid] ?? msgid;
        const embedded = embeddedCatalog[msgid];
        expect(typeof embedded === "string" && embedded.trim().length > 0, msgid).toBe(true);
        expect(embedded, msgid).toBe(poCatalog[msgid] ?? english);
        if (locale !== "en") {
          expect(embedded, `${msgid} fell back to English in ${locale}`).not.toBe(msgid);
          expect(embedded, `${msgid} differs from PO in ${locale}`).toBe(poCatalog[msgid]);
        }
      }
    },
  );
});
