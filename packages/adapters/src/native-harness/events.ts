import { createHash } from "node:crypto";
import { redactSecrets, sanitizeUtf16ForJson } from "@rakazo/core";
import type { Prisma, Run, RunLease } from "@rakazo/db";
import { appendEventInTransaction } from "@rakazo/db";
import type { NativeExecutionEvent, NativeExecutionFrame } from "@rakazo/native-runtime/types";
import { persistMessageInTransaction } from "../runs/assembly/run-messages.js";
import { updateNativeInteraction } from "./answers.js";

export async function recordNativeEvent(
  tx: Prisma.TransactionClient,
  run: Run,
  frame: NativeExecutionFrame,
  {
    source,
    generation,
    lease,
    secrets,
    progress,
  }: {
    source: "host" | "platform";
    generation: string;
    lease: RunLease;
    secrets: string[];
    progress?: { text: string; streaming: boolean } | { delta: string; streaming: boolean };
  },
) {
  const { event } = frame;
  const clean = (value: string) => sanitizeUtf16ForJson(redactSecrets(value, secrets));
  if (event.type === "interaction") {
    const message = await persistMessageInTransaction(
      tx,
      run,
      "bot",
      [
        {
          kind: "ask",
          text: clean(event.request.title),
          detail: event.request.detail && clean(event.request.detail),
          input: "text",
          actions: event.request.actions.map(({ id, label }) => ({ id, label: clean(label) })),
          nativeRequestId: event.request.id,
          nativeKind: event.request.kind,
          nativeDelivery: "pending",
          status: "pending",
        },
      ],
      true,
      source === "platform" ? event.request.id : `${source}:${run.id}:${frame.sequence}`,
      false,
      lease,
    );
    await tx.nativeInteraction.create({
      data: {
        id: createHash("sha256")
          .update(JSON.stringify([run.id, event.request.id]))
          .digest("hex"),
        spaceId: run.spaceId,
        userId: run.userId,
        runId: run.id,
        requestId: event.request.id,
        generation,
        messageId: message.message.id,
      },
    });
    return message.eventSeq;
  }
  if (event.type === "interaction_closed") {
    const interaction = await tx.nativeInteraction.findUnique({
      where: { runId_requestId: { runId: run.id, requestId: event.id } },
    });
    if (interaction) return (await updateNativeInteraction(tx, interaction, event.status)).seq;
    return;
  }
  const mapped = progress
    ? { type: "thread.progress" as const, payload: progress }
    : activity(event, clean);
  if (!mapped) return;
  const recorded = await appendEventInTransaction(tx, {
    spaceId: run.spaceId,
    threadId: run.threadId,
    botId: run.botId,
    runId: run.id,
    lease,
    ...mapped,
  });
  return recorded.seq;
}

function activity(event: NativeExecutionEvent, clean: (value: string) => string) {
  if (event.type === "operation")
    return {
      type: "thread.progress" as const,
      payload: { text: clean(event.detail || event.name), activity: true },
    };
  if (event.type === "usage")
    return {
      type: "usage.recorded" as const,
      payload: {
        scope: event.scope ?? "run",
        inputTokens: event.inputTokens,
        outputTokens: event.outputTokens,
        costUsd: event.costUsd,
      },
    };
  return undefined;
}
