import { writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { build } from "esbuild";
import { tsImport } from "tsx/esm/api";

const here = path.dirname(fileURLToPath(import.meta.url));
const appRoot = path.resolve(here, "../..");
const repoRoot = path.resolve(appRoot, "../..");
const outJs = path.join(appRoot, "entry/src/main/ets/features/bots/import/grok-core.generated.js");

const contracts = await tsImport("@rakazo/contracts", import.meta.url);
const { AGENT_IMPORT_NOT_FOUND } = await tsImport("@rakazo/core", import.meta.url);
const constants = [
  "GROK_BOT_EXPORT_PATH",
  "BOT_INSTRUCTIONS_MAX_LENGTH",
  "AGENT_IMPORT_MAX_FILE_LENGTH",
  "AGENT_IMPORT_MAX_PATH_LENGTH",
  "AGENT_IMPORT_MAX_TOTAL_LENGTH",
  "AGENT_IMPORT_MAX_WORKSPACE_FILE_BYTES",
  "AGENT_IMPORT_MAX_WORKSPACE_FILES",
  "BOT_DESCRIPTION_MAX_LENGTH",
  "BOT_NAME_MAX_LENGTH",
  "GROUP_NAME_MAX_LENGTH",
  "THREAD_MESSAGE_TEXT_MAX_LENGTH",
  "GROK_BOT_EXPORT_MAX_LENGTH",
  "AGENT_IMPORT_MAX_BATCH",
  "GROUP_MEMBER_MAX",
  "GROUP_MEMBER_MIN",
];

// Bundle the same offline parser, credential guards, selection and group resolver as Expo.
// No WebView, script injection, or account/session APIs are needed to read an export.
const entry = `
  export {parseGrokBotBundle, grokBotExportJson, mergeGrokGroups, GROK_BOT_REPLY_MAX_LENGTH} from "./grok-bot";
  export const AGENT_IMPORT_NOT_FOUND = ${JSON.stringify(AGENT_IMPORT_NOT_FOUND)};
  export {readGrokBotArchive, resolveGrokBotGroups, importBotBatch} from "./grok-bot-archive";
  export {GROK_BOT_EXPORT_PROMPT} from "./grok-bot.prompt";
  export {AGENT_IMPORT_ARCHIVE_LIMITS} from "./archive";
  export {agentImportUncheckedByDefault, agentImportSelection} from "./selection";
  export {GROUP_MEMBER_MIN, GROUP_MEMBER_MAX, AGENT_IMPORT_MAX_TOTAL_LENGTH, AGENT_IMPORT_MAX_BATCH,
    GROK_BOT_EXPORT_PATH, GROK_BOT_EXPORT_MAX_LENGTH, BOT_INSTRUCTIONS_MAX_LENGTH,
    BOT_NAME_MAX_LENGTH, BOT_DESCRIPTION_MAX_LENGTH} from "@rakazo/contracts";
`;

// Ark's codecs use encodeInto and decodeToString; the shared parser uses the Web API names.
const nativeCodecs = `import util from '@ohos.util';
class TextEncoder {
  encode(text) { return util.TextEncoder.create().encodeInto(text); }
}
class TextDecoder {
  constructor(encoding = 'utf-8', options = {}) { this.decoder = util.TextDecoder.create(encoding, options); }
  decode(bytes) { return this.decoder.decodeToString(bytes); }
}`;

const contractSource = `${constants.map((key) => `export const ${key}=${JSON.stringify(contracts[key])};`).join("")}export { trimEndChars } from "./packages/contracts/src/text/trim-chars.ts";export { containsMeetingTranscript } from "./packages/contracts/src/meetings/meeting-transcript.prompt.ts";`;

export async function buildGrokImportParser() {
  const result = await build({
    stdin: { contents: entry, resolveDir: path.join(repoRoot, "packages/core/src/agent-import") },
    bundle: true,
    format: "iife",
    globalName: "grokImport",
    platform: "browser",
    target: "es2021",
    minify: true,
    write: false,
    logLevel: "silent",
    mainFields: ["main", "module"],
    plugins: [
      {
        name: "contracts-shim",
        setup(plugin) {
          plugin.onResolve({ filter: /^@rakazo\/contracts$/ }, () => ({
            path: "contracts",
            namespace: "contracts",
          }));
          plugin.onLoad({ filter: /.*/, namespace: "contracts" }, () => ({
            contents: contractSource,
            loader: "ts",
            resolveDir: repoRoot,
          }));
        },
      },
    ],
  });
  if (result.errors.length > 0) {
    throw new Error(`grok parser build failed: ${JSON.stringify(result.errors)}`);
  }
  const js = result.outputFiles?.[0]?.text ?? "";
  return { js };
}

if (import.meta.main) {
  const { js } = await buildGrokImportParser();
  writeFileSync(outJs, `${nativeCodecs}\n${js}\nexport default grokImport;\n`);
  console.log(`build-grok-import-parser: native core module (${js.length} chars)`);
}
