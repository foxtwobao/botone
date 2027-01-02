import type { Actor, CardAnswer } from "@rakazo/contracts";
import { ClientError } from "@rakazo/core";
import type { PrismaClient } from "@rakazo/db";

class NativeAnswerError extends ClientError {
  constructor(onDesktop: boolean) {
    super(
      "CONFLICT",
      onDesktop
        ? "Reply on the desktop that started this task."
        : "This prompt is no longer awaiting an answer",
    );
  }
}

/** Device approvals require the originating installation's grant. */
export async function assertPlatformAnswer(
  prisma: PrismaClient,
  actor: Actor,
  threadId: string,
  input: CardAnswer,
) {
  const interaction = await prisma.nativeInteraction.findFirst({
    where: {
      spaceId: actor.spaceId,
      messageId: input.messageId,
      runId: input.runId,
      run: { threadId },
    },
    select: { run: { select: { hostExecution: { select: { runId: true } } } } },
  });
  if (interaction) throw new NativeAnswerError(Boolean(interaction.run.hostExecution));
}
