import type { NativeExecutionScope } from "@rakazo/adapter-kit";
import type { BotExecution, Run } from "@rakazo/db";

export const executionRelations = {
  nativeExecution: {
    select: { connectionId: true, requestRef: true, generation: true, lastSequence: true },
  },
  hostExecution: { select: { runId: true } },
  bot: { select: { executionConfiguration: true } },
} as const;

/** Before a dispatch is saved, Start and Stop must address the same process. */
export function configuredExecutionScope(
  run: Pick<Run, "spaceId" | "userId" | "botId" | "threadId">,
  computerId: string,
  { profileId, revision }: BotExecution,
): NativeExecutionScope {
  const { spaceId, userId, botId, threadId } = run;
  return { spaceId, userId, botId, threadId, computerId, profileId, revision };
}
