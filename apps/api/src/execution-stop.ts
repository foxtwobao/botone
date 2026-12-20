import { stopNativeThreadRuns } from "@rakazo/adapters";
import type { Actor } from "@rakazo/contracts";
import { ACTIVE_RUN_STATUSES } from "@rakazo/core";
import type { RouterDeps } from "./router.js";
import { stopThreadRuns } from "./threads/thread-stop.js";

/** The authorized thread must stop its remote processes before publishing cancellation. */
export async function stopThreadExecutionRuns(
  deps: Pick<RouterDeps, "prisma" | "secrets" | "events" | "sandbox">,
  actor: Actor,
  target: Parameters<typeof stopThreadRuns>[2],
) {
  await stopNativeThreadRuns(
    deps,
    actor.spaceId,
    target.threadId,
    "onlyBot" in target ? target.botId : undefined,
  );
  await stopThreadRuns(deps, actor, target);
}

/** The route has authorized the bot owner and validated the destination before stopping work. */
export async function stopBotExecutionRuns(deps: RouterDeps, actor: Actor, botId: string) {
  const threads = await deps.prisma.run.findMany({
    where: { spaceId: actor.spaceId, botId, status: { in: [...ACTIVE_RUN_STATUSES] } },
    distinct: ["threadId"],
    select: { threadId: true },
  });
  await Promise.all(
    threads.map(({ threadId }) =>
      stopThreadExecutionRuns(deps, actor, { kind: "bot", botId, threadId, onlyBot: true }),
    ),
  );
}
