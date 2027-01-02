// Load the real B09a ArkTS sources as erasable TS, adapting native APIs to the test runtime.
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { afterAll } from "vitest";
import type * as contract from "../entry/src/main/ets/contract/decode.ets";
import type * as navigation from "../entry/src/main/ets/features/chat/thread-navigation.ets";
import type * as activity from "../entry/src/main/ets/features/inbox/inbox-activity.ets";
import type * as decoders from "../entry/src/main/ets/features/inbox/inbox-decode.ets";
import type * as organization from "../entry/src/main/ets/features/inbox/inbox-organization.ets";
import type * as reorder from "../entry/src/main/ets/features/inbox/inbox-reorder.ets";
import type * as saved from "../entry/src/main/ets/features/inbox/saved-chats-rules.ets";
import type * as sha from "../entry/src/main/ets/features/inbox/sha256.ets";
import type * as search from "../entry/src/main/ets/features/search/search-rules.ets";
import type * as paging from "../entry/src/main/ets/thread/thread-paging.ets";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const out = mkdtempSync(path.join(tmpdir(), "harmony-b09a-"));
afterAll(() => rmSync(out, { recursive: true, force: true }));

const i18n = `export const t = (value: string): string => value;`;
function copy(relative: string): string {
  const target = path.join(out, relative.replace(/\.ets$/, ".ts"));
  mkdirSync(path.dirname(target), { recursive: true });
  let source = readFileSync(path.join(root, "entry/src/main/ets", relative), "utf8")
    .replace("import { t } from '../../i18n/i18n';", "")
    .replace(/^import type \{ ThreadRoute \}[^\n]*$/gm, "")
    .replace("from '../chat/thread-route'", "");
  if (
    ["features/inbox/inbox-organization.ets", "features/search/search-rules.ets"].includes(relative)
  ) {
    source = `${i18n}\n${source}`;
  }
  if (relative === "features/inbox/saved-chats-rules.ets") {
    source = source
      .replace("import { util } from '@kit.ArkTS';", "")
      .replace("new util.TextEncoder().encodeInto(text)", "new TextEncoder().encode(text)");
  }
  if (relative === "features/chat/thread-navigation.ets") {
    source = source.replace(/^import type[^\n]*$/gm, "");
    source = `type ThreadStore = { newerCursor: number | null; awayFromLatest: boolean; jumpToLatest(): void };\nclass Scroller { scrollEdge(_edge: number, _options?: object): void {} }\nconst Edge = { Bottom: 1 };\n${source}`;
  }
  if (relative === "contract/decode.ets") {
    source = source.replace(
      "import type { UploadLimits } from '../thread/attachments';",
      "interface UploadLimits { maxUploadSizeBytes?: number; maxAttachmentsPerMessage?: number }",
    );
  } else if (relative === "features/inbox/inbox-decode.ets") {
    source = source.replace(
      "from '../../contract/decode'",
      `from '${pathToFileURL(path.join(out, "contract/decode.ts")).href}'`,
    );
  }
  writeFileSync(target, source);
  return pathToFileURL(target).href;
}

for (const relative of [
  "contract/decode.ets",
  "contract/decode-groups.ets",
  "features/inbox/inbox-decode.ets",
  "features/inbox/inbox-organization.ets",
  "features/inbox/inbox-reorder.ets",
  "features/inbox/inbox-activity.ets",
  "features/search/search-rules.ets",
  "thread/markdown-plain.ets",
  "features/inbox/saved-chats-rules.ets",
  "features/inbox/sha256.ets",
  "thread/thread-window.ets",
  "thread/thread-paging.ets",
  "features/chat/thread-navigation.ets",
]) {
  copy(relative);
}

export const contractPort = (await import(
  pathToFileURL(path.join(out, "contract/decode.ts")).href
)) as typeof contract;
export const organizationPort = (await import(
  pathToFileURL(path.join(out, "features/inbox/inbox-organization.ts")).href
)) as typeof organization;
export const reorderPort = (await import(
  pathToFileURL(path.join(out, "features/inbox/inbox-reorder.ts")).href
)) as typeof reorder;
export const searchPort = (await import(
  pathToFileURL(path.join(out, "features/search/search-rules.ts")).href
)) as typeof search;
export const savedPort = (await import(
  pathToFileURL(path.join(out, "features/inbox/saved-chats-rules.ts")).href
)) as typeof saved;
export const shaPort = (await import(
  pathToFileURL(path.join(out, "features/inbox/sha256.ts")).href
)) as typeof sha;
export const pagingPort = (await import(
  pathToFileURL(path.join(out, "thread/thread-paging.ts")).href
)) as typeof paging;
export const navigationPort = (await import(
  pathToFileURL(path.join(out, "features/chat/thread-navigation.ts")).href
)) as typeof navigation;
export const decodePort = (await import(
  pathToFileURL(path.join(out, "features/inbox/inbox-decode.ts")).href
)) as typeof decoders;
export const activityPort = (await import(
  pathToFileURL(path.join(out, "features/inbox/inbox-activity.ts")).href
)) as typeof activity;
