import { t } from "@lingui/core/macro";
import type { HostStart, ThreadMessage } from "@rakazo/contracts";
import type { prepareSendReply, resolveComposerSendPlan } from "@rakazo/core";
import { newClientId } from "@rakazo/core";
import { desktopBridge } from "./platform/desktop";
import type { RpcClient } from "./query/rpc";

type ChatTarget = {
  botId?: string;
  groupId?: string;
  spaceId: string | null;
  expectedThreadId?: string;
  sideThreadId?: string;
};

type ComposerContent = Pick<ReturnType<typeof prepareSendReply>, "reply" | "sentQuotes"> & {
  plan: ReturnType<typeof resolveComposerSendPlan>;
  attachments: readonly unknown[];
  pointPicks: { picks: boolean } | null;
};

function selectedDevice(input: ChatTarget) {
  const bridge = desktopBridge()?.harness;
  if (!bridge || !input.botId || input.groupId) return null;
  if (!input.spaceId) throw new Error("Local agent unavailable");
  const scope = { botId: input.botId, spaceId: input.spaceId };
  return bridge.selection(scope).then((selected) => (selected ? { bridge, scope } : null));
}

export async function retryChat(
  rpc: RpcClient,
  spaceId: string | null,
  input: Parameters<RpcClient["threads"]["retry"]>[0],
) {
  const selection = selectedDevice({ ...input, spaceId });
  if (selection && (await selection))
    throw new Error(t`Send the message again on this device or switch to Built-in to retry.`);
  return rpc.threads.retry(input);
}

/** Resolve the device's choice before uploading. A failed local send never falls through to a server run. */
export function selectedHostSend(input: ChatTarget, content: ComposerContent | "text") {
  const selection = selectedDevice(input);
  if (!selection) return null;
  return selection.then((selected) => {
    if (!selected) return null;
    const { bridge, scope } = selected;
    if (
      content !== "text" &&
      (content.attachments.length ||
        content.pointPicks ||
        content.plan.shouldRunRoutines ||
        content.reply.replyToMessageId ||
        content.sentQuotes.length ||
        content.plan.mentionPayload.length)
    )
      throw new Error(
        t`This device accepts text messages. Switch to Built-in for attachments, replies and routines.`,
      );
    const { expectedThreadId, sideThreadId } = input;
    if (!expectedThreadId || (sideThreadId && sideThreadId !== expectedThreadId))
      throw new Error(t`This chat changed. Open it again to send.`);
    return (text: string, clientNonce: string) =>
      bridge.send({ ...scope, expectedThreadId, sideThreadId, text, clientNonce });
  });
}

export async function sendSideChatQuestion(
  rpc: RpcClient,
  spaceId: string | null,
  input: Required<HostStart["chat"]> & { text: string; clientNonce?: string },
) {
  const local = await selectedHostSend({ ...input, spaceId }, "text");
  if (local) await local(input.text, input.clientNonce ?? newClientId());
  else await rpc.threads.send(input);
}

export async function answerBotChat(
  rpc: RpcClient,
  message: Pick<ThreadMessage, "blocks">,
  input: Parameters<RpcClient["threads"]["answer"]>[0],
) {
  const { answer, runId, messageId } = input;
  if (message.blocks.some((block) => block.kind === "ask" && block.nativeRequestId)) {
    if (
      typeof answer === "string" &&
      runId &&
      (await desktopBridge()?.harness?.answer({ runId, messageId, answer }))
    )
      return;
    throw new Error(t`Reply on the desktop that started this task.`);
  }
  await rpc.threads.answer(input);
}

export async function stopBotChat(
  rpc: RpcClient,
  spaceId: string | null,
  chat: { botId: string; sideThreadId?: string; expectedThreadId?: string },
) {
  const { botId, expectedThreadId } = chat;
  try {
    if (spaceId && expectedThreadId)
      await desktopBridge()?.harness?.stop({ botId, spaceId, expectedThreadId });
  } finally {
    // Older desktop bridges reject scoped stops. The server can still stop this chat.
    await rpc.threads.stop(chat);
  }
}
