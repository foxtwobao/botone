import { randomUUID } from "node:crypto";
import type { Actor } from "@rakazo/contracts";
import {
  asSystem,
  createDb,
  provisionMessagingIdentity,
  runAsSystem,
  runAsTenant,
} from "@rakazo/db";
import { expect, it } from "vitest";
import type { RouterDeps } from "./router.js";
import { botsRunOwnModels } from "./routes/shared.js";

it.skipIf(process.env.VERIFY_DATABASE !== "1")(
  "a retired cloud agent configuration cannot bypass model authorization",
  async ({ onTestFinished }) => {
    const { prisma, pool } = createDb(process.env.DATABASE_URL!);
    const system = asSystem(prisma);
    onTestFinished(async () => {
      await prisma.$disconnect();
      await pool.end();
    });
    const { spaceId, userId, botId } = await runAsSystem("native execution test", () =>
      provisionMessagingIdentity(prisma, { provider: "test", address: randomUUID() }),
    );
    onTestFinished(async () => {
      await system.messagingIdentity.deleteMany({ where: { userId } });
      await system.organization.delete({ where: { id: spaceId } });
      await system.user.delete({ where: { id: userId } });
    });
    const actor = { spaceId, userId } as Actor;
    const check = (...ids: string[]) =>
      runAsTenant(actor, () => botsRunOwnModels({ prisma } as RouterDeps, actor, ids));
    const bot = await system.bot.findUniqueOrThrow({ where: { id: botId } });
    const connection = await system.executionConnection.create({
      data: {
        spaceId,
        userId,
        computerId: bot.computerId!,
        label: "Computer",
        identity: "fixture",
        secretRef: "fixture",
      },
    });
    await system.botExecution.create({
      data: {
        botId,
        spaceId,
        userId,
        connectionId: connection.id,
        profileId: "test",
        revision: 1,
      },
    });
    expect(await check(botId)).toBe(false);
  },
);
