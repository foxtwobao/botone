import { approvalEffectKey, toolEffectIdempotencyKey } from "@rakazo/core/node/approval-effect-key";
import type { RunContext } from "../runs/assembly/run-context.js";
import { nextMutatingEffectOccurrence } from "../runs/assembly/run-context.js";
import type { ToolRequest } from "../runs/tools/run-tool-request.js";

export function runToolEffectKey(
  ctx: RunContext,
  request: Pick<ToolRequest, "name" | "executionId" | "replayEffectToolName" | "approvedEffectKey">,
  args: Record<string, unknown>,
  usesApprovalKey: boolean,
) {
  const { name, executionId, replayEffectToolName, approvedEffectKey } = request;
  const { runId } = ctx;
  // Desktop calls are separate RPCs. Bind a replay to the original call and prepared arguments.
  if (ctx.hostApproval)
    return approvalEffectKey(runId, replayEffectToolName, { executionId, args });
  // Count before choosing a key so an approved replay (occurrence 0 / base
  // key) cannot collide with a later identical-args call in this attempt.
  // request_secret stays single-use: retries must reuse the same card. A code is the exception:
  // a wrong or expired one needs a new card, so each request counts, and a retry still finds its
  // own through the saved turn.
  const occurrence =
    (name === "request_secret" && args.oneTimeCode === undefined) || name === "connect_app"
      ? 0
      : nextMutatingEffectOccurrence(
          ctx,
          replayEffectToolName,
          args,
          executionId,
          approvedEffectKey,
        );
  // An approved replay claims the row the user approved. A derived key can differ
  // (another call's occurrence count), which would ask again and strand the approval.
  return (
    approvedEffectKey ??
    (usesApprovalKey && occurrence === 0
      ? approvalEffectKey(runId, replayEffectToolName, args)
      : toolEffectIdempotencyKey(runId, replayEffectToolName, args, occurrence))
  );
}
