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
  "only bots with a live native connection can skip the built-in model check",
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
    const other = await system.bot.create({
      data: { spaceId, userId, name: "Built-in", color: "primary" },
    });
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
    expect(await check(botId)).toBe(true);
    expect(await check(botId, other.id)).toBe(false);
    const teammate = { ...actor, userId: "another-user" };
    expect(
      await runAsTenant(teammate, () =>
        botsRunOwnModels({ prisma } as RouterDeps, teammate, [botId]),
      ),
    ).toBe(false);
    await system.executionConnection.update({
      where: { id: connection.id },
      data: { revokedAt: new Date() },
    });
    expect(await check(botId)).toBe(false);
  },
);
