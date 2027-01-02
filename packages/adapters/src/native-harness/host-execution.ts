import { createHash, randomUUID } from "node:crypto";
import type { JobPublisher, SandboxProvider } from "@rakazo/adapter-kit";
import { createAdapterContext, runJobKey } from "@rakazo/adapter-kit";
import type { Actor, HostFrame, HostGrant, HostStart, MessageBlock } from "@rakazo/contracts";
import { HostDispatchSchema } from "@rakazo/contracts";
import { ACTIVE_RUN_STATUSES, ClientError } from "@rakazo/core";
import { secretEquals } from "@rakazo/core/node/secret-equals";
import type { HostExecution, Prisma, PrismaClient, ThreadEvents } from "@rakazo/db";
import {
  appendEventInTransaction,
  assertBotChatOpen,
  ChatMovedError,
  cancelRunsInTransaction,
  createThreadMessageInTransaction,
  expireComputerExecutionLeases,
  lockRows,
  lockSpacePolicy,
  ModelLockedError,
  PrivateChatComputerOffError,
  partialReplyClientNonce,
  readSpacePolicy,
  THREAD_LOCK_TRANSACTION_OPTIONS,
} from "@rakazo/db";
import { wrapJobPayload } from "@rakazo/logging";
import { cancelComputerRunWork, scheduleComputerSleep } from "./../computers/computer-idle.js";
import { toComputerRef } from "./../computers/screens/computer-support.js";
import { persistMessageInTransaction } from "./../runs/assembly/run-messages.js";
import type { ExecutorDeps } from "../runs/executor/executor-deps.js";
import { enqueueSteeringContinuation } from "../runs/lifecycle/run-lifecycle.js";
import {
  answerNativeInteraction,
  expireNativeInteractions,
  submittedNativeAnswers,
} from "./answers.js";
import { recordNativeEvent } from "./events.js";
import { hostConversation } from "./history.js";
import { hostComputerTarget } from "./host-computer-target.js";
import { openPendingOutput, sealPendingOutput, splitHostOutput } from "./host-output.js";
import { nativeOutput, nativeRedactions, outputFrames, terminalType } from "./output.js";

const LEASE_MS = 90_000;
const digest = (value: unknown) => createHash("sha256").update(JSON.stringify(value)).digest("hex");
export class HostExecutionError extends ClientError {
  constructor(
    code: "NOT_FOUND" | "FORBIDDEN" | "CONFLICT" | "BAD_REQUEST",
    message = "Local execution unavailable",
  ) {
    super(code, message);
  }
}
export interface HostExecutionDeps {
  prisma: PrismaClient;
  events: ThreadEvents;
  sandbox?: SandboxProvider;
  jobs?: JobPublisher;
}
interface HostActor {
  actor: Actor;
  sessionId?: string;
}

function hostTokenMatches(saved: string, token: string) {
  const candidate = digest(token);
  return secretEquals(saved, candidate);
}

/** The delayed job can only expire a desktop run; it can never dispatch its prompt. */
async function scheduleHostBackup(tx: Prisma.TransactionClient, runId: string, expires: Date) {
  const payload = JSON.stringify(wrapJobPayload({ runId }));
  const key = runJobKey(runId);
  const at = new Date(expires.getTime() + 5_000);
  await tx.$executeRaw`SELECT graphile_worker.add_job('run.continue', ${payload}::json, run_at := ${at}, job_key := ${key}, max_attempts := 10)`;
}

function authorize(
  saved: HostExecution | null,
  who: HostActor,
  token: string,
): asserts saved is HostExecution {
  if (
    !saved ||
    !who.sessionId ||
    saved.spaceId !== who.actor.spaceId ||
    saved.userId !== who.actor.userId ||
    saved.authSessionId !== who.sessionId ||
    !hostTokenMatches(saved.tokenHash, token)
  )
    throw new HostExecutionError("FORBIDDEN");
}

