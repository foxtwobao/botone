// The i18n ruling for the market's copy (M14): strings with no shared-catalog msgid live in
// harmony-strings.ets and render verbatim; strings with a msgid stay t() calls in the pages.
// A constant that duplicates a msgid would hide a future catalog translation behind the
// constant, and a constant passed through t() would look translatable when the catalog has no
// entry for it — both drift silently, so this case replays the real catalog (through lingui's
// PO parser) to hold the line. The .ets source loads as erasable TypeScript (the trick the
// other harmony port tests use).
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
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

  // The split's call-site half: a page that slipped a constant back into t() would still pass
  // the three cases above (they only read the constants and the catalog), so this scans the
  // market pages' source text for `t(<CONSTANT>` combinations. Comments are stripped first so
  // a mentioned constant cannot look like a call.
  it("keeps no market page passing a harmony-strings constant through t()", () => {
    const pagesDir = path.join(appRoot, "entry/src/main/ets/features/market");
    const pagePaths: string[] = [];
    for (const name of readdirSync(pagesDir)) {
      if (name.endsWith(".ets")) {
        pagePaths.push(path.join(pagesDir, name));
      }
    }
    expect(pagePaths.length > 0, "the market pages moved — repoint this scan").toBe(true);
    // Near-approximation: `//` and `/* */` are removed while string literals are kept, so a
    // `//` inside a string literal ends the rest of that line's scan (a false negative, never a
    // false positive). Upgrading to a real tokenizer only pays off if a page ever quotes `//`.
    const stripComments = (source: string): string =>
      source.replace(/\/\*[\s\S]*?\*\//g, " ").replace(/\/\/[^\n]*/g, "");
    // Self-check on the stripper and the call pattern, so the scan's two failure directions are
    // both guarded: a comment must not look like a call, and a spaced call must still be caught.
    const callOf = (constantName: string): RegExp =>
      new RegExp(`\\bt\\s*\\(\\s*${constantName}\\b`);
    expect(stripComments("t('x') // t(MARKET_BOT)\n/* t(MARKET_BOT) */ t('y')")).not.toMatch(
      callOf("MARKET_BOT"),
    );
    expect("return t (MARKET_BOT);").toMatch(callOf("MARKET_BOT"));
    for (const constantName of MARKET_STRINGS) {
      for (const pagePath of pagePaths) {
        const source = stripComments(readFileSync(pagePath, "utf8"));
        expect(
          callOf(constantName).test(source),
          `${path.relative(appRoot, pagePath)} passes ${constantName} through t()`,
        ).toBe(false);
      }
    }
  });
});
