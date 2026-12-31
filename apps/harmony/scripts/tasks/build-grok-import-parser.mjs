import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { build } from "esbuild";
import { tsImport } from "tsx/esm/api";

const here = path.dirname(fileURLToPath(import.meta.url));
const appRoot = path.resolve(here, "../..");
const repoRoot = path.resolve(appRoot, "../..");
const outJs = path.join(appRoot, "entry/src/main/resources/rawfile/grok-import-parser.js");
const outHtml = path.join(appRoot, "entry/src/main/resources/rawfile/grok-import-host.html");

mkdirSync(path.dirname(outJs), { recursive: true });

const contracts = await tsImport("@rakazo/contracts", import.meta.url);
const constants = [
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

const entry = `
import { parseGrokBotBundle, grokBotExportJson, mergeGrokGroups, mergeGrokBots } from "${path.join(repoRoot, "packages/core/src/agent-import/grok-bot.ts")}";
import { readGrokBotArchive, resolveGrokBotGroups } from "${path.join(repoRoot, "packages/core/src/agent-import/grok-bot-archive.ts")}";
export { GROK_BOT_EXPORT_PROMPT } from "${path.join(repoRoot, "packages/core/src/agent-import/grok-bot.prompt.ts")}";
export { looksLikeCredential } from "${path.join(repoRoot, "packages/core/src/agent-import/credentials.ts")}";
export { parseGrokBotBundle, grokBotExportJson, mergeGrokGroups, mergeGrokBots, readGrokBotArchive, resolveGrokBotGroups };
`;

const contractSource = `${constants.map((key) => `export const ${key}=${JSON.stringify(contracts[key])};`).join("")}export { trimEndChars } from "./packages/contracts/src/text/trim-chars.ts";export { containsMeetingTranscript } from "./packages/contracts/src/meetings/meeting-transcript.prompt.ts";`;

export async function buildGrokImportParser() {
  const result = await build({
    stdin: { contents: entry, resolveDir: repoRoot },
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
  const html = `<!DOCTYPE html><html><head><meta charset="utf-8"/><script>${js}</script><script>window.__grokReady=true;</script></head><body></body></html>`;
  return { js, html };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const { js, html } = await buildGrokImportParser();
  writeFileSync(outJs, js);
  writeFileSync(outHtml, html);
  console.log(`build-grok-import-parser: ${outJs} (${js.length} bytes), host html`);
}
