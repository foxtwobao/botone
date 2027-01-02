import { z } from "zod";
import { bridgeDescriptions } from "./bridge.tool-definition.js";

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
};
export const bridgeToolDefinitions = Object.entries(bridgeInputSchemas).map(([name, schema]) => ({
  name,
  description: bridgeDescriptions[name as keyof typeof bridgeInputSchemas],
  inputSchema: z.toJSONSchema(schema),
}));
