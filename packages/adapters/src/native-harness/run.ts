import { createHash } from "node:crypto";
import type { NativeExecutionSnapshot, NativeExecutionStart } from "@rakazo/adapter-kit";
import { createAdapterContext, readyExecutionProfile } from "@rakazo/adapter-kit";
import {
  abortableDelay,
  BACKGROUND_HELPER_TRIGGER,
  isRecord,
  messageBlockForArtifact,
  redactSecrets,
} from "@rakazo/core";
import {
  appendEventInTransaction,
  assertRunCanWriteHistory,
  RunHistoryWriteError,
  readMessageBlocks,
} from "@rakazo/db";
import { executionStartSchema } from "@rakazo/native-runtime/wire";
import { provisionComputer } from "../computers/computer-lifecycle.js";
import { returnBotMessageOutcome } from "../messaging/bot-messages.js";
import { persistMessageInTransaction } from "../runs/assembly/run-messages.js";
import type { RunExecutorServices, RunHold } from "../runs/lifecycle/run-attempt.js";
import { enqueueSteeringContinuation, failRunBeforeTurn } from "../runs/lifecycle/run-lifecycle.js";
import { attachWorkspaceFileToThread } from "../storage/thread-artifacts.js";
import { expireNativeInteractions, submittedNativeAnswers } from "./answers.js";
import { executeNativeBridgeTool } from "./bridge.js";
import { executionConnectionClient } from "./connection.js";
import { recordNativeEvent } from "./events.js";
import { nativeContext } from "./history.js";
import { nativePlatformTools } from "./platform-tools.js";
import { configuredExecutionScope } from "./run-state.js";

const digest = (value: unknown) => createHash("sha256").update(JSON.stringify(value)).digest("hex");
const leaseExpiry = () => new Date(Date.now() + 240_000).toISOString();

