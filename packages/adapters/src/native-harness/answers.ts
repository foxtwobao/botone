import type { Prisma, PrismaClient, ThreadEvents } from "@rakazo/db";
import { appendEventInTransaction, changeMessageBlocks, storedMessageBlocks } from "@rakazo/db";

export async function submittedNativeAnswers(
  tx: Prisma.TransactionClient,
  runId: string,
  generation: string,
) {
  const submitted = await tx.nativeInteraction.findMany({
    where: { runId, generation, status: "submitted" },
    select: { requestId: true, message: { select: { id: true, blocks: true } } },
  });
  return submitted.flatMap((item) => {
    const block = storedMessageBlocks(item.message).find(
      (b) => b.kind === "ask" && b.nativeRequestId === item.requestId,
    );
    return block?.kind === "ask" && block.answer !== undefined
      ? [{ requestId: item.requestId, answer: block.answer }]
      : [];
  });
}

export async function updateNativeInteraction(
  tx: Prisma.TransactionClient,
  interaction: { id: string; messageId: string; runId: string; spaceId: string },
  status: "submitted" | "delivered" | "expired",
  answer?: string,
) {
  const message = await tx.message.findUniqueOrThrow({ where: { id: interaction.messageId } });
  const change = changeMessageBlocks(message, (block) =>
    block.kind === "ask" && block.nativeRequestId
      ? {
          ...block,
          nativeDelivery: status,
          ...(answer === undefined ? {} : { answer }),
          status: status === "submitted" ? "pending" : "answered",
        }
      : block,
  );
  await tx.nativeInteraction.update({ where: { id: interaction.id }, data: { status } });
  if (change)
    await tx.message.update({ where: { id: message.id }, data: { blocks: change.stored } });
  return appendEventInTransaction(tx, {
    spaceId: interaction.spaceId,
    threadId: message.threadId,
    botId: message.botId!,
    runId: interaction.runId,
    type: "thread.message.updated",
    payload: { messageId: message.id, blocks: change?.blocks ?? storedMessageBlocks(message) },
    ...(status === "expired" ? { allowCancelledRun: true } : {}),
  });
}

/** Call while holding the run lock, before notifying the thread after commit. */
export async function expireNativeInteractions(tx: Prisma.TransactionClient, runId: string) {
  const pending = await tx.nativeInteraction.findMany({
    where: { runId, status: { in: ["pending", "submitted"] } },
  });
  const events: { seq: number }[] = [];
  for (const interaction of pending)
    events.push(await updateNativeInteraction(tx, interaction, "expired"));
  return events;
}

/** Submission is durable first. Only the live original process can report delivery. */
export async function answerNativeInteraction(
  deps: { prisma: PrismaClient; events: ThreadEvents },
  input: {
    spaceId: string;
    userId: string;
    threadId: string;
    runId: string;
    messageId: string;
    answer: string;
    hostAuthorized?: boolean;
  },
): Promise<boolean | null> {
  const interaction = await deps.prisma.nativeInteraction.findFirst({
    where: { runId: input.runId, messageId: input.messageId, spaceId: input.spaceId },
  });
  if (!interaction) return null;
  if (interaction.userId !== input.userId || !input.answer || input.answer.length > 16_384)
    return false;
  const result = await deps.prisma.$transaction(async (tx) => {
    await tx.$queryRaw`SELECT id FROM runs WHERE id = ${input.runId} FOR UPDATE`;
    const run = await tx.run.findFirst({
      where: { id: input.runId, threadId: input.threadId, userId: input.userId, status: "running" },
      select: {
        hostExecution: { select: { generation: true } },
        nativeExecution: { select: { generation: true } },
      },
    });
    if (!run || (run.hostExecution && !input.hostAuthorized)) return false;
    const current = await tx.nativeInteraction.findUniqueOrThrow({ where: { id: interaction.id } });
    const execution = run.hostExecution ?? run.nativeExecution;
    if (current.generation !== execution?.generation) return false;
    const message = await tx.message.findUniqueOrThrow({ where: { id: input.messageId } });
    const block = storedMessageBlocks(message).find(
      (block) => block.kind === "ask" && block.nativeRequestId === current.requestId,
    );
    if (
      block?.kind !== "ask" ||
      (block.nativeKind === "permission" && !block.actions?.some((a) => a.id === input.answer))
    )
      return false;
    if (current.status !== "pending") {
      return (
        (current.status === "submitted" || current.status === "delivered") &&
        block.answer === input.answer
      );
    }
    return updateNativeInteraction(tx, current, "submitted", input.answer);
  });
  if (typeof result === "boolean") return result;
  await deps.events.notify(input.threadId, result.seq);
  return true;
}
