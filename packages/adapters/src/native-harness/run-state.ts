import type { NativeExecutionScope } from "@rakazo/adapter-kit";
import type { BotExecution, PrismaClient, Run } from "@rakazo/db";

export const executionRelations = {
  nativeExecution: {
    select: { connectionId: true, requestRef: true, generation: true, lastSequence: true },
  },
  hostExecution: { select: { runId: true } },
  bot: { select: { executionConfiguration: true } },
} as const;

/** Keep ordinary chats to one read. Prisma otherwise queries each included execution relation. */
export async function loadRunForExecution(prisma: PrismaClient, id: string) {
  const run = await prisma.run.findUnique({
    where: {
      id,
      hostExecution: null,
      nativeExecution: null,
      bot: { executionConfiguration: null },
    },
  });
  return run
    ? { ...run, hostExecution: null, nativeExecution: null, bot: { executionConfiguration: null } }
    : prisma.run.findUnique({ where: { id }, include: executionRelations });
}

/** Before a dispatch is saved, Start and Stop must address the same process. */
export function configuredExecutionScope(
  run: Pick<Run, "spaceId" | "userId" | "botId" | "threadId">,
  computerId: string,
  { profileId, revision }: BotExecution,
): NativeExecutionScope {
  const { spaceId, userId, botId, threadId } = run;
  return { spaceId, userId, botId, threadId, computerId, profileId, revision };
}
