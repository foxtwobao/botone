import type { Actor, HostGrant, HostPlatformCall } from "@rakazo/contracts";
import { HostDispatchSchema } from "@rakazo/contracts";
import { isSpaceMember } from "@rakazo/db";
import type { RunContext } from "../runs/assembly/run-context.js";
import type { RunExecutorServices } from "../runs/lifecycle/run-attempt.js";
import { holdRun } from "../runs/lifecycle/run-attempt.js";
import { takeoverContinuePlan } from "../runs/turn/takeover-resume.js";
import { authorizedHostExecution, HostExecutionError } from "./host-execution.js";
import { nativePlatformTools } from "./platform-tools.js";
import { executionRelations } from "./run-state.js";

export type HostPlatformCaller = { actor: Actor; sessionId?: string; signal?: AbortSignal };
export type HostPlatformRequest = HostGrant & { id: string; call: HostPlatformCall };

export async function executeHostPlatformTool(
  services: RunExecutorServices,
  who: HostPlatformCaller,
  input: HostPlatformRequest,
) {
  const deps = services.executorDeps;
  const { saved } = await authorizedHostExecution(deps, who, input);
  if (!HostDispatchSchema.parse(saved.dispatch).platformTools)
    throw new HostExecutionError("FORBIDDEN");
  const run = await deps.prisma.run.findFirst({
    where: {
      id: saved.runId,
      status: "running",
      leaseOwner: saved.installationId,
      leaseExpiresAt: { gt: new Date() },
      hostExecution: { terminal: null },
      bot: {
        userId: who.actor.userId,
        archivedAt: null,
        ...(saved.targetComputerId
          ? { computerId: saved.targetComputerId, computerSwitching: false }
          : {}),
      },
    },
    include: {
      ...executionRelations,
      routine: true,
      sourceMessage: { select: { createdAt: true } },
      bot: { select: { executionConfiguration: true, disabledBuiltinTools: true } },
      attempts: { where: { status: "running" } },
    },
  });
  const attempt = run?.attempts.find((a) => a.fence === run.leaseFence);
  if (!run || !attempt) throw new HostExecutionError("CONFLICT");
  const member = await isSpaceMember(deps.prisma, run);
  if (!member) throw new HostExecutionError("FORBIDDEN");

  // Host sync alone owns the attempt, lease renewal and finalization.
  const hold = holdRun(deps, {
    run,
    runId: run.id,
    current: run,
    stampedStartedAt: null,
    computerSwitching: undefined,
    workerId: saved.installationId,
    fence: run.leaseFence,
    attempt,
    executionStartedAt: run.startedAt ?? run.createdAt,
    computerLease: null,
    takeover: takeoverContinuePlan(run),
    firstLateSince: undefined,
    helperConversationThreadId: undefined,
    setupFailure: undefined,
  });
  clearInterval(hold.heartbeat);
  if (who.signal)
    hold.deps.shutdownSignal = deps.shutdownSignal
      ? AbortSignal.any([who.signal, deps.shutdownSignal])
      : who.signal;
  try {
    const host: NonNullable<RunContext["hostApproval"]> = {
      generation: saved.generation,
      resumeApproval: input.call.resumeApproval,
    };
    const tools = nativePlatformTools(
      services,
      hold,
      { provider: saved.profileId, id: saved.profileId },
      host,
    );
    const result = await tools.call({ id: input.id, ...input.call }, run.bot.disabledBuiltinTools);
    const text = JSON.stringify(result);
    return {
      result:
        Buffer.byteLength(text) > 256 * 1024
          ? JSON.stringify({ error: "Tool result exceeds the execution limit" })
          : text,
      pendingApproval: host.pendingApproval,
    };
  } finally {
    hold.detachShutdown?.();
    hold.abort.controller?.abort();
  }
}