export async function authorizedHostExecution(
  deps: HostExecutionDeps,
  who: HostActor,
  grant: HostGrant,
) {
  const saved = await deps.prisma.hostExecution.findUnique({ where: { runId: grant.runId } });
  authorize(saved, who, grant.token);
  const run = await deps.prisma.run.findUniqueOrThrow({
    where: { id: saved.runId },
    include: { bot: true },
  });
  if (
    run.bot.spaceId !== who.actor.spaceId ||
    run.bot.userId !== who.actor.userId ||
    run.bot.archivedAt
  )
    throw new HostExecutionError("FORBIDDEN");
  return { saved, run };
}

export async function startHostExecution(
  deps: HostExecutionDeps,
  who: HostActor,
  input: HostStart,
  threadRef: { id: string; sideChatOfMessageId: string | null },
) {
  if (!who.sessionId) throw new HostExecutionError("FORBIDDEN");
  const { actor, sessionId } = who;
  const { botId } = input.chat;
  const nonce = `host:${digest([actor.userId, botId, threadRef.id, input.installationId, input.clientNonce])}`;
  const result = await deps.prisma.$transaction(async (tx) => {
    const anchor = threadRef.sideChatOfMessageId
      ? await tx.message.findUnique({
          where: { id: threadRef.sideChatOfMessageId },
          select: { threadId: true, seq: true, thread: { select: { nextEventSeq: true } } },
        })
      : null;
    if (threadRef.sideChatOfMessageId && !anchor) throw new ChatMovedError();
    const parent = anchor
      ? { threadId: anchor.threadId, cursor: anchor.thread.nextEventSeq - 1 }
      : undefined;
    // A mode change locks the parent chat. Clear can remove the side chat while we wait.
    await lockRows(tx, { threads: anchor ? [anchor.threadId, threadRef.id] : threadRef.id });
    await assertBotChatOpen(tx, anchor?.threadId ?? threadRef.id);
    const thread = await tx.thread.findUnique({ where: { id: threadRef.id } });
    if (!thread || thread.sideChatOfMessageId !== threadRef.sideChatOfMessageId)
      throw new ChatMovedError();
    const bot = await tx.bot.findFirst({
      where: { id: botId, spaceId: actor.spaceId, userId: actor.userId, archivedAt: null },
    });
    if (!bot) throw new HostExecutionError("NOT_FOUND");
    // A device model name cannot verify the provider pinned by the Space.
    await lockSpacePolicy(tx, actor.spaceId);
    if ((await readSpacePolicy(tx, actor.spaceId)).model !== null) throw new ModelLockedError();
    const checkComputer = async (computerId: string | null) => {
      if (thread.memberUserId) throw new PrivateChatComputerOffError();
      if (!computerId || !(await hostComputerTarget(tx, actor, botId, thread.id, computerId)))
        throw new HostExecutionError("CONFLICT", "Computer unavailable");
    };
    const existing = await tx.run.findUnique({
      where: { spaceId_clientNonce: { spaceId: actor.spaceId, clientNonce: nonce } },
      include: { hostExecution: true },
      omit: { prompt: false },
    });
    if (existing) {
      authorize(existing.hostExecution, who, input.token);
      if (existing.hostExecution.requestHash !== digest(input))
        throw new HostExecutionError("CONFLICT");
      if (!existing.sourceMessageId) throw new HostExecutionError("CONFLICT");
      if (
        existing.prompt !== input.text ||
        existing.hostExecution.installationId !== input.installationId ||
        existing.hostExecution.profileId !== input.profileId ||
        existing.hostExecution.engineVersion !== input.engineVersion
      )
        throw new HostExecutionError("CONFLICT");
      if (
        input.target === "computer" &&
        existing.status === "running" &&
        !existing.hostExecution.terminal
      )
        await checkComputer(existing.hostExecution.targetComputerId);
      const source = await tx.message.findUniqueOrThrow({
        where: { id: existing.sourceMessageId },
      });
      return {
        run: existing,
        saved: existing.hostExecution,
        cursor: thread.nextEventSeq - 1,
        parent,
        messageSeq: source.seq,
      };
    }
    if (
      await tx.run.findFirst({
        where: { botId, threadId: thread.id, status: { in: [...ACTIVE_RUN_STATUSES] } },
      })
    )
      throw new HostExecutionError(
        "CONFLICT",
        "Stop the current task before starting a local task",
      );
    if (input.target === "computer") await checkComputer(bot.computerId);
    const bindingKey = digest([
      actor.spaceId,
      actor.userId,
      bot.id,
      thread.id,
      thread.historyCompactionGeneration,
      input.installationId,
      input.profileId,
      input.revision,
      input.engineVersion,
      input.target,
      input.target === "computer" ? bot.computerId : null,
      input.model ?? null,
      // Codex persists dynamic tools at thread creation. Never resume a pre-bridge session.
      ...(input.platformTools ? ["platform"] : []),
    ]);
    const conversation = await hostConversation(tx, {
      instructions: bot.instructions,
      spaceId: actor.spaceId,
      userId: actor.userId,
      bindingKey,
      engineVersion: input.engineVersion,
      threadId: thread.id,
      beforeSeq: thread.nextMessageSeq,
      anchor,
    });
    const dispatch = HostDispatchSchema.parse({
      ...(input.platformTools ? { platformTools: true } : {}),
      instructions: bot.instructions,
      ...conversation,
    });
    const now = new Date();
    const leaseExpiresAt = new Date(now.getTime() + LEASE_MS);
    const run = await tx.run.create({
      data: {
        spaceId: actor.spaceId,
        userId: actor.userId,
        botId: bot.id,
        threadId: thread.id,
        prompt: input.text,
        trigger: "user",
        runsInLocalWorkspace: input.target === "workspace",
        status: "running",
        clientNonce: nonce,
        leaseOwner: input.installationId,
        leaseFence: 1,
        leaseExpiresAt,
        startedAt: now,
        attempts: { create: { fence: 1, status: "running" } },
      },
    });
    const message = await createThreadMessageInTransaction(tx, {
      threadId: thread.id,
      role: "user",
      blocks: [{ kind: "text", text: input.text }],
      authorUserId: actor.userId,
      runId: run.id,
      clientNonce: input.clientNonce,
    });
    await tx.run.update({ where: { id: run.id }, data: { sourceMessageId: message.id } });
    await appendEventInTransaction(tx, {
      spaceId: actor.spaceId,
      threadId: thread.id,
      botId: bot.id,
      runId: run.id,
      type: "thread.message.created",
      payload: { messageId: message.id, seq: message.seq, role: "user", blocks: message.blocks },
    });
    const started = await appendEventInTransaction(tx, {
      spaceId: actor.spaceId,
      threadId: thread.id,
      botId: bot.id,
      runId: run.id,
      type: "run.started",
      payload: { taskId: run.taskId },
    });
    const saved = await tx.hostExecution.create({
      data: {
        runId: run.id,
        spaceId: actor.spaceId,
        userId: actor.userId,
        authSessionId: sessionId,
        installationId: input.installationId,
        profileId: input.profileId,
        bindingKey,
        generation: randomUUID(),
        tokenHash: digest(input.token),
        requestHash: digest(input),
        engineVersion: input.engineVersion,
        targetComputerId: input.target === "computer" ? bot.computerId : null,
        dispatch,
      },
    });
    await scheduleHostBackup(tx, run.id, leaseExpiresAt);
    return { run, saved, cursor: started.seq, parent, messageSeq: message.seq };
  }, THREAD_LOCK_TRANSACTION_OPTIONS);
  await deps.events.notify(threadRef.id, result.cursor);
  return {
    runId: result.run.id,
    token: input.token,
    taskId: result.run.taskId,
    seq: result.messageSeq,
    threadId: threadRef.id,
    userId: actor.userId,
    spaceId: actor.spaceId,
    generation: result.saved.generation,
    leaseExpiresAt: (result.run.leaseExpiresAt ?? new Date(0)).toISOString(),
    cursor: result.cursor,
    parent: result.parent,
    stopped:
      result.run.status !== "running" ||
      Boolean(result.saved.terminal) ||
      !result.run.leaseExpiresAt ||
      result.run.leaseExpiresAt <= new Date(),
    ...HostDispatchSchema.parse(result.saved.dispatch),
  };
}

