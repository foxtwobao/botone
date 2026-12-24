import { z } from "zod";
import { bridgeDescriptions } from "./bridge.tool-definition.js";
import { permissionProgram } from "./permission-program.js";

export const bridgeInputSchemas = {
  find_tool: z
    .object({
      names: z.array(z.string().min(1).max(128)).max(5).optional(),
      query: z.string().max(200).optional(),
    })
    .strict(),
  use_tool: z
    .object({
      name: z.string().min(1).max(128),
      arguments: z.record(z.string(), z.unknown()),
    })
    .strict(),
  publish_file: z.object({ path: z.string().min(1).max(1024) }).strict(),
  recall_memory: z.object({ query: z.string().min(1).max(4000) }).strict(),
  message_bot: z
    .object({
      bot_id: z.string().optional(),
      confirm_name: z.string().optional(),
      message: z.string().min(1).max(16_000),
      intent: z.enum(["request", "result", "question", "status", "fyi"]).optional(),
    })
    .strict(),
};
export const bridgeToolDefinitions = Object.entries(bridgeInputSchemas).map(([name, schema]) => ({
  name,
  description: bridgeDescriptions[name as keyof typeof bridgeInputSchemas],
  inputSchema: z.toJSONSchema(schema),
}));
export function computerMcpServer(socket: string, mode = "tools") {
  return {
    name: mode === "tools" ? "platform" : "permissions",
    type: "stdio",
    command: "/usr/local/bin/node",
    args: [
      "--input-type=module",
      "--eval",
      permissionProgram,
      "bridge",
      socket,
      mode,
      ...(mode === "tools" ? [JSON.stringify(bridgeToolDefinitions)] : []),
    ],
    env: [],
  };
}
