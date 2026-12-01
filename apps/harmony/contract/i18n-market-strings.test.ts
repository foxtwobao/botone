// The i18n ruling for the market's copy (M14): strings with no shared-catalog msgid live in
// harmony-strings.ets and render verbatim; strings with a msgid stay t() calls in the pages.
// A constant that duplicates a msgid would hide a future catalog translation behind the
// constant, and a constant passed through t() would look translatable when the catalog has no
// entry for it — both drift silently, so this case replays the real catalog (through lingui's
// PO parser) to hold the line. The .ets source loads as erasable TypeScript (the trick the
// other harmony port tests use).
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { afterAll, describe, expect, it } from "vitest";
import { readCatalog } from "../scripts/po.ts";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-i18n-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));

const stringsPath = path.join(outDir, "i18n/harmony-strings.ts");
mkdirSync(path.dirname(stringsPath), { recursive: true });
writeFileSync(
  stringsPath,
  readFileSync(path.join(appRoot, "entry/src/main/ets/i18n/harmony-strings.ets"), "utf8"),
);
const strings = (await import(pathToFileURL(stringsPath).href)) as Record<string, unknown>;

const catalog = readCatalog(path.join(appRoot, "../../packages/i18n/locales"), "zh-CN");

/** Every string constant harmony-strings.ets exports (the const ones; functions excluded). */
const constants = Object.entries(strings).filter(([, value]) => typeof value === "string") as [
  string,
  string,
][];

const MARKET_STRINGS = [
  "MARKET_BOT",
  "ADD_BOT",
  "MARKET_CATEGORY_ENGINEERING",
  "MARKET_CATEGORY_SALES",
  "MARKET_CATEGORY_OPERATIONS",
  "MARKET_EMPTY_CATALOG",
  "MARKET_COULD_NOT_LOAD",
  "MARKET_COULD_NOT_LOAD_BOT",
  "MARKET_COULD_NOT_ADD",
  "MARKET_NEWER_VERSION_NOTICE",
  "MARKET_WHAT_YOU_GET",
  "MARKET_DEMO_DATA_NOTE",
  "MARKET_BOT_UPDATED_NOTICE",
];

describe("harmony market i18n split", () => {
  it("declares every market string without a catalog msgid in harmony-strings.ets", () => {
    for (const name of MARKET_STRINGS) {
      const value = strings[name];
      expect(typeof value, name).toBe("string");
      expect(catalog[value as string], `${name}: ${value as string}`).toBeUndefined();
    }
  });

  it("keeps no harmony-strings constant duplicating a shared-catalog msgid", () => {
    for (const [name, value] of constants) {
      expect(
        catalog[value],
        `${name} duplicates the msgid ${JSON.stringify(value)}`,
      ).toBeUndefined();
    }
  });

  it("renders the market pages' catalog msgids through t(), not constants", () => {
    for (const msgid of ["Personal", "Added", "Open", "Paused", "Add", "Back", "Retry", "Adds"]) {
      expect(catalog[msgid], `the catalog lost ${JSON.stringify(msgid)}`).toBeDefined();
    }
  });
});