function checkHostFrames(after: number, frames: HostFrame[]) {
  let sequence = after;
  for (const frame of frames) {
    if (frame.sequence <= after) continue;
    const { event } = frame;
    // Platform approvals are issued and acknowledged only by the server.
    if (
      (event.type === "interaction" && event.request.id.startsWith("platform:")) ||
      (event.type === "interaction_closed" && event.id.startsWith("platform:"))
    )
      throw new HostExecutionError("FORBIDDEN");
    if (frame.sequence !== sequence + 1)
      throw new HostExecutionError("CONFLICT", "Execution event gap");
    sequence = frame.sequence;
  }
  return sequence;
}

export async function syncHostExecution(
  deps: ExecutorDeps,
  who: HostActor,
  input: HostGrant & { frames: HostFrame[] },
) {
  const authorized = await authorizedHostExecution(deps, who, input);
  const secrets = [...deps.secrets, input.token];
  if (
    input.frames.some(
      ({ sequence, event }) =>
        sequence > authorized.saved.lastSequence &&
        (event.type === "text" ||
          event.type === "operation" ||
          event.type === "interaction" ||
          terminalType(event)),
    )
  ) {
    secrets.push(...(await nativeRedactions(deps, authorized.run)));
  }
  const result = await deps.prisma.$transaction(async (tx) => {
    await lockRows(tx, { threads: authorized.run.threadId, runs: input.runId });
    const run = await tx.run.findUniqueOrThrow({ where: { id: input.runId } });
    const saved = await tx.hostExecution.findUniqueOrThrow({ where: { runId: input.runId } });
    authorize(saved, who, input.token);
    const now = new Date();
    if (run.status !== "running" || !run.leaseExpiresAt || run.leaseExpiresAt <= now)
      return {
        after: saved.lastSequence,
        leaseExpiresAt: new Date(0).toISOString(),
        stopped: true,
        answers: [],
        seq: undefined,
      };
    const sequence = checkHostFrames(saved.lastSequence, input.frames);
    const fresh = input.frames.filter((frame) => frame.sequence > saved.lastSequence);
    const changesText = fresh.some(({ event }) => event.type === "text" || terminalType(event));
    const pending = changesText ? await openPendingOutput(deps.prisma, saved) : undefined;
    const { published, appended } = splitHostOutput(saved.resultText, pending);
    const output = changesText
      ? nativeOutput(secrets, published, pending?.state, appended)
      : undefined;
    let bytes = pending
      ? pending.bytes + Buffer.byteLength(appended)
      : output
        ? Buffer.byteLength(published)
        : 0;
    let terminal = saved.terminal;
    let seq: number | undefined;
    const lease = { owner: saved.installationId, fence: run.leaseFence };
    for (const frame of outputFrames(fresh, saved.lastSequence)) {
      if (terminal) throw new HostExecutionError("CONFLICT");
      const event = frame.event;
      if (event.type === "session") {
        if (event.session.engineVersion !== saved.engineVersion)
          throw new HostExecutionError("BAD_REQUEST");
        await tx.hostExecution.update({
          where: { runId: run.id },
          data: { sessionRef: event.session.id },
        });
        continue;
      }
      if (event.type === "text") {
        bytes += Buffer.byteLength(event.text);
        if (bytes > 2 * 1024 * 1024)
          throw new HostExecutionError("BAD_REQUEST", "Execution output too large");
      }
      terminal = terminalType(event) ?? null;
      seq =
        (await recordNativeEvent(tx, run, frame, {
          source: "host",
          generation: saved.generation,
          lease,
          secrets,
          progress: output?.progress(event),
        })) ?? seq;
    }
    const expires = new Date(now.getTime() + LEASE_MS);
    if (fresh.length) {
      const data: Prisma.HostExecutionUpdateInput = { lastSequence: sequence, terminal };
      if (output && terminal) {
        data.resultText = output.reply();
        data.outputState = null;
      } else if (output) {
        const { text, state, tail } = output.checkpoint();
        data.resultText = text;
        data.outputState = await sealPendingOutput(deps.prisma, saved, {
          state,
          bytes,
          tail,
          publishedLength: text.length,
        });
      }
      await tx.hostExecution.update({ where: { runId: run.id }, data });
    }
    await tx.run.update({ where: { id: run.id }, data: { leaseExpiresAt: expires } });
    if (saved.targetComputerId)
      await tx.computerExecutionLease.updateMany({
        where: { runId: run.id, computerId: saved.targetComputerId },
        data: { expiresAt: expires },
      });
    await scheduleHostBackup(tx, run.id, expires);
    const answers = terminal ? [] : await submittedNativeAnswers(tx, run.id, saved.generation);
    return {
      after: sequence,
      leaseExpiresAt: expires.toISOString(),
      stopped: Boolean(terminal),
      redactedSequence: output && terminal ? sequence : undefined,
      answers,
      seq,
    };
  }, THREAD_LOCK_TRANSACTION_OPTIONS);
  if (result.seq !== undefined) await deps.events.notify(authorized.run.threadId, result.seq);
  if (result.stopped) await finishHostExecution(deps, input.runId, result.redactedSequence);
  return {
    after: result.after,
    leaseExpiresAt: result.leaseExpiresAt,
    stopped: result.stopped,
    answers: result.answers,
  };
}

