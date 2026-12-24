import { assertRunCanWriteHistory } from "@rakazo/db";
import type { ApprovalCardOptions } from "../approvals/approval-ask.js";
import { buildApprovalAskBlock } from "../approvals/approval-ask.js";
import type { RunContext } from "../runs/assembly/run-context.js";
import type { ToolCall } from "../runs/tools/run-tool-gate.js";
import { submittedNativeAnswers, updateNativeInteraction } from "./answers.js";
import { recordNativeEvent } from "./events.js";

/** Keep the desktop attempt live. Only the authenticated answer to this exact effect can release it. */
export async function gateHostApproval(
  ctx: RunContext,
  host: NonNullable<RunContext["hostApproval"]>,
  call: ToolCall,
  effectId: string,
  card: ApprovalCardOptions,
) {
  const { run, deps } = ctx;
  const id = `platform:${effectId}`;
  if (host.resumeApproval && host.resumeApproval !== id)
    return { result: { error: "The action changed. Request approval again." } };
  const lease = { owner: ctx.workerId, fence: ctx.fence };
  const decision = await deps.prisma.$transaction(async (tx) => {
    await tx.$queryRaw`SELECT id FROM threads WHERE id = ${run.threadId} FOR UPDATE`;
    await assertRunCanWriteHistory(tx, run.id, { lease });
    const interaction = await tx.nativeInteraction.findUnique({
      where: { runId_requestId: { runId: run.id, requestId: id } },
    });
    if (!interaction) {
      if (host.resumeApproval) return;
      const block = buildApprovalAskBlock(effectId, call.name, call.args, ctx.secrets, {
        ...card,
        onceOnly: true,
      });
      if (block.kind !== "ask") return;
      const seq = await recordNativeEvent(
        tx,
        run,
        {
          sequence: 0,
          event: {
            type: "interaction",
            request: {
              id,
              kind: "permission",
              title: block.text,
              detail: block.detail,
              actions: [
                { id: "allow", label: "Allow once" },
                { id: "deny", label: "Deny" },
              ],
            },
          },
        },
        { source: "platform", generation: host.generation, lease },
      );
      return { seq, answer: "pending" };
    }
    if (!host.resumeApproval && interaction.status === "pending") return { answer: "pending" };
    if (
      !host.resumeApproval ||
      interaction.status !== "submitted" ||
      interaction.generation !== host.generation
    )
      return;
    const reply = (await submittedNativeAnswers(tx, run.id, host.generation)).find(
      (a) => a.requestId === id,
    );
    if (!reply) return;
    const { seq } = await updateNativeInteraction(tx, interaction, "delivered");
    if (reply.answer !== "allow")
      await tx.externalEffect.updateMany({
        where: { id: effectId, runId: run.id, status: "intended" },
        data: { status: "denied" },
      });
    return { seq, answer: reply.answer };
  });
  if (decision?.seq !== undefined) await deps.events.notify(run.threadId, decision.seq);
  if (decision?.answer === "pending") host.pendingApproval = id;
  if (decision?.answer !== "allow")
    return { result: { error: host.pendingApproval ? "Approval pending" : "Permission denied" } };
  const prior = await call.claimOrReturn("intended");
  return prior === undefined
    ? { call: { ...call, nextApprovedTool: call.name } }
    : { result: prior };
}
