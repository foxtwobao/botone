// Loads the real ArkTS page sources as erasable TypeScript for differential tests.
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { afterAll } from "vitest";
import type * as rowsPort from "../entry/src/main/ets/contract/decode.ets";
import type * as decoderPort from "../entry/src/main/ets/contract/decode-pages.ets";
import type * as bridgePort from "../entry/src/main/ets/features/pages/page-bridge-rules.ets";
import type * as documentPort from "../entry/src/main/ets/features/pages/page-document.ets";
import type * as listsPort from "../entry/src/main/ets/features/pages/page-lists.ets";
import type * as reviewPort from "../entry/src/main/ets/features/pages/page-review-rules.ets";
import type * as rulesPort from "../entry/src/main/ets/features/pages/page-rules.ets";
import type * as sourcePort from "../entry/src/main/ets/features/pages/page-source-feed.ets";

const appRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const sourceRoot = path.join(appRoot, "entry/src/main/ets");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-pages-port-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));

/** The page rules' only platform edge: copy stays the msgid, as the computer port loader does. */
const i18nShim = `const t = (msgid: string, values: Record<string, string | number> = {}): string =>
  msgid.replace(/\\{([A-Za-z_]+)\\}/g, (match, key: string) => String(values[key] ?? match));`;
/** The runtime fetch never runs offline; the document builder is what the tests diff. */
const httpShim = `const getJson = async (): Promise<never> => { throw new Error('not offline'); };
type HttpResponseView = { status: number; headers: Record<string, string>; body: string };
const RPC_TIMEOUT_MS = 0;`;
const serverShim = `const currentApiBase = (): string => 'https://example.invalid';`;

function copySource(relative: string): string {
  const target = path.join(outDir, relative.replace(/\.ets$/, ".ts"));
  mkdirSync(path.dirname(target), { recursive: true });
  const source = readFileSync(path.join(sourceRoot, relative), "utf8")
    .replace("import { t } from '../../i18n/i18n';", i18nShim)
    .replace(
      "import { getJson, type HttpResponseView, RPC_TIMEOUT_MS } from '../../net/http';",
      httpShim,
    )
    .replace("import { currentApiBase } from '../../net/server-store';", serverShim)
    .replace(
      "import { serverHeaders } from '../../net/server-headers';",
      "const serverHeaders = () => ({});",
    )
    .replace(/from '(\.[^']*?)'/g, "from '$1.ts'");
  writeFileSync(target, source);
  return target;
}

async function load<T>(relative: string, ...imports: string[]): Promise<T> {
  const target = copySource(relative);
  for (const each of imports) copySource(each);
  return (await import(pathToFileURL(target).href)) as T;
}

export const source = await load<typeof sourcePort>("features/pages/page-source-feed.ets");
export const bridge = await load<typeof bridgePort>(
  "features/pages/page-bridge-rules.ets",
  "features/pages/page-lists.ets",
  "features/pages/page-review-rules.ets",
);
export const review = await load<typeof reviewPort>("features/pages/page-review-rules.ets");
export const lists = await load<typeof listsPort>("features/pages/page-lists.ets");
export const rules = await load<typeof rulesPort>("features/pages/page-rules.ets");
export const rows = await load<typeof rowsPort>("contract/decode.ets");
export const decoder = await load<typeof decoderPort>(
  "contract/decode-pages.ets",
  "contract/decode.ets",
);
export const document = await load<typeof documentPort>(
  "features/pages/page-document.ets",
  "features/web/sandboxed-html/sandbox.ets",
);

// pages.ts imports the Expo session at module load. Run its pure exports verbatim in Node.
const mobile = readFileSync(path.join(appRoot, "../mobile/lib/pages/pages.ts"), "utf8");
const start = mobile.indexOf("const PAGE_ACTION_WINDOW_MS");
const end = mobile.indexOf("type PageReply =", start);
if (start < 0 || end < 0) throw new Error("The mobile page helpers moved");
const target = path.join(outDir, "mobile-pages.ts");
writeFileSync(target, mobile.slice(start, end));
export const mobilePages = (await import(pathToFileURL(target).href)) as Pick<
  typeof import("@rakazo/mobile/lib/pages/pages.js"),
  "pageChat" | "pageTapStart" | "pageActionAllowed"
>;
