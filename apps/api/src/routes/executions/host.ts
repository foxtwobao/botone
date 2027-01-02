import { executeHostComputerTool } from "@rakazo/adapters/host-computer";
import { answerHostExecution, startHostExecution } from "@rakazo/adapters/host-execution";
import { IsolationError } from "@rakazo/db";
import { assertShownThread } from "../../threads/chat-moved.js";
import { resolveThreadTarget } from "../../threads/thread-target.js";
import type { RouterContext } from "../context.js";

export function hostExecutionRoutes({ deps, authed }: RouterContext) {
  return {
    tool: authed.executions.host.tool.handler(({ context, input }) =>
      input.call.name === "find_tool" || input.call.name === "use_tool"
        ? deps.hostExecution.platformTool(context, { ...input, call: input.call })
        : executeHostComputerTool(deps, context, { ...input, call: input.call }),
    ),
    start: authed.executions.host.start.handler(async ({ context, input }) => {
      const target = await resolveThreadTarget(deps.prisma, context.actor, input.chat);
      assertShownThread(target, input.chat.expectedThreadId);
      if (target.kind !== "bot" || !target.bot.thread) throw new IsolationError();
      return startHostExecution(deps, context, input, target.bot.thread);
    }),
    sync: authed.executions.host.sync.handler(({ context, input }) =>
      deps.hostExecution.sync(context, input),
    ),
    answer: authed.executions.host.answer.handler(({ context, input }) =>
      answerHostExecution(deps, context, input),
    ),
  };
}
