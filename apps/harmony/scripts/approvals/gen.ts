// Keep the native rule picker on the shared built-in tool catalog. Only data crosses into ArkTS.
import { writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { BUILTIN_TOOL_NAMES } from "@rakazo/contracts";
import {
  COMMON_SHELL_COMMAND_RULES,
  commandAllowsStandingApproval,
  toolAllowsStandingApproval,
} from "@rakazo/core";

const target = path.resolve(
  path.dirname(fileURLToPath(import.meta.url)),
  "../../entry/src/main/ets/contract/approval-catalog.generated.ets",
);
const disabled = BUILTIN_TOOL_NAMES.filter((name) => !toolAllowsStandingApproval(name));
const standingCommands = COMMON_SHELL_COMMAND_RULES.filter(commandAllowsStandingApproval);
const list = (values: readonly string[]) =>
  `[\n${values.map((value) => `  '${value}',`).join("\n")}\n]`;
writeFileSync(
  target,
  `// Generated from @rakazo/contracts and @rakazo/core. Do not edit.\n` +
    `export const BUILTIN_APPROVAL_TOOLS: string[] = ${list(BUILTIN_TOOL_NAMES)};\n\n` +
    `export const COMMON_APPROVAL_COMMANDS: string[] = ${list(COMMON_SHELL_COMMAND_RULES)};\n\n` +
    `export const STANDING_APPROVAL_COMMANDS: string[] = ${list(standingCommands)};\n\n` +
    `export const STANDING_APPROVAL_DISABLED_TOOLS: string[] = ${list(disabled)};\n`,
);
console.log(`gen-approvals: ${BUILTIN_TOOL_NAMES.length} built-in tools`);
