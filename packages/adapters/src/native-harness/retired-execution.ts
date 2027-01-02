import { lockRows } from "@rakazo/db";
import type { RunHold } from "../runs/lifecycle/run-attempt.js";
import { failRunBeforeTurn } from "../runs/lifecycle/run-lifecycle.js";
import { expireNativeInteractions } from "./answers.js";

// compat-shim(after v0.50.0) Only unfinished dispatches from the previous worker reach this path.
export async function failRetiredExecution({ deps, run, attempt, workerId, fence }: RunHold) {
  const events = await deps.prisma.$transaction(async (tx) => {
    await lockRows(tx, { threads: run.threadId, runs: run.id });
    const current = await tx.run.findFirst({
      where: { id: run.id, status: "running", leaseOwner: workerId, leaseFence: fence },
      select: { bot: { select: { name: true } } },
    });
    if (!current) return;
    return { bot: current.bot, updates: await expireNativeInteractions(tx, [run.id]) };
  });
  if (!events) return;
  for (const event of events.updates) await deps.events.notify(run.threadId, event.seq);
  await failRunBeforeTurn(
    deps,
    run,
    events.bot.name,
    { attemptId: attempt.id, workerId, fence },
    "This cloud execution was discontinued. Check any previous changes before starting a new task.",
  );
}
