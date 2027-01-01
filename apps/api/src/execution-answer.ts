import { answerNativeInteraction } from "@rakazo/adapters";
import type { Actor, CardAnswer } from "@rakazo/contracts";
import { ClientError } from "@rakazo/core";
import type { RouterDeps } from "./router.js";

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

/** Null lets the existing thread answer handler continue for built-in prompts. */
export async function answerExecutionInput(
  deps: Pick<RouterDeps, "prisma" | "events">,
  actor: Actor,
  threadId: string,
  input: CardAnswer,
): Promise<{ ok: true } | null> {
  if (typeof input.answer !== "string") return null;
  const answered = await answerNativeInteraction(deps, {
    spaceId: actor.spaceId,
    userId: actor.userId,
    threadId,
    runId: input.runId,
    messageId: input.messageId,
    answer: input.answer,
  });
  if (answered === null) return null;
  if (!answered) {
    const host = await deps.prisma.hostExecution.findUnique({
      where: { runId: input.runId },
      select: { runId: true },
    });
    throw new NativeAnswerError(Boolean(host));
  }
  return { ok: true };
}
