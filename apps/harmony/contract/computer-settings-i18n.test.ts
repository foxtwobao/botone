// B08b copy is discovered from real t() call sites, then checked against PO + embedded rawfiles.
import { readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import { readCatalog } from "../scripts/po.ts";

const appRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const sources = [
  "features/computers/ComputerUpdateProgress.ets",
  "features/computers/ExecutionSettings.ets",
  "features/computers/BotAdvancedSettings.ets",
  "features/computers/BotComputerSettings.ets",
  "features/computers/ComputerSizeRow.ets",
  "features/computers/ComputersPage.ets",
  "features/computers/computer-copy.ets",
  "features/computers/user-devices.ets",
].map((name) => readFileSync(path.join(appRoot, "entry/src/main/ets", name), "utf8"));
const msgids = new Set<string>();
for (const source of sources) {
  for (const match of source.matchAll(/\bt\(\s*'((?:\\.|[^'\\])*)'/g)) msgids.add(match[1]!);
}

describe("Harmony B08b runtime translations", () => {
  it("ships every call-site msgid in all three catalogs without Chinese English fallback", () => {
    expect(msgids.size).toBeGreaterThan(30);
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
        const translated = catalog[msgid];
        if (typeof translated !== "string" || translated.trim().length === 0)
          missing.push(`${locale}: ${msgid}`);
        if (embedded[msgid] !== translated) missing.push(`${locale} rawfile: ${msgid}`);
        if (locale !== "en" && translated === msgid) missing.push(`${locale} fallback: ${msgid}`);
      }
    }
    expect(missing).toEqual([]);
  });
});