/** Entered before any built-in model or checkpoint resolution. Every trigger uses this route. */
export async function continueNativeRun(services: RunExecutorServices, hold: RunHold) {
  const { deps, run, workerId, fence, attempt } = hold;
  const lease = { owner: workerId, fence };
  let saved = run.nativeExecution;
  const configuration = run.bot.executionConfiguration;
  const bot = await deps.prisma.bot.findUniqueOrThrow({ where: { id: run.botId } });
  const fail = (message: string) =>
    failRunBeforeTurn(deps, run, bot.name, { attemptId: attempt.id, workerId, fence }, message);
  const connection = await deps.prisma.executionConnection.findFirst({
    where: {
      id: saved?.connectionId ?? configuration?.connectionId,
      spaceId: run.spaceId,
      userId: run.userId,
    },
  });
  if (!connection || connection.revokedAt || (!saved && configuration?.userId !== run.userId)) {
    await fail("The selected execution is unavailable for this account.");
    return;
  }
  const connect = () =>
    executionConnectionClient(
      { secrets: deps.secretStore, sandbox: deps.sandbox, prisma: deps.prisma },
      connection,
    );
  let client = await connect();
  let request: NativeExecutionStart;
  if (saved) {
    // The encrypted dispatch remains immutable through retries, settings edits, and worker takeover.
    request = executionStartSchema.parse(
      JSON.parse(await deps.secretStore.load(saved.requestRef, run.id)),
    );
  } else {
    const {
      task,
      thread,
      sourceMessage: source,
    } = await deps.prisma.run.findUniqueOrThrow({
      where: { id: run.id },
      select: {
        task: { select: { prompt: true } },
        thread: { select: { historyCompactionGeneration: true } },
        sourceMessage: { select: { id: true, seq: true, blocks: true } },
      },
    });
    const input = source && readMessageBlocks(source);
    if (
      input &&
      (!input.intact ||
        input.blocks.some((block) => ["image", "audio", "file", "video"].includes(block.kind)))
    ) {
      await fail("This execution does not accept attachments.");
      return;
    }
    if (
      run.trigger === BACKGROUND_HELPER_TRIGGER ||
      run.trigger === "messaging" ||
      run.modelPinned
    ) {
      await fail("This entry point requires the built-in execution.");
      return;
    }
    const scope = configuredExecutionScope(run, connection.computerId, configuration!);
    if (bot.computerId !== scope.computerId) {
      await fail("Choose an execution on this bot's computer.");
      return;
    }
    await provisionComputer(deps, scope.computerId, createAdapterContext(run, run.botId, run.id));
    client = await connect();
    const description = await client.describe().catch(() => null);
    const profile = description && readyExecutionProfile(description, connection, run, scope);
    if (!profile) {
      await fail("The selected execution has not passed its readiness checks.");
      return;
    }
    const model = configuration!.model ?? profile.defaultModel;
    const bindingKey = digest({
      scope,
      identity: connection.identity,
      connectionId: connection.id,
      model,
      instructions: bot.instructions,
      // Keep existing bindings for threads whose history has never been reset.
      historyGeneration: thread.historyCompactionGeneration || undefined,
    });
    const previous = await deps.prisma.nativeExecution.findFirst({
      where: { bindingKey, completed: true, run: { status: "completed" } },
      orderBy: { createdAt: "desc" },
      select: {
        sessionId: true,
        engineVersion: true,
        run: { select: { sourceMessage: { select: { seq: true } } } },
      },
    });
    const session =
      previous?.sessionId && previous.engineVersion
        ? { id: previous.sessionId, engineVersion: previous.engineVersion }
        : undefined;
    const previousSource = session && previous?.run.sourceMessage;
    const context = await nativeContext(
      deps.prisma,
      {
        threadId: run.threadId,
        seq: {
          ...(source ? { lt: source.seq } : {}),
          ...(previousSource ? { gt: previousSource.seq } : {}),
        },
        ...(session ? { NOT: { role: "bot", botId: run.botId } } : {}),
      },
      200,
    );
    request = executionStartSchema.parse({
      runId: run.id,
      scope,
      fence,
      leaseExpiresAt: leaseExpiry(),
      prompt: task.prompt,
      instructions: bot.instructions,
      context,
      ...(session ? { session } : {}),
      ...(model ? { model } : {}),
    });
    const secret = await deps.secretStore.put(
      JSON.stringify(request),
      createAdapterContext(run, run.botId, run.id),
      { recordId: run.id },
    );
    // A lease check and durable dispatch precede the first remote call.
    saved = await deps.prisma.$transaction(async (tx) => {
      await assertRunCanWriteHistory(tx, run.id, { lease });
      return tx.nativeExecution.create({
        data: {
          runId: run.id,
          spaceId: run.spaceId,
          userId: run.userId,
          connectionId: connection.id,
          requestRef: secret.ref,
          bindingKey,
        },
      });
    });
  }
  const target = { runId: run.id, scope: request.scope, fence };
  let after = 0;
  let assembled = "";
  let snapshot: NativeExecutionSnapshot;
  let unknownSince: number | undefined;
  const toolResults = new Map<string, string>();
  for (const event of await deps.prisma.event.findMany({
    where: { runId: run.id, type: "effect.recorded" },
  })) {
    const { payload } = event;
    if (!isRecord(payload)) continue;
    if (typeof payload.nativeToolRequestId === "string" && typeof payload.result === "string")
      toolResults.set(payload.nativeToolRequestId, payload.result);
  }
  const platform = nativePlatformTools(services, hold, {
    provider: request.scope.profileId,
    id: request.model ?? request.scope.profileId,
  });
  const deliveredTools = new Set<string>();
  try {
    while (hold.lease.valid && !deps.shutdownSignal?.aborted) {
      const current = await deps.prisma.run.findUniqueOrThrow({ where: { id: run.id } });
      if (current.leaseFence !== fence) return;
      if (current.status === "cancelled") {
        await client.stop(target);
        return;
      }
      if (current.leaseOwner !== workerId) return;
      const authorized = await deps.prisma.executionConnection.findFirst({
        where: { id: connection.id, revokedAt: null, spaceId: run.spaceId, userId: run.userId },
      });
      if (!authorized) {
        await client.stop(target);
        await expireRequests(hold);
        await fail("The execution connection was revoked.");
        return;
      }
      try {
        const leaseExpiresAt = leaseExpiry();
        snapshot = saved.generation
          ? await client.attach({ ...target, generation: saved.generation, after, leaseExpiresAt })
          : await client.start({ ...request, fence, leaseExpiresAt });
        unknownSince = undefined;
      } catch {
        // A lost response is unknown. Repeat only the same durable start or attach, never a new run.
        unknownSince ??= Date.now();
        if (Date.now() - unknownSince > 300_000) {
          await fail(
            "The execution could not be reached. Its result is unknown; the request was not restarted.",
          );
          return;
        }
        await abortableDelay(1000, deps.shutdownSignal);
        continue;
      }
      const control = { ...target, generation: snapshot.generation };
      if (saved.generation && saved.generation !== control.generation)
        throw new Error("execution_generation_changed");
      if (!saved.generation)
        saved = await deps.prisma.$transaction(async (tx) => {
          await assertRunCanWriteHistory(tx, run.id, { lease });
          return tx.nativeExecution.update({
            where: { runId: run.id },
            data: { generation: control.generation },
          });
        });
      for (const frame of snapshot.frames) {
        if (frame.sequence !== after + 1) throw new Error("execution_event_gap");
        after = frame.sequence;
        const event = frame.event;
        if (event.type === "text") assembled += event.text;
        if (["completed", "cancelled", "failed"].includes(event.type)) {
          await expireRequests(hold);
          const result =
            event.type === "completed"
              ? await deps.events.finalizeRun({
                  spaceId: run.spaceId,
                  threadId: run.threadId,
                  botId: run.botId,
                  runId: run.id,
                  taskId: run.taskId,
                  attemptId: attempt.id,
                  leaseOwner: workerId,
                  leaseFence: fence,
                  outcome: "completed",
                  blocks: assembled
                    ? [{ kind: "text", text: redactSecrets(assembled, deps.secrets) }]
                    : [],
                })
              : await fail(
                  event.type === "cancelled"
                    ? "The execution stopped."
                    : "The execution failed. Review its activity before retrying.",
                );
          if (result && typeof result !== "boolean")
            await enqueueSteeringContinuation(deps, result.continuationRunId);
          if (result && event.type === "completed") {
            await deps.prisma.nativeExecution.update({
              where: { runId: run.id },
              data: { completed: true },
            });
            if (run.trigger === "bot_message")
              await returnBotMessageOutcome(deps, run, bot, assembled, "result");
          }
          return;
        }
        if (frame.sequence <= saved.lastSequence) continue;
        if (event.type === "file") {
          if (!deps.artifacts) throw new Error("artifact_storage_unavailable");
          const currentBot = await deps.prisma.bot.findUniqueOrThrow({ where: { id: run.botId } });
          if (currentBot.disabledBuiltinTools.includes("attach_file"))
            throw new Error("attachment_tool_disabled");
          const group = await deps.prisma.thread.findUniqueOrThrow({
            where: { id: run.threadId },
            select: { groupId: true },
          });
          let eventSeq: number | undefined;
          await attachWorkspaceFileToThread(
            { ...deps, artifacts: deps.artifacts },
            {
              spaceId: run.spaceId,
              userId: run.userId,
              botId: run.botId,
              runId: run.id,
              groupId: group.groupId ?? undefined,
              filePath: event.name,
              bytes: Buffer.from(event.content, "base64"),
              operationId: `native:${run.id}:${frame.sequence}`,
              onAttached: async (tx, artifact) => {
                await assertRunCanWriteHistory(tx, run.id, { lease });
                const message = await persistMessageInTransaction(
                  tx,
                  run,
                  "bot",
                  [messageBlockForArtifact(artifact)],
                  true,
                  `native:${run.id}:${frame.sequence}`,
                  false,
                  lease,
                );
                eventSeq = message.eventSeq;
                await tx.nativeExecution.update({
                  where: { runId: run.id },
                  data: { lastSequence: frame.sequence },
                });
              },
            },
          );
          if (eventSeq !== undefined) await deps.events.notify(run.threadId, eventSeq);
          continue;
        }
        let toolResult: string | undefined;
        if (event.type === "tool_requested") {
          const result = await executeNativeBridgeTool(deps, run, event, platform, frame.sequence);
          if (platform.paused()) return;
          toolResult = JSON.stringify(result);
          if (Buffer.byteLength(toolResult) > 256 * 1024)
            toolResult = JSON.stringify({ error: "Tool result exceeds the execution limit" });
        }
        const seq = await deps.prisma.$transaction(async (tx) => {
          await assertRunCanWriteHistory(tx, run.id, { lease });
          let notification: number | undefined;
          if (event.type === "tool_requested") {
            notification = (
              await appendEventInTransaction(tx, {
                spaceId: run.spaceId,
                threadId: run.threadId,
                botId: run.botId,
                runId: run.id,
                lease,
                type: "effect.recorded",
                payload: { nativeToolRequestId: event.id, result: toolResult! },
              })
            ).seq;
          } else if (event.type !== "session") {
            notification = await recordNativeEvent(tx, run, frame, {
              source: "native",
              generation: control.generation,
              lease,
            });
          }
          await tx.nativeExecution.update({
            where: { runId: run.id },
            data: {
              lastSequence: frame.sequence,
              ...(event.type === "session"
                ? { sessionId: event.session.id, engineVersion: event.session.engineVersion }
                : {}),
            },
          });
          return notification;
        });
        saved.lastSequence = frame.sequence;
        if (event.type === "tool_requested") toolResults.set(event.id, toolResult!);
        if (seq !== undefined) await deps.events.notify(run.threadId, seq);
      }
      for (const [requestId, result] of toolResults) {
        if (!deliveredTools.has(requestId)) {
          await client.toolResult({ ...control, requestId, result }).then(
            () => deliveredTools.add(requestId),
            () => undefined,
          );
        }
      }
      const submitted = await submittedNativeAnswers(deps.prisma, run.id, control.generation);
      for (const { requestId, answer } of submitted) {
        if (!answer) continue;
        // Receipt events drive the card. A failed HTTP response does not mark it approved.
        await client.respond({ ...control, requestId, answer }).catch(() => undefined);
      }
      if (snapshot.frames.length < 128) await abortableDelay(500, deps.shutdownSignal);
    }
  } catch (error) {
    if (error instanceof RunHistoryWriteError || !hold.lease.valid || deps.shutdownSignal?.aborted)
      return;
    // No fresh dispatch after an event/protocol failure. Stop first, then report the failure.
    await client.stop(target);
    await expireRequests(hold);
    await fail("The execution could not continue safely.");
  }
}

async function expireRequests({ deps, run, workerId, fence }: RunHold) {
  const events = await deps.prisma.$transaction(async (tx) => {
    await assertRunCanWriteHistory(tx, run.id, { lease: { owner: workerId, fence } });
    return expireNativeInteractions(tx, run.id);
  });
  for (const event of events) await deps.events.notify(run.threadId, event.seq);
}
