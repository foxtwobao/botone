import { executionProfilesFor, readyExecutionProfile } from "@rakazo/adapter-kit";
import { executionConnectionClient } from "@rakazo/adapters";
import { ACTIVE_RUN_STATUSES, ClientError } from "@rakazo/core";
import type { ExecutionConnection } from "@rakazo/db";
import { lockRows } from "@rakazo/db";
import { ensureAutomaticExecution } from "../../automatic-execution.js";
import { stopBotExecutionRuns } from "../../execution-stop.js";
import type { RouterContext } from "../context.js";
import { hostExecutionRoutes } from "./host.js";

class ExecutionNotFoundError extends ClientError {
  constructor() {
    super("NOT_FOUND", "Not Found");
  }
}

class ExecutionForbiddenError extends ClientError {
  constructor() {
    super("FORBIDDEN", "Forbidden");
  }
}

class ExecutionInProgressError extends ClientError {
  constructor() {
    super("CONFLICT", "Stop this bot before changing its execution");
  }
}

const owner = (actor: { spaceId: string; userId: string }) => ({
  spaceId: actor.spaceId,
  userId: actor.userId,
});

export function executionRoutes(ctx: RouterContext) {
  const { deps, authed } = ctx;
  const describe = async (connection: ExecutionConnection) =>
    (await executionConnectionClient(deps, connection)).describe();
  const ownedBot = async (actor: { spaceId: string; userId: string }, botId: string) => {
    const bot = await deps.prisma.bot.findFirst({ where: { id: botId, ...owner(actor) } });
    if (!bot) throw new ExecutionNotFoundError();
    return bot;
  };
  return {
    executions: {
      host: hostExecutionRoutes(ctx),
      list: authed.executions.list.handler(async ({ context: { actor }, input }) => {
        const bot = input.botId ? await ownedBot(actor, input.botId) : null;
        const discovery = bot
          ? await ensureAutomaticExecution(deps, actor, bot.computerId)
          : undefined;
        const connections = await deps.prisma.executionConnection.findMany({
          where: {
            ...owner(actor),
            revokedAt: null,
            ...(bot ? { computerId: bot.computerId ?? "" } : {}),
          },
        });
        const views = await Promise.all(
          connections.map(async (connection) => {
            const { id, computerId, label } = connection;
            const base = { id, computerId, label };
            try {
              // Reuse this request's probe only if the active row still has the same binding.
              const description =
                discovery?.id === id &&
                "secretRef" in discovery &&
                discovery.secretRef === connection.secretRef
                  ? discovery.description
                  : await describe(connection);
              const profiles = description
                ? executionProfilesFor(description, connection, actor)
                : undefined;
              return { ...base, online: profiles !== undefined, profiles: profiles ?? [] };
            } catch {
              return { ...base, online: false, profiles: [] };
            }
          }),
        );
        if (discovery && "online" in discovery && !views.some((view) => view.id === discovery.id))
          views.push(discovery);
        return views;
      }),
      revoke: authed.executions.revoke.handler(async ({ context: { actor }, input }) => {
        const changed = await deps.prisma.executionConnection.updateMany({
          where: { id: input.id, ...owner(actor) },
          data: { revokedAt: new Date() },
        });
        if (!changed.count) throw new ExecutionNotFoundError();
        return { ok: true as const };
      }),
      get: authed.executions.get.handler(async ({ context: { actor }, input }) => {
        await ownedBot(actor, input.botId);
        return deps.prisma.botExecution.findUnique({ where: { botId: input.botId } });
      }),
      configure: authed.executions.configure.handler(async ({ context: { actor }, input }) => {
        const initialBot = await ownedBot(actor, input.botId);
        const current = await deps.prisma.botExecution.findUnique({
          where: { botId: input.botId },
        });
        if (
          (!current && !input.configuration) ||
          (current &&
            input.configuration &&
            current.connectionId === input.configuration.connectionId &&
            current.profileId === input.configuration.profileId &&
            current.revision === input.configuration.revision &&
            current.model === input.configuration.model)
        )
          return { ok: true as const };
        let validatedIdentity: string | undefined;
        if (input.configuration) {
          const configuration = input.configuration;
          const connection = await deps.prisma.executionConnection.findFirst({
            where: {
              id: configuration.connectionId,
              ...owner(actor),
              computerId: initialBot.computerId ?? "",
              revokedAt: null,
            },
          });
          if (!connection) throw new ExecutionNotFoundError();
          const description = await describe(connection);
          if (!readyExecutionProfile(description, connection, actor, configuration))
            throw new ExecutionForbiddenError();
          validatedIdentity = connection.identity;
        }
        if (input.stopActiveRuns) await stopBotExecutionRuns(deps, actor, input.botId);
        return deps.prisma.$transaction(
          async (tx) => {
            await lockRows(tx, { bots: input.botId }, { spaceId: actor.spaceId });
            const bot = await tx.bot.findFirst({ where: { id: input.botId, ...owner(actor) } });
            if (!bot) throw new ExecutionNotFoundError();
            // Existing work retains its immutable configuration until its process has stopped.
            if (
              await tx.run.findFirst({
                where: { botId: bot.id, status: { in: [...ACTIVE_RUN_STATUSES] } },
              })
            )
              throw new ExecutionInProgressError();
            if (!input.configuration) {
              await tx.botExecution.deleteMany({ where: { botId: bot.id, ...owner(actor) } });
              return { ok: true as const };
            }
            const configuration = input.configuration;
            const connection = await tx.executionConnection.findFirst({
              where: {
                id: configuration.connectionId,
                ...owner(actor),
                computerId: bot.computerId ?? "",
                revokedAt: null,
              },
            });
            if (!connection || connection.identity !== validatedIdentity)
              throw new ExecutionNotFoundError();
            const data = { ...owner(actor), ...configuration };
            await tx.botExecution.upsert({
              where: { botId: bot.id },
              create: { botId: bot.id, ...data },
              update: data,
            });
            return { ok: true as const };
          },
          { timeout: 20_000 },
        );
      }),
    },
  };
}
