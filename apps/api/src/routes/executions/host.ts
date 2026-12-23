import { executeHostComputerTool } from "@rakazo/adapters/host-computer";
import {
  answerHostExecution,
  startHostExecution,
  syncHostExecution,
} from "@rakazo/adapters/host-execution";
import type { RouterContext } from "../context.js";

export function hostExecutionRoutes({ deps, authed }: RouterContext) {
  return {
    tool: authed.executions.host.tool.handler(({ context, input }) =>
      executeHostComputerTool(deps, context, input),
    ),
    start: authed.executions.host.start.handler(({ context, input }) =>
      startHostExecution(deps, context, input),
    ),
    sync: authed.executions.host.sync.handler(({ context, input }) =>
      syncHostExecution(deps, context, input),
    ),
    answer: authed.executions.host.answer.handler(({ context, input }) =>
      answerHostExecution(deps, context, input),
    ),
  };
}
