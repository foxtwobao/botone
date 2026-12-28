// Model-account copy is checked from real render/store call sites, never from a copied phrase table.
import { readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import { readCatalog } from "../scripts/po.ts";
import { rules } from "./model-account-port-loader";

const appRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const accountDir = path.join(appRoot, "entry/src/main/ets/features/models/account");
const locales = ["en", "zh-CN", "zh-TW"] as const;
const catalogs = Object.fromEntries(
  locales.map((locale) => [
    locale,
    readCatalog(path.join(appRoot, "../../packages/i18n/locales"), locale),
  ]),
) as Record<string, Record<string, string>>;

function files(dir: string): string[] {
  return readdirSync(dir, { withFileTypes: true }).flatMap((entry) =>
    entry.isDirectory()
      ? files(path.join(dir, entry.name))
      : entry.name.endsWith(".ets")
        ? [path.join(dir, entry.name)]
        : [],
  );
}

const sources = [
  ...files(accountDir),
  path.join(appRoot, "entry/src/main/ets/stores/model-account-store.ets"),
];
const msgids = new Set<string>();
for (const file of sources) {
  const source = readFileSync(file, "utf8");
  for (const match of source.matchAll(/\bt\(\s*(['"])((?:\\.|(?!\1)[^\\\n])*)\1/g)) {
    msgids.add(match[2]!);
  }
}
// Dynamic footer msgids come from these real state transitions, not a duplicated translation list.
const status = { enabled: true, connected: true, linked: true };
for (const [value, error] of [
  [{ ...status, connected: false, recovery: "authorization_pending" }, ""],
  [{ ...status, recovery: "authorization_unknown" }, ""],
  [{ ...status, recovery: "revocation_unknown" }, ""],
  [{ ...status, linked: false }, ""],
  [status, "result_unknown"],
  [{ ...status, connected: false }, "authorization_required"],
  [status, "forbidden"],
] as const) {
  msgids.add(rules.modelAccountMessage(value, error, ""));
}

describe("model-account i18n", () => {
  it("resolves every real call-site msgid and does not fall back to English in Chinese", () => {
    expect(msgids.size).toBeGreaterThan(20);
    const missing: string[] = [];
    for (const msgid of msgids) {
      for (const locale of locales) {
        const translated = catalogs[locale]![msgid];
        if (!translated) missing.push(`${locale}: ${msgid}`);
        if (locale !== "en" && translated === msgid) missing.push(`${locale} fallback: ${msgid}`);
      }
    }
    expect(missing).toEqual([]);
  });

  it("ships the same messages in the embedded rawfiles that the catalog reader returns", () => {
    for (const locale of locales) {
      const embedded = JSON.parse(
        readFileSync(
          path.join(appRoot, `entry/src/main/resources/rawfile/i18n/${locale}.json`),
          "utf8",
        ),
      ) as Record<string, unknown>;
      for (const msgid of msgids)
        expect(embedded[msgid], `${locale}: ${msgid}`).toBe(catalogs[locale]![msgid]);
    }
  });
});
