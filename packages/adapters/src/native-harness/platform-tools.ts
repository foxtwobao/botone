import { disabledBuiltinToolSet } from "@rakazo/contracts";
import { bridgeInputSchemas } from "@rakazo/native-runtime/bridge-tools";
import { redactConnectorPayload } from "../integrations/connector-safety.js";
import { assembleRunTools } from "../runs/assembly/run-assembly.js";
import type { RunContext } from "../runs/assembly/run-context.js";
import { recordOutsideText } from "../runs/assembly/run-context.js";
import type { RunExecutorServices, RunHold } from "../runs/lifecycle/run-attempt.js";
import { applyTool } from "../runs/tools/run-tools.js";
import { collectionTools } from "../runs/tools/run-tools-collections.js";
import { pageTools } from "../runs/tools/run-tools-pages.js";
import { taskTools } from "../runs/tools/run-tools-tasks.js";
import { findTools } from "../tools/builtin-tool-bridge.js";
import { parseConnectorToolArgs } from "../tools/lazy-tool-catalog.js";

// Only platform handlers that can finish through the native request/result protocol.
// Computer, credential and interaction tools have their own permission boundaries.
const supported = new Set([
  ...Object.keys(pageTools),
  ...Object.keys(collectionTools),
  ...Object.keys(taskTools),
]);

export function nativePlatformTools(
  services: RunExecutorServices,
  hold: RunHold,
  model: { provider: string; id: string },
  host?: RunContext["hostApproval"],
) {
  let ctx: RunContext | undefined;
  return {
    paused: () => ctx?.state.approval.pausePending,
    async call(
      call: { id: string; name: string; input: Record<string, unknown> },
      disabled: string[],
      sequence?: number,
    ) {
      if (!ctx) {
        const assembled = await assembleRunTools(services, hold, {
          scripted: false,
          mainRunModel: model,
        });
        if (!assembled) return { error: "Tool unavailable" };
        ctx = assembled.ctx;
        ctx.hostApproval = host;
      }
      const blocked = disabledBuiltinToolSet(disabled);
      const available = ctx.tools.builtins.filter(
        (tool) => supported.has(tool.name) && !blocked.has(tool.name),
      );
      if (call.name === "find_tool") {
        const input = bridgeInputSchemas.find_tool.safeParse(call.input);
        if (!input.success) return { error: "Invalid tool arguments" };
        if (!input.data.names?.length && !input.data.query?.trim())
          return { names: available.map(({ name }) => name) };
        return (await findTools({ deferred: available }, input.data)).result;
      }
      const input = bridgeInputSchemas.use_tool.safeParse(call.input);
      if (!input.success) return { error: "Invalid tool arguments" };
      const tool = available.find(({ name }) => name === input.data.name);
      if (!tool) return { error: "Tool unavailable" };
      const id = `native:${hold.runId}:${call.id}`;
      let args: Record<string, unknown>;
      try {
        args = parseConnectorToolArgs(tool.inputSchema, input.data.arguments);
      } catch {
        return { error: "Invalid tool arguments" };
      }
      // The CLI reads files and sites outside the server. Only owner messages can vouch for targets.
      recordOutsideText(ctx, args);
      ctx.state.effects.nativeSequence = sequence;
      const result = await applyTool(ctx, tool.name, args, id);
      return redactConnectorPayload(result, ctx.secrets);
    },
  };
}
