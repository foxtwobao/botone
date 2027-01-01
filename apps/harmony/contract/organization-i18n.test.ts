// B13 copy is discovered from real t() call sites, then checked against PO + embedded rawfiles.
import { readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import { readCatalog } from "../scripts/po.ts";

const appRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const ets = path.join(appRoot, "entry/src/main/ets");
const folder = path.join(ets, "features/organizations");
const sources = [
  ...readdirSync(folder).map((name) => path.join(folder, name)),
  path.join(ets, "stores/organization-store.ets"),
].map((file) => readFileSync(file, "utf8"));
const msgids = new Set<string>();
let callSites = 0;
for (const source of sources) {
  // Every call names its message as a literal right there, so none can escape this list.
  callSites += [...source.matchAll(/\bt\(/g)].length;
  for (const match of source.matchAll(/\bt\(\s*'((?:\\.|[^'\\])*)'/g)) msgids.add(match[1]!);
}

describe("Harmony B13 runtime translations", () => {
  it("names every message as a literal at its call site", () => {
    expect(msgids.size).toBeGreaterThan(60);
    expect([...sources.join("").matchAll(/\bt\(\s*'/g)].length).toBe(callSites);
  });

  it("ships the actual catalog translation of every call site in all three locales", () => {
    const missing: string[] = [];
    for (const locale of ["en", "zh-CN", "zh-TW"]) {
      const catalog = readCatalog(path.join(appRoot, "../../packages/i18n/locales"), locale);
      const embedded = JSON.parse(
        readFileSync(
          path.join(appRoot, `entry/src/main/resources/rawfile/i18n/${locale}.json`),
          "utf8",
        ),
      ) as Record<string, unknown>;
      for (const msgid of msgids) {
        // readCatalog omits empty translations. Some translations (e.g. Base URL) equal the source.
        const translated = catalog[msgid];
        if (typeof translated !== "string" || translated.trim().length === 0)
          missing.push(`${locale}: ${msgid}`);
        if (embedded[msgid] !== translated) missing.push(`${locale} rawfile: ${msgid}`);
      }
    }
    expect(missing).toEqual([]);
  });
});