/** Retrying this only commits a terminal outcome. It never contacts a desktop. */
export async function finishHostExecution(
  deps: ExecutorDeps,
  runId: string,
  redactedSequence?: number,
) {
  const run = await deps.prisma.run.findUnique({
    where: { id: runId },
    include: { hostExecution: true, attempts: { where: { status: "running" }, take: 1 } },
  });
  const saved = run?.hostExecution;
  if (!run || !saved) return;
  const running = run.status === "running";
  if (running && !saved.terminal && run.leaseExpiresAt && run.leaseExpiresAt > new Date()) {
    await deps.prisma.$transaction((tx) => scheduleHostBackup(tx, runId, run.leaseExpiresAt!));
    return;
  }
  if (running && saved.targetComputerId && deps.sandbox && saved.terminal !== "completed") {
    const computer = await deps.prisma.computer.findUnique({
      where: { id: saved.targetComputerId },
    });
    if (computer?.providerRef)
      await cancelComputerRunWork(deps.sandbox, toComputerRef(computer), computer.id, run.id, {
        ...createAdapterContext(run, run.botId, run.id),
        runId: run.id,
        signal: AbortSignal.timeout(20_000),
      });
  }
  const pending = await openPendingOutput(deps.prisma, saved);
  // compat-shim(after v0.50.0) An old writer can persist the terminal frame before finalization.
  const { published, appended } = splitHostOutput(saved.resultText, pending);
  const text = published + (pending?.tail ?? "") + appended;
  const legacy =
    saved.lastSequence !== redactedSequence &&
    (running || run.status === "cancelled") &&
    (!pending || appended.length > 0) &&
    text.length > 0;
  const resultText = legacy
    ? nativeOutput([...deps.secrets, ...(await nativeRedactions(deps, run))], text).reply()
    : text;
  const closed = await deps.prisma.$transaction(async (tx) => {
    await lockRows(tx, { threads: run.threadId, runs: run.id });
    const current = await tx.run.findUnique({
      where: { id: runId },
      select: { status: true, sourceMessageId: true, leaseExpiresAt: true },
    });
    if (!current || (running && current.status !== "running")) return;
    if (running && !saved.terminal && current.leaseExpiresAt && current.leaseExpiresAt > new Date())
      return;
    if (pending || resultText !== saved.resultText) {
      const flushed = await tx.hostExecution.updateMany({
        where: {
          runId,
          lastSequence: saved.lastSequence,
          outputState: pending ? { not: null } : null,
        },
        data: { resultText, outputState: null },
      });
      if (!flushed.count) return;
    }
    const events = await expireNativeInteractions(tx, [runId]);
    const cancelling = running && saved.terminal === "cancelled";
    // Clear removes the source. A repeated Stop must not recreate a reply or add it twice.
    if ((cancelling || current.status === "cancelled") && current.sourceMessageId && resultText) {
      const clientNonce = partialReplyClientNonce(runId);
      const existing = await tx.message.findUnique({
        where: { threadId_clientNonce: { threadId: run.threadId, clientNonce } },
        select: { id: true },
      });
      if (!existing) {
        const message = await persistMessageInTransaction(
          tx,
          run,
          "bot",
          [{ kind: "text", text: resultText }],
          true,
          clientNonce,
          true,
        );
        events.push({ seq: message.eventSeq });
      }
    }
    if (cancelling) {
      if ((await cancelRunsInTransaction(tx, [run], new Date())).length)
        events.push(
          await appendEventInTransaction(tx, {
            spaceId: run.spaceId,
            threadId: run.threadId,
            botId: run.botId,
            runId,
            type: "run.cancelled",
            payload: {},
            allowCancelledRun: true,
          }),
        );
    }
    return events;
  }, THREAD_LOCK_TRANSACTION_OPTIONS);
  if (!closed) return;
  for (const event of closed) await deps.events.notify(run.threadId, event.seq);
  if (!running) return;
  if (saved.terminal !== "cancelled" && run.attempts[0] && run.leaseOwner) {
    const blocks: MessageBlock[] = resultText ? [{ kind: "text", text: resultText }] : [];
    const result = await deps.events.finalizeRun({
      spaceId: run.spaceId,
      threadId: run.threadId,
      botId: run.botId,
      runId,
      taskId: run.taskId,
      attemptId: run.attempts[0].id,
      leaseOwner: run.leaseOwner,
      leaseFence: run.leaseFence,
      ...(saved.terminal === "completed"
        ? { outcome: "completed" as const, blocks }
        : {
            outcome: "failed" as const,
            error: saved.terminal
              ? "The local execution failed. Review its activity before retrying."
              : "The desktop disconnected. Review the local workspace before retrying.",
            partialReply: blocks,
          }),
    });
    if (result) await enqueueSteeringContinuation(deps, result.continuationRunId);
  }
  if (saved.targetComputerId) {
    await expireComputerExecutionLeases(deps.prisma, { runId, computerId: saved.targetComputerId });
    if (deps.jobs) scheduleComputerSleep(deps.jobs, saved.targetComputerId);
  }
  const key = runJobKey(runId);
  await deps.prisma.$executeRaw`SELECT graphile_worker.remove_job(${key})`;
}

export async function answerHostExecution(
  deps: HostExecutionDeps,
  who: HostActor,
  input: HostGrant & { messageId: string; answer: string },
) {
  const { saved, run } = await authorizedHostExecution(deps, who, input);
  if (saved.terminal) return { ok: false };
  if (run.status !== "running" || !run.leaseExpiresAt || run.leaseExpiresAt <= new Date())
    return { ok: false };
  return {
    ok: await answerNativeInteraction(deps, {
      spaceId: who.actor.spaceId,
      userId: who.actor.userId,
      threadId: run.threadId,
      runId: run.id,
      messageId: input.messageId,
      answer: input.answer,
    }),
  };
}
