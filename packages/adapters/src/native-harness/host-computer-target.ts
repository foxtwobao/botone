import type { Actor } from "@rakazo/contracts";
import type { Prisma } from "@rakazo/db";
import { computerScopeKey } from "@rakazo/db";
import { sandboxKindsWhere } from "../computers/sandbox/sandbox-kind-capabilities.js";

const remoteKinds = sandboxKindsWhere((kind) => !kind.runsOnUserMachine && !kind.unavailable);

/** The desktop grant names the bot's linked computer, never a member's private copy. */
export function hostComputerTarget(
  db: Pick<Prisma.TransactionClient, "computer">,
  actor: Actor,
  botId: string,
  threadId: string,
  computerId: string,
) {
  const { spaceId, userId } = actor;
  return db.computer.findFirst({
    where: {
      id: computerId,
      spaceId,
      kind: { in: remoteKinds },
      bots: {
        some: {
          id: botId,
          userId,
          spaceId,
          archivedAt: null,
          computerSwitching: false,
          conversationMode: "shared",
          thread: { id: threadId, spaceId, memberUserId: null },
        },
      },
      OR: [
        // The Space owner may differ from the creator of a bot on the Team Computer.
        { scope: "team" },
        {
          scope: "dedicated",
          userId,
          scopeKey: computerScopeKey({ mode: "dedicated", spaceId, userId, botId }),
        },
      ],
    },
    select: { id: true, scope: true, homeKey: true, kind: true, providerRef: true },
  });
}
