import { isRecord } from "@rakazo/core";
import type { Message, Prisma } from "@rakazo/db";
import { isPartialReplyClientNonce, readMessageBlocks, storedMessageBlocks } from "@rakazo/db";
import type { NativeExecutionStart } from "@rakazo/native-runtime/types";
import { PARTIAL_REPLY_NOTE } from "../messaging/automated-messages.prompt.js";

const MAX_CONTEXT_MESSAGE_LENGTH = 128 * 1024;

/** Spend the context budget on the newest messages, then replay them in conversation order. */
function formatHistory(
  history: (Pick<Message, "id" | "role" | "blocks"> & { clientNonce?: string | null })[],
) {
  const context: NonNullable<NativeExecutionStart["context"]> = [];
  let remaining = 200_000;
  for (const message of history) {
    if (!remaining) break;
    const role = message.role === "bot" ? "assistant" : message.role;
    if (role !== "user" && role !== "assistant" && role !== "system") continue;
    const text = storedMessageBlocks(message)
      .filter((block) => block.kind === "text")
      .map((block) => block.text)
      .join("\n");
    if (!text) continue;
    const partial = role === "assistant" && isPartialReplyClientNonce(message.clientNonce);
    const content = (partial ? `${text}\n\n${PARTIAL_REPLY_NOTE}` : text)
      .slice(-Math.min(remaining, MAX_CONTEXT_MESSAGE_LENGTH))
      .replace(/^[\uDC00-\uDFFF]/u, "");
    if (!content) continue;
    remaining -= content.length;
    context.push({ role, content });
  }
  return context.reverse();
}

type HostConversation = {
  spaceId: string;
  userId: string;
  bindingKey: string;
  engineVersion: string;
  threadId: string;
  instructions: string;
  beforeSeq: number;
  anchor?: { threadId: string; seq: number } | null;
};

async function resumableSession(db: Prisma.TransactionClient, input: HostConversation) {
  const { spaceId, userId, bindingKey, engineVersion, threadId } = input;
  // A failed turn can modify a session. Never fall back to an older successful turn.
  const latest = await db.hostExecution.findFirst({
    where: { spaceId, userId, bindingKey },
    orderBy: { createdAt: "desc" },
    select: {
      runId: true,
      engineVersion: true,
      terminal: true,
      sessionRef: true,
      dispatch: true,
      run: { select: { status: true, sourceMessage: { select: { threadId: true, seq: true } } } },
    },
  });
  const source = latest?.run.sourceMessage;
  if (
    latest?.terminal !== "completed" ||
    latest.run.status !== "completed" ||
    latest.engineVersion !== engineVersion ||
    !latest.sessionRef ||
    !isRecord(latest.dispatch) ||
    latest.dispatch.instructions !== input.instructions ||
    source?.threadId !== threadId ||
    source.seq >= input.beforeSeq
  )
    return;
  return {
    session: { id: latest.sessionRef, engineVersion },
    throughSeq: source.seq,
    runId: latest.runId,
  };
}

/** Choose the session and the history it hasn't seen together, before saving a new dispatch. */
export async function hostConversation(db: Prisma.TransactionClient, input: HostConversation) {
  const previous = await resumableSession(db, input);
  const { threadId, beforeSeq, anchor } = input;
  const take = 100;
  const select = { id: true, role: true, blocks: true, clientNonce: true } as const;
  const history = await db.message.findMany({
    where: {
      threadId,
      seq: { lt: beforeSeq, gt: previous?.throughSeq },
      role: { in: ["user", "bot"] },
      // Other messages may have arrived between the previous prompt and its reply.
      ...(previous
        ? {
            OR: [{ role: { not: "bot" } }, { runId: null }, { runId: { not: previous.runId } }],
          }
        : {}),
    },
    orderBy: { seq: "desc" },
    select,
    take,
  });
  if (!previous && anchor && history.length < take) {
    const parent = await db.message.findMany({
      where: { threadId: anchor.threadId, seq: { lte: anchor.seq }, role: { in: ["user", "bot"] } },
      orderBy: { seq: "desc" },
      select,
      take: Math.min(40, take - history.length),
    });
    for (const message of parent) {
      const { blocks, intact } = readMessageBlocks(message);
      if (intact && !blocks.some((block) => block.kind === "app_connect")) history.push(message);
    }
  }
  return { context: formatHistory(history), session: previous?.session };
}
