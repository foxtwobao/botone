import type { PrismaClient } from "@rakazo/db";
import { phoneCallToolAccess } from "../phone-calls/phone-call-tool-access.js";

function peripheralCallsEnabled() {
  const source = process.env;
  const enabled = source.PERIPHERAL_CALLS_ENABLED;
  // A separate worker can opt in without carrying the bridge's API credential.
  return (
    enabled === "true" ||
    (enabled === undefined && Boolean(source.PERIPHERAL_BRIDGE_SECRET?.trim()))
  );
}

/** A deployment can deliver calls through its peripheral bridge or a user's voice connection. */
export async function canReceiveBotCall(
  prisma: Pick<PrismaClient, "userVoiceCredential">,
  userId: string,
): Promise<boolean> {
  if (peripheralCallsEnabled()) return true;
  return Boolean(
    await prisma.userVoiceCredential.findFirst({
      where: { userId },
      select: { id: true },
    }),
  );
}

/**
 * The call tools a run is offered, with the deployment's peripheral bridge included: a call
 * rings the bot's own person in their own app chat, and the bridge can receive one even when
 * the person set up no voice connection of their own.
 */
export async function peripheralCallToolAccess(
  deps: Parameters<typeof phoneCallToolAccess>[0],
  run: Parameters<typeof phoneCallToolAccess>[1],
  parts: Parameters<typeof phoneCallToolAccess>[2],
): Promise<Awaited<ReturnType<typeof phoneCallToolAccess>>> {
  const access = await phoneCallToolAccess(deps, run, parts);
  const { bot, conversationThread } = parts.records;
  const bridged =
    access.phoneCallsEnabled ||
    (Boolean(deps.phoneCallsEnabled) &&
      run.userId === bot.userId &&
      !conversationThread.externalConversationId &&
      peripheralCallsEnabled());
  return { ...access, phoneCallsEnabled: bridged };
}
