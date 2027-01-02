import { randomUUID } from "node:crypto";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import {
  createThreadMessageInTransaction,
  provisionMessagingIdentity,
  runAsSystem,
  storedMessageBlocks,
} from "@rakazo/db";
import { expect, it, vi } from "vitest";
import { asSystem } from "./system-db.js";

it.skipIf(process.env.VERIFY_DATABASE !== "1")(
  "uses the built-in runtime despite a saved cloud profile and never replays a dispatched CLI turn",
  async ({ onTestFinished }) => {
    const { createApp } = await import("@rakazo/api/app");
    const dataDir = mkdtempSync(path.join(tmpdir(), "retired-execution-test-"));
    const app = await createApp({
      databaseUrl: process.env.DATABASE_URL!,
      dataDir,
      sandboxProvider: "fake",
      agentRuntime: "scripted",
      wakeupDriver: "memory",
    });
    onTestFinished(async () => {
      await app.stop();
      rmSync(dataDir, { recursive: true, force: true });
    });
    const db = asSystem(app.prisma);
    const { spaceId, userId, botId } = await runAsSystem("previous deployment fixture", () =>
      provisionMessagingIdentity(app.prisma, { provider: "test", address: randomUUID() }),
    );
    const { computerId } = await db.bot.findUniqueOrThrow({ where: { id: botId } });
    const thread = await db.thread.findFirstOrThrow({ where: { botId } });
    const connection = await db.executionConnection.create({
      data: {
        spaceId,
        userId,
        computerId: computerId!,
        label: "Previous",
        identity: "fixture",
        secretRef: "fixture",
      },
    });
    await db.botExecution.create({
      data: {
        spaceId,
        userId,
        botId,
        connectionId: connection.id,
        profileId: "previous",
        revision: 1,
      },
    });
    const data = {
      spaceId,
      userId,
      botId,
      threadId: thread.id,
      status: "queued",
      trigger: "user",
      prompt: "Hello",
    };
    const model = vi.spyOn(app.runtime, "run");
    const fresh = await db.run.create({ data });
    await runAsSystem("new cloud run", () => app.executor.continueRun(fresh.id, "worker"));
    expect(model).toHaveBeenCalledOnce();
    expect((await db.run.findUniqueOrThrow({ where: { id: fresh.id } })).status).toBe("completed");
    const dispatched = await db.run.create({
      data: { ...data, leaseFence: 1, startedAt: new Date() },
    });
    await db.nativeExecution.create({
      data: {
        spaceId,
        userId,
        runId: dispatched.id,
        connectionId: connection.id,
        requestRef: "fixture",
        bindingKey: "previous",
      },
    });
    const message = await db.$transaction((tx) =>
      createThreadMessageInTransaction(tx, {
        threadId: thread.id,
        botId,
        runId: dispatched.id,
        role: "bot",
        blocks: [
          {
            kind: "ask",
            text: "Allow the old action?",
            status: "pending",
            nativeRequestId: "old-action",
            nativeKind: "permission",
            nativeDelivery: "pending",
          },
        ],
      }),
    );
    await db.nativeInteraction.create({
      data: {
        id: randomUUID(),
        spaceId,
        userId,
        runId: dispatched.id,
        requestId: "old-action",
        generation: "previous",
        messageId: message.id,
      },
    });
    await runAsSystem("previous cloud dispatch", () =>
      app.executor.continueRun(dispatched.id, "worker"),
    );
    expect(await db.run.findUniqueOrThrow({ where: { id: dispatched.id } })).toMatchObject({
      status: "failed",
      error: expect.stringContaining("discontinued"),
    });
    expect(model).toHaveBeenCalledOnce();
    const updated = await db.message.findUniqueOrThrow({ where: { id: message.id } });
    expect(storedMessageBlocks(updated)[0]).toMatchObject({
      nativeDelivery: "expired",
      status: "answered",
    });
  },
);
