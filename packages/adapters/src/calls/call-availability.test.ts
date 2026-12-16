import type { PrismaClient } from "@rakazo/db";
import { afterEach, describe, expect, it, vi } from "vitest";
import { canReceiveBotCall, peripheralCallToolAccess } from "./call-availability.js";

describe("canReceiveBotCall", () => {
  afterEach(() => vi.unstubAllEnvs());

  it.each([
    { flag: "true", bridge: undefined, available: true },
    { flag: undefined, bridge: "fixture-bridge-secret-for-bot-calls", available: true },
    { flag: "false", bridge: "fixture-bridge-secret-for-bot-calls", available: false },
    { flag: undefined, bridge: " ", available: false },
  ])("checks peripheral delivery when the flag is $flag", async ({ flag, bridge, available }) => {
    vi.stubEnv("PERIPHERAL_CALLS_ENABLED", flag);
    vi.stubEnv("PERIPHERAL_BRIDGE_SECRET", bridge);
    const findFirst = vi.fn().mockResolvedValue(null);
    const prisma = { userVoiceCredential: { findFirst } } as unknown as Pick<
      PrismaClient,
      "userVoiceCredential"
    >;

    await expect(canReceiveBotCall(prisma, "user-1")).resolves.toBe(available);
    expect(findFirst).toHaveBeenCalledTimes(available ? 0 : 1);
  });
});

describe("peripheralCallToolAccess", () => {
  afterEach(() => vi.unstubAllEnvs());

  // The bot's own person in their own app chat, who set up no voice connection.
  const fixture = (externalConversationId: string | null) => ({
    deps: {
      phoneCallsEnabled: true,
      prisma: { userVoiceCredential: { findFirst: vi.fn().mockResolvedValue(null) } },
    } as unknown as Parameters<typeof peripheralCallToolAccess>[0],
    run: { userId: "owner-1", spaceId: "space-1", trigger: "message" },
    parts: {
      records: {
        bot: { userId: "owner-1" },
        conversationThread: { groupId: null, externalConversationId },
        nonOwnerChatRun: false,
        privateMemberUserId: null,
      },
      capabilities: { ownerStartedRun: true, voiceCall: false },
    },
  });

  it.each([
    { flag: "false", externalConversationId: null, enabled: false },
    { flag: "true", externalConversationId: null, enabled: true },
    { flag: "true", externalConversationId: "conversation-1", enabled: false },
  ])(
    "offers calls with the bridge flag $flag in a chat whose conversation is $externalConversationId",
    async ({ flag, externalConversationId, enabled }) => {
      vi.stubEnv("PERIPHERAL_CALLS_ENABLED", flag);
      const { deps, run, parts } = fixture(externalConversationId);

      const access = await peripheralCallToolAccess(deps, run, parts);

      expect(access.phoneCallsEnabled).toBe(enabled);
      expect(access.placeCallsEnabled).toBe(false);
    },
  );
});
