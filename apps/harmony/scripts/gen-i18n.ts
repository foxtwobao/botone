// Codegen (design §6.6, C-1): compile the real lingui catalogs to the msgid → msgstr JSON the
// device loads from rawfile, for every language the shared catalogs ship (B10: all 21 app
// locales). A device language without a catalog still reads English (i18n/ui-locale).
// Reads through lingui's own PO parser (scripts/po.ts) — no hand-rolled PO subset.
import { mkdirSync, readdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { readCatalog } from "./po.ts";

const here = path.dirname(fileURLToPath(import.meta.url));
const localesDir = path.resolve(here, "../../../packages/i18n/locales");
const outDir = path.resolve(here, "../entry/src/main/resources/rawfile/i18n");

mkdirSync(outDir, { recursive: true });
const locales = readdirSync(localesDir, { withFileTypes: true })
  .filter((entry) => entry.isDirectory())
  .map((entry) => entry.name);
for (const locale of locales.sort()) {
  const messages = readCatalog(localesDir, locale);
  writeFileSync(path.join(outDir, `${locale}.json`), `${JSON.stringify(messages, null, 0)}\n`);
  console.log(`gen-i18n: ${locale} (${Object.keys(messages).length} messages)`);
}
