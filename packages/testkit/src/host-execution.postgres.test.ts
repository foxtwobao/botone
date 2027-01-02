import { randomUUID } from "node:crypto";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { runJobKey } from "@rakazo/adapter-kit";
import type { createApp } from "@rakazo/api/app";
import type { HostFrame, HostStart, RunActivityRow, ThreadSnapshot } from "@rakazo/contracts";
import { computerUsingRuns, REDACTED_MARKER } from "@rakazo/core";
import { deferred } from "@rakazo/core/test-async";
import { createPool, createThreadMessageInTransaction, runAsSystem, runAsTenant } from "@rakazo/db";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { discardBotIntroFromCreate } from "./discard-bot-intro.js";
import { asSystem } from "./system-db.js";

const integration = process.env.VERIFY_DATABASE === "1" ? describe : describe.skip;
integration("desktop-originated runs through the authenticated API", () => {
  let app: Awaited<ReturnType<typeof createApp>>;
  let db: Awaited<ReturnType<typeof createApp>>["prisma"];
  let cookie: string;
  let actor: { spaceId: string; userId: string };
  let botId: string;
  let mainThreadId: string;
  const protectedText = "fixture-host-output";
  const email = "host-agent@rakazo.test";
  const root = mkdtempSync(path.join(tmpdir(), "host-product-fixture-"));
  beforeAll(async () => {
    const { createApp } = await import("@rakazo/api/app");
    app = await createApp({
      databaseUrl: process.env.DATABASE_URL!,
      dataDir: path.join(root, "app"),
      sandboxProvider: "fake",
      agentRuntime: "scripted",
      wakeupDriver: "memory",
      deploymentModelConfigured: false,
      deploymentModelKey: protectedText,
    });
    db = asSystem(app.prisma);
    const response = await app.app.request("/api/auth/sign-up/email", {
      method: "POST",
      headers: { "content-type": "application/json", origin: "http://127.0.0.1:5173" },
      body: JSON.stringify({ email, password: "test-password-12", name: "Host agent fixture" }),
    });
    expect(response.status).toBeLessThan(400);
    cookie = `better-auth.session_token=${response.headers.get("set-cookie")!.match(/better-auth\.session_token=([^;]+)/)![1]}`;
    const me = await rpc<{ spaceId: string; userId: string }>("me");
    actor = { spaceId: me.spaceId, userId: me.userId };
    await db.user.update({ where: { id: actor.userId }, data: { emailVerified: true } });
    botId = (
      await rpc<{ id: string }>("bots/create", {
        name: "Host fixture",
        title: "",
        description: "",
        instructions: "Fixture instructions",
        notifyOnFinish: false,
      })
    ).id;
    mainThreadId = (await rpc<ThreadSnapshot>("threads/get", { botId })).threadId;
  });
  // Vitest undoes spies before each test, so the guard is set again before each one.
  beforeEach(() => {
    vi.spyOn(app.runtime, "run").mockImplementation(() => {
      throw new Error("Desktop work must never reach the server model");
    });
  });
  afterAll(async () => {
    await app?.stop();
    rmSync(root, { recursive: true, force: true });
  });

  async function response(procedure: string, input: unknown = {}, session = cookie) {
    return app.app.request(`/rpc/${procedure}`, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        origin: "http://127.0.0.1:5173",
        cookie: session,
      },
      body: JSON.stringify({ json: input }),
    });
  }
  async function rpc<T = unknown>(procedure: string, input: unknown = {}): Promise<T> {
    const result = await response(procedure, input);
    const body = (await result.json()) as { json: T };
    expect(result.status, JSON.stringify(body)).toBe(200);
    return discardBotIntroFromCreate(app, cookie, procedure, body.json);
  }
  function request(overrides: Partial<HostStart> = {}): HostStart {
    return {
      chat: { botId, expectedThreadId: mainThreadId },
      text: "Run on my device",
      clientNonce: randomUUID(),
      token: randomUUID(),
      installationId: "fixture-installation",
      profileId: "fixture-profile",
      revision: 1,
      engineVersion: "fixture-version",
      target: "workspace",
      ...overrides,
    };
  }
  type Grant = {
    runId: string;
    taskId: string;
    threadId: string;
    seq: number;
    token: string;
    generation: string;
    stopped: boolean;
    parent?: { threadId: string; cursor: number };
    session?: { id: string; engineVersion: string };
    context: { role: string; content: string }[];
  };
  async function start(input = request()) {
    return rpc<Grant>("executions/host/start", input);
  }
  async function sync(grant: Grant, frames: HostFrame[]) {
    return rpc<{
      after: number;
      stopped: boolean;
      answers: { requestId: string; answer: string }[];
    }>("executions/host/sync", { runId: grant.runId, token: grant.token, frames });
  }

  it("prevents new grants and further device tool calls when the Space locks its model", async () => {
    const spaceId = actor.spaceId;
    const grant = await start(request({ platformTools: true }));
    await db.spacePolicy.create({
      data: { spaceId, modelProvider: "fixture-provider", modelId: "locked-model" },
    });
    try {
      expect(
        (
          await response("executions/host/tool", {
            runId: grant.runId,
            token: grant.token,
            id: "locked",
            call: { name: "find_tool", input: {} },
          })
        ).status,
      ).toBe(403);
      for (const model of [undefined, "another-model", "locked-model"]) {
        const input = request({ model, profileId: "fixture-provider" });
        expect((await response("executions/host/start", input)).status).toBe(403);
        expect(await db.message.count({ where: { clientNonce: input.clientNonce } })).toBe(0);
      }
    } finally {
      await db.spacePolicy.delete({ where: { spaceId } });
      await sync(grant, [{ sequence: 1, event: { type: "cancelled" } }]);
    }
  });

  it("starts immediately, records one message for a retry, and keeps an atomic delayed backup", async () => {
    const input = request();
    const grant = await start(input);
    expect(
      (
        await response("executions/host/tool", {
          runId: grant.runId,
          token: grant.token,
          id: "legacy",
          call: { name: "find_tool", input: {} },
        })
      ).status,
    ).toBe(403);
    expect(await start(input)).toMatchObject(grant);
    expect(await db.run.findUniqueOrThrow({ where: { id: grant.runId } })).toMatchObject({
      status: "running",
      trigger: "user",
    });
    expect(
      await db.message.count({
        where: { threadId: grant.threadId, clientNonce: input.clientNonce },
      }),
    ).toBe(1);
    expect(await db.run.count({ where: { id: grant.runId, ...computerUsingRuns() } })).toBe(0);
    const key = runJobKey(grant.runId);
    const backup = await db.$queryRaw<
      { run_at: Date }[]
    >`SELECT run_at FROM graphile_worker.jobs WHERE key = ${key}`;
    expect(backup).toHaveLength(1);
    expect(backup[0]!.run_at.getTime()).toBeGreaterThan(Date.now() + 60_000);
    expect(
      (await response("executions/host/start", { ...input, text: "Different message" })).status,
    ).toBe(409);
    await runAsSystem("host worker test", () =>
      app.executor.continueRun(grant.runId, "fixture-worker"),
    );
    expect(app.runtime.run).not.toHaveBeenCalled();
    await sync(grant, [{ sequence: 1, event: { type: "cancelled" } }]);
  });

  it("puts the stored message sequence on the live echo of a desktop send", async () => {
    const grant = await start();
    try {
      const event = await db.event.findFirstOrThrow({
        where: { runId: grant.runId, type: "thread.message.created" },
      });
      expect(event.payload).toMatchObject({ role: "user", seq: grant.seq });
    } finally {
      await sync(grant, [{ sequence: 1, event: { type: "cancelled" } }]);
    }
  });

  it.each(["workspace", "computer"] as const)(
    "uses platform tools with a %s grant and keeps shared edits gated",
    async (target) => {
      const grant = await start(request({ target, platformTools: true }));
      const proof = { runId: grant.runId, token: grant.token };
      const tool = async (
        id: string,
        name: string,
        input: Record<string, unknown>,
        resumeApproval?: string,
      ) => {
        const reply = await rpc<{ result: string; pendingApproval?: string }>(
          "executions/host/tool",
          { ...proof, id, call: { name, input, resumeApproval } },
        );
        return { ...JSON.parse(reply.result), pendingApproval: reply.pendingApproval };
      };
      const save = (id: string, args: Record<string, unknown>, approval?: string) =>
        tool(id, "use_tool", { name: "save_page", arguments: args }, approval);
      try {
        expect(
          (
            await response("executions/host/tool", {
              ...proof,
              id: "invalid",
              token: randomUUID(),
              call: { name: "find_tool", input: {} },
            })
          ).status,
        ).toBe(403);
        expect(await tool("find", "find_tool", { names: ["save_page", "shell"] })).toMatchObject({
          tools: [expect.objectContaining({ name: "save_page" })],
          unknown: ["shell"],
        });
        expect(await tool("invalid", "use_tool", { name: "shell", arguments: {} })).toHaveProperty(
          "error",
        );
        expect(await save("help", { help: true })).toHaveProperty("guide");
        const source =
          'const App = () => <Page title="Plan"><Text>Hello</Text></Page>; export default App;';
        const args = { title: "Plan", source };
        const { pageId } = await save("first", args);
        expect(pageId).toBeTruthy();
        expect(await save("first", args)).toMatchObject({ pageId, version: 1 });
        const messages = await db.message.findMany({ where: { runId: grant.runId } });
        expect(messages.flatMap((m) => m.blocks)).toContainEqual(
          expect.objectContaining({ kind: "page", pageId }),
        );
        await db.page.update({ where: { id: pageId }, data: { visibility: "link" } });
        const edit = { pageId, source: source.replace("Hello", "Updated") };
        const { pendingApproval } = await save("edit", edit);
        expect(pendingApproval).toBeTruthy();
        const permission = await db.nativeInteraction.findUniqueOrThrow({
          where: { runId_requestId: { runId: grant.runId, requestId: pendingApproval } },
        });
        expect(
          (
            await response("executions/host/sync", {
              ...proof,
              frames: [
                {
                  sequence: 1,
                  event: { type: "interaction_closed", id: pendingApproval, status: "delivered" },
                },
              ],
            })
          ).status,
        ).toBe(403);
        expect(await save("edit", edit, pendingApproval)).toHaveProperty("error");
        expect((await db.page.findUniqueOrThrow({ where: { id: pageId } })).currentVersion).toBe(1);
        const answer = target === "workspace" ? "allow" : "deny";
        expect(
          await rpc("executions/host/answer", {
            ...proof,
            messageId: permission.messageId,
            answer,
          }),
        ).toEqual({ ok: true });
        expect((await sync(grant, [])).answers).toContainEqual({
          requestId: pendingApproval,
          answer,
        });
        expect(
          await save(
            "edit",
            { ...edit, source: source.replace("Hello", "Other") },
            pendingApproval,
          ),
        ).toHaveProperty("error");
        const result = await save("edit", edit, pendingApproval);
        if (answer === "allow") expect(result).toMatchObject({ pageId, version: 2 });
        else expect(result).toHaveProperty("error");
        expect((await db.page.findUniqueOrThrow({ where: { id: pageId } })).currentVersion).toBe(
          answer === "allow" ? 2 : 1,
        );
        expect((await sync(grant, [])).answers).toEqual([]);
        await db.bot.update({
          where: { id: botId },
          data: { disabledBuiltinTools: ["save_page"] },
        });
        expect(await save("blocked", args)).toHaveProperty("error");
        expect(await db.event.count({ where: { runId: grant.runId, type: "run.started" } })).toBe(
          1,
        );
      } finally {
        await db.bot.update({ where: { id: botId }, data: { disabledBuiltinTools: [] } });
        await sync(grant, [{ sequence: 1, event: { type: "completed" } }]);
      }
    },
  );

  it("loads chat history after a desktop run fails", async () => {
    const input = request();
    const grant = await start(input);
    await sync(grant, [{ sequence: 1, event: { type: "failed", code: "fixture-failure" } }]);

    const snapshot = await rpc<ThreadSnapshot>("threads/get", { botId });
    expect(snapshot.messages).toContainEqual(
      expect.objectContaining({ seq: grant.seq, role: "user", runId: grant.runId }),
    );
    expect(snapshot.run).toMatchObject({ id: grant.runId, status: "failed", trigger: "user" });
  });

  it("backfills only legacy host runs and keeps their computer scope", async () => {
    const sql = readFileSync(
      new URL(
        "../../db/prisma/migrations/20270101000500_host_run_origin/migration.sql",
        import.meta.url,
      ),
      "utf8",
    );
    const pool = createPool(process.env.DATABASE_MIGRATION_URL!);
    const client = await pool.connect();
    try {
      await client.query(`
        CREATE TEMP TABLE runs (id TEXT PRIMARY KEY, trigger TEXT NOT NULL);
        CREATE TEMP TABLE host_executions ("runId" TEXT PRIMARY KEY, "targetComputerId" TEXT);
        INSERT INTO runs VALUES ('guest', 'host'), ('routine', 'routine'), ('workspace', 'host');
        INSERT INTO host_executions VALUES ('guest', 'fixture-computer'), ('workspace', NULL);
      `);
      await client.query(sql);
      const { rows } = await client.query("SELECT * FROM pg_temp.runs ORDER BY id");
      expect(rows).toEqual([
        { id: "guest", trigger: "user", runsInLocalWorkspace: false },
        { id: "routine", trigger: "routine", runsInLocalWorkspace: false },
        { id: "workspace", trigger: "user", runsInLocalWorkspace: true },
      ]);
    } finally {
      client.release();
      await pool.end();
    }
  });

  it("does not reserve a shared server computer for another member's local workspace", async () => {
    const grant = await start();
    try {
      await runAsTenant({ ...actor, userId: "another-fixture-user" }, async () => {
        expect(await app.prisma.run.count({ where: { id: grant.runId } })).toBe(1);
        expect(
          await app.prisma.run.count({ where: { id: grant.runId, ...computerUsingRuns() } }),
        ).toBe(0);
      });
    } finally {
      await sync(grant, [{ sequence: 1, event: { type: "cancelled" } }]);
    }
  });

  it("lists a desktop run as user-initiated activity", async () => {
    const grant = await start();
    try {
      const activity = await rpc<{ runs: RunActivityRow[] }>("runs/list", { filter: "active" });
      expect(activity.runs).toContainEqual(
        expect.objectContaining({ runId: grant.runId, trigger: "user" }),
      );
    } finally {
      await sync(grant, [{ sequence: 1, event: { type: "cancelled" } }]);
    }
  });

  it("replays only unacknowledged events and requires this desktop's proof for an approval", async () => {
    const input = request();
    const grant = await start(input);
    const frames: HostFrame[] = [
      {
        sequence: 1,
        event: {
          type: "session",
          session: { id: "fixture-session", engineVersion: input.engineVersion },
        },
      },
      { sequence: 2, event: { type: "text", text: "Hello from the native agent" } },
      {
        sequence: 3,
        event: {
          type: "interaction",
          request: {
            id: "fixture-permission",
            kind: "permission",
            title: "Write a file?",
            actions: [
              { id: "allow", label: "Allow once" },
              { id: "deny", label: "Deny" },
            ],
          },
        },
      },
    ];
    expect(await sync(grant, frames)).toMatchObject({ after: 3, stopped: false });
    expect(await sync(grant, frames)).toMatchObject({ after: 3, stopped: false });
    const ask = await db.nativeInteraction.findFirstOrThrow({ where: { runId: grant.runId } });
    const webAnswer = await response("threads/answer", {
      botId,
      runId: grant.runId,
      messageId: ask.messageId,
      answer: "allow",
    });
    expect(webAnswer.status).toBe(409);
    expect(await webAnswer.text()).toContain("Reply on the desktop that started this task.");
    expect((await db.nativeInteraction.findUniqueOrThrow({ where: { id: ask.id } })).status).toBe(
      "pending",
    );
    expect(
      (
        await response("executions/host/answer", {
          runId: grant.runId,
          token: "wrong-proof-wrong-proof-wrong-proof",
          messageId: ask.messageId,
          answer: "allow",
        })
      ).status,
    ).toBe(403);
    expect(
      await rpc("executions/host/answer", {
        runId: grant.runId,
        token: grant.token,
        messageId: ask.messageId,
        answer: "deny",
      }),
    ).toEqual({ ok: true });
    expect((await sync(grant, [])).answers).toEqual([
      { requestId: "fixture-permission", answer: "deny" },
    ]);
    const terminal: HostFrame[] = [
      {
        sequence: 4,
        event: { type: "interaction_closed", id: "fixture-permission", status: "delivered" },
      },
      { sequence: 5, event: { type: "completed" } },
    ];
    expect(await sync(grant, terminal)).toMatchObject({ after: 5, stopped: true });
    await sync(grant, terminal);
    const messages = await db.message.findMany({ where: { runId: grant.runId, role: "bot" } });
    expect(
      messages.filter((m) => JSON.stringify(m.blocks).includes("Hello from the native agent")),
    ).toHaveLength(1);
    expect((await db.run.findUniqueOrThrow({ where: { id: grant.runId } })).status).toBe(
      "completed",
    );
    const next = await start();
    expect(next.session).toEqual({ id: "fixture-session", engineVersion: input.engineVersion });
    await sync(next, [{ sequence: 1, event: { type: "cancelled" } }]);
  });

  it("merges text and redacts across sync, approval, replay and cancellation", async () => {
    const grant = await start();
    const head = "Visible text ".repeat(12);
    const first: HostFrame[] = [
      { sequence: 1, event: { type: "text", text: head } },
      { sequence: 2, event: { type: "text", text: head } },
      { sequence: 3, event: { type: "text", text: protectedText.slice(0, 8) } },
      {
        sequence: 4,
        event: {
          type: "interaction",
          request: {
            id: "ask-fixture",
            kind: "permission",
            title: `Read ${protectedText}`,
            detail: grant.token,
            actions: [{ id: "deny", label: `Deny ${protectedText}` }],
          },
        },
      },
    ];
    expect((await sync(grant, first)).after).toBe(4);
    expect((await sync(grant, first)).after).toBe(4);
    const where = { runId: grant.runId };
    const saved = await db.hostExecution.findUniqueOrThrow({ where });
    expect(saved.outputState).toBeTruthy();
    expect(JSON.stringify([saved.outputState, saved.resultText])).not.toContain(
      protectedText.slice(0, 8),
    );
    const card = await db.message.findFirstOrThrow({ where: { ...where, role: "bot" } });
    expect(card.blocks).toMatchObject([
      {
        kind: "ask",
        text: `Read ${REDACTED_MARKER}`,
        detail: REDACTED_MARKER,
        actions: [{ id: "deny", label: `Deny ${REDACTED_MARKER}` }],
      },
    ]);
    const next: HostFrame[] = [
      { sequence: 5, event: { type: "text", text: protectedText.slice(8) } },
      { sequence: 6, event: { type: "text", text: head + grant.token.slice(0, 12) } },
    ];
    expect((await sync(grant, next)).after).toBe(6);
    const progress = await db.event.findMany({
      where: { ...where, type: "thread.progress" },
      orderBy: { seq: "asc" },
    });
    expect(progress.map((row) => row.payload)).toMatchObject([
      { streaming: true, text: expect.stringContaining(head) },
      { streaming: true, delta: expect.stringContaining(REDACTED_MARKER) },
    ]);
    expect(JSON.stringify(progress)).not.toContain(protectedText.slice(0, 8));
    const last: HostFrame[] = [
      ...next,
      { sequence: 7, event: { type: "text", text: `${grant.token.slice(12)} end` } },
      { sequence: 8, event: { type: "cancelled" } },
    ];
    expect(await sync(grant, last)).toMatchObject({ stopped: true, after: 8 });
    await sync(grant, last);
    const text = `${head.repeat(2)}${REDACTED_MARKER}${head}${REDACTED_MARKER} end`;
    expect(await db.hostExecution.findUniqueOrThrow({ where })).toMatchObject({
      resultText: text,
      outputState: null,
    });
    const replies = await db.message.findMany({
      where: { ...where, role: "bot", id: { not: card.id } },
    });
    expect(replies.map((row) => row.blocks)).toEqual([[{ kind: "text", text }]]);
  });

  it("rejects gaps, different sessions and other tenant reads", async () => {
    const grant = await start();
    expect(
      (
        await response("executions/host/sync", {
          ...grant,
          frames: [{ sequence: 2, event: { type: "text", text: "gap" } }],
        })
      ).status,
    ).toBe(409);
    expect(
      (await db.hostExecution.findUniqueOrThrow({ where: { runId: grant.runId } })).lastSequence,
    ).toBe(0);
    expect(
      await runAsTenant({ ...actor, userId: "another-fixture-user" }, () =>
        app.prisma.hostExecution.findUnique({ where: { runId: grant.runId } }),
      ),
    ).toBe(null);
    const login = await app.app.request("/api/auth/sign-in/email", {
      method: "POST",
      headers: { "content-type": "application/json", origin: "http://127.0.0.1:5173" },
      body: JSON.stringify({ email, password: "test-password-12" }),
    });
    const otherCookie = `better-auth.session_token=${login.headers.get("set-cookie")!.match(/better-auth\.session_token=([^;]+)/)![1]}`;
    expect(
      (
        await response(
          "executions/host/sync",
          { runId: grant.runId, token: grant.token, frames: [] },
          otherCookie,
        )
      ).status,
    ).toBe(403);
    await sync(grant, [{ sequence: 1, event: { type: "cancelled" } }]);
  });

  it("expires disconnected work without invoking any model or replaying its prompt", async () => {
    const value = "fixture-device-variable";
    await rpc("vault/put", {
      destination: { origin: "", auth: { type: "command" } },
      title: "Device variable",
      value,
    });
    const grant = await start();
    await sync(grant, [{ sequence: 1, event: { type: "text", text: `Before ${value}` } }]);
    await db.run.update({ where: { id: grant.runId }, data: { leaseExpiresAt: new Date(0) } });
    await runAsSystem("expire a host test run", () =>
      app.executor.continueRun(grant.runId, "fixture-worker"),
    );
    expect((await db.run.findUniqueOrThrow({ where: { id: grant.runId } })).status).toBe("failed");
    expect(app.runtime.run).not.toHaveBeenCalled();
    expect((await sync(grant, [])).stopped).toBe(true);
    const where = { runId: grant.runId };
    const text = `Before ${REDACTED_MARKER}`;
    expect(await db.hostExecution.findUniqueOrThrow({ where })).toMatchObject({
      outputState: null,
      resultText: text,
    });
    const replies = await db.message.findMany({ where: { ...where, role: "bot" } });
    expect(replies.map((row) => row.blocks)).toEqual([[{ kind: "text", text }]]);
  });

  it("binds a dedicated computer to its bot and rechecks ownership after provisioning", async () => {
    const bot = await rpc<{ id: string }>("bots/create", {
      name: "Dedicated fixture",
      computerMode: "dedicated",
    });
    const { threadId } = await rpc<ThreadSnapshot>("threads/get", { botId: bot.id });
    const computer = await db.computer.findFirstOrThrow({
      where: { bots: { some: { id: bot.id } } },
    });
    const where = { id: computer.id };
    const input = request({
      target: "computer",
      chat: { botId: bot.id, expectedThreadId: threadId },
    });
    await db.computer.update({ where, data: { scopeKey: `bot:${randomUUID()}` } });
    expect((await response("executions/host/start", input)).status).toBe(409);
    await db.computer.update({ where, data: { scopeKey: computer.scopeKey } });
    const grant = await start(input);
    const lease = { runId: grant.runId, computerId: computer.id, expiresAt: { gt: new Date() } };
    const write = vi.spyOn(app.sandbox, "writeFile");
    const call = {
      runId: grant.runId,
      token: grant.token,
      id: "dedicated-write",
      call: { name: "computer_write_file", input: { path: "note.txt", text: "fixture" } },
    };
    try {
      expect(await rpc("executions/host/tool", call)).toEqual({ result: '{"written":true}' });
      expect(write.mock.calls.at(-1)?.[1].path).toBe("note.txt");
      expect(await db.computerExecutionLease.count({ where: lease })).toBe(1);
      write.mockClear();
      vi.spyOn(app.sandbox, "prepare").mockImplementationOnce(async () => {
        await db.computer.update({ where, data: { userId: randomUUID() } });
      });
      expect((await response("executions/host/tool", { ...call, id: "reassigned" })).status).toBe(
        403,
      );
      // A replay must not return a grant or a cached result after loss of access either.
      expect((await response("executions/host/start", input)).status).toBe(409);
      expect((await response("executions/host/tool", call)).status).toBe(403);
      expect(write).not.toHaveBeenCalled();
    } finally {
      await db.computer.update({ where, data: { userId: computer.userId } });
      await sync(grant, [{ sequence: 1, event: { type: "completed" } }]);
    }
    expect(await db.computerExecutionLease.count({ where: lease })).toBe(0);
  });

  it.each(["discovery", "execution"])("honors Stop during remote command %s", async (stage) => {
    const grant = await start(request({ target: "computer" }));
    const entered = deferred<AbortSignal>();
    const release = deferred();
    const environment = app.sandbox.environment;
    app.sandbox.environment = async (ref, context) => {
      if (stage === "discovery" && context.runId === grant.runId) {
        entered.resolve(context.signal);
        await release.promise;
      }
      return environment?.(ref, context);
    };
    const execute = app.sandbox.execute.bind(app.sandbox);
    let dispatches = 0;
    const command = vi
      .spyOn(app.sandbox, "execute")
      .mockImplementation(async function* (ref, request, context) {
        if (!request.argv.some((arg) => arg.includes("fixture-command"))) {
          yield* execute(ref, request, context);
          return;
        }
        dispatches++;
        entered.resolve(context.signal);
        await release.promise;
        yield { type: "exit", code: 0 };
      });
    const tool = response("executions/host/tool", {
      runId: grant.runId,
      token: grant.token,
      id: "stopped-command",
      call: { name: "computer_execute", input: { argv: ["echo", "fixture-command"] } },
    });
    try {
      const signal = await Promise.race([
        entered.promise,
        tool.then((res) => {
          throw new Error(`Command returned early (${res.status})`);
        }),
      ]);
      await rpc("threads/stop", { botId });
      if (stage === "execution") await vi.waitFor(() => expect(signal.aborted).toBe(true));
      release.resolve();
      expect((await tool).status).toBe(stage === "discovery" ? 409 : 200);
      expect(dispatches).toBe(stage === "discovery" ? 0 : 1);
      const effect = await db.externalEffect.findFirstOrThrow({
        where: { runId: grant.runId, kind: "host_computer_tool" },
      });
      expect(effect.status).toBe(stage === "discovery" ? "denied" : "uncertain");
    } finally {
      release.resolve();
      app.sandbox.environment = environment;
      command.mockRestore();
      await sync(grant, []);
    }
  });

  it("runs remote workspace tools once and rejects a changed computer", async () => {
    const grant = await start(request({ target: "computer" }));
    expect(await db.run.count({ where: { id: grant.runId, ...computerUsingRuns() } })).toBe(1);
    const write = vi.spyOn(app.sandbox, "writeFile");
    const call = {
      runId: grant.runId,
      token: grant.token,
      id: "fixture-write",
      call: {
        name: "computer_write_file",
        input: { path: "host-fixture.txt", text: "Remote fixture result" },
      },
    };
    const first = await rpc("executions/host/tool", call);
    expect(first).toEqual({ result: '{"written":true}' });
    const writes = write.mock.calls.length;
    expect(await rpc("executions/host/tool", call)).toEqual(first);
    expect(write.mock.calls).toHaveLength(writes);
    expect(
      (
        await response("executions/host/tool", {
          ...call,
          call: { ...call.call, input: { ...call.call.input, text: "Different" } },
        })
      ).status,
    ).toBe(409);
    const read = await rpc<{ result: string }>("executions/host/tool", {
      ...call,
      id: "fixture-read",
      call: { name: "computer_read_file", input: { path: "host-fixture.txt" } },
    });
    expect(JSON.parse(read.result)).toEqual({ text: "Remote fixture result" });
    const attach = {
      ...call,
      id: "fixture-attach",
      call: { name: "computer_attach_file", input: { path: "host-fixture.txt" } },
    };
    const attachment = await rpc<{ result: string }>("executions/host/tool", attach);
    const artifactId = JSON.parse(attachment.result).artifactId;
    expect(await rpc("executions/host/tool", attach)).toEqual(attachment);
    expect(await db.artifact.count({ where: { runId: grant.runId } })).toBe(1);
    expect(
      await db.message.count({
        where: { runId: grant.runId, blocks: { array_contains: [{ kind: "file", artifactId }] } },
      }),
    ).toBe(1);
    await db.bot.update({ where: { id: botId }, data: { computerSwitching: true } });
    expect(
      (await response("executions/host/tool", { ...call, id: "changed-computer" })).status,
    ).toBe(409);
    await db.bot.update({ where: { id: botId }, data: { computerSwitching: false } });
    await sync(grant, [{ sequence: 1, event: { type: "completed" } }]);
    expect(
      await db.computerExecutionLease.count({
        where: { runId: grant.runId, expiresAt: { gt: new Date() } },
      }),
    ).toBe(0);
    write.mockRestore();
  });

  it.each(["sync", "takeover"])(
    "orders and redacts text appended by an older writer on %s",
    async (finish) => {
      const grant = await start();
      const where = { runId: grant.runId };
      const first = "first 🌏 ".repeat(32);
      await sync(grant, [
        { sequence: 1, event: { type: "text", text: first + protectedText.slice(0, 8) } },
      ]);
      const saved = await db.hostExecution.findUniqueOrThrow({ where });
      expect(saved.resultText).toBeTruthy();
      await db.hostExecution.update({
        where,
        data: {
          resultText: `${saved.resultText}${protectedText.slice(8)} second`,
          lastSequence: 2,
          terminal: finish === "takeover" ? "completed" : null,
        },
      });
      if (finish === "sync") {
        await sync(grant, [
          { sequence: 3, event: { type: "text", text: " last" } },
          { sequence: 4, event: { type: "completed" } },
        ]);
      } else {
        await runAsSystem("legacy takeover", () =>
          app.executor.continueRun(grant.runId, "fixture-worker"),
        );
      }
      const resultText = `${first}${REDACTED_MARKER} second${finish === "sync" ? " last" : ""}`;
      expect(await db.hostExecution.findUniqueOrThrow({ where })).toMatchObject({
        resultText,
        outputState: null,
      });
      const reply = await db.message.findFirstOrThrow({ where: { ...where, role: "bot" } });
      expect(reply.blocks).toEqual([{ kind: "text", text: resultText }]);
    },
  );

  it("redacts a legacy terminal frame left for a replacement worker", async () => {
    const { runId } = await start();
    await db.hostExecution.update({
      where: { runId },
      data: {
        lastSequence: 2,
        terminal: "completed",
        resultText: `legacy output ${protectedText}`,
      },
    });
    await runAsSystem("legacy terminal", () => app.executor.continueRun(runId, "fixture-worker"));
    const replies = await db.message.findMany({ where: { runId, role: "bot" } });
    expect(replies).toHaveLength(1);
    expect(JSON.stringify(replies[0]!.blocks)).toContain("legacy output ");
    expect(JSON.stringify(replies[0]!.blocks)).not.toContain(protectedText);
  });

  it.each(["desktop", "thread", "legacy"])(
    "%s stop expires approvals and saves one partial",
    async (via) => {
      const grant = await start();
      await sync(grant, [
        {
          sequence: 1,
          event: { type: "text", text: `Acknowledged partial result ${protectedText}` },
        },
        {
          sequence: 2,
          event: {
            type: "interaction",
            request: {
              id: "stop-permission",
              kind: "permission",
              title: "Run a command?",
              actions: [{ id: "deny", label: "Deny" }],
            },
          },
        },
      ]);
      if (via === "legacy") {
        await db.hostExecution.update({
          where: { runId: grant.runId },
          data: { resultText: `Acknowledged partial result ${protectedText}`, outputState: null },
        });
      }
      if (via === "desktop") {
        await sync(grant, [{ sequence: 3, event: { type: "cancelled" } }]);
      } else {
        await rpc("threads/stop", { botId });
      }
      // Stopping from another client must settle the card even if the desktop stays offline.
      expect(
        (
          await db.nativeInteraction.findUniqueOrThrow({
            where: { runId_requestId: { runId: grant.runId, requestId: "stop-permission" } },
          })
        ).status,
      ).toBe("expired");
      expect((await sync(grant, [])).stopped).toBe(true);
      await sync(grant, []);
      const messages = await db.message.findMany({ where: { runId: grant.runId, role: "bot" } });
      expect(JSON.stringify(messages)).not.toContain(protectedText);
      expect(
        messages.filter((message) =>
          JSON.stringify(message.blocks).includes(`Acknowledged partial result ${REDACTED_MARKER}`),
        ),
      ).toHaveLength(1);
      expect(
        await rpc("executions/host/answer", {
          runId: grant.runId,
          token: grant.token,
          messageId: messages[0]!.id,
          answer: "deny",
        }),
      ).toEqual({ ok: false });
    },
  );

  it("starts a pending follow-up immediately after a desktop reply", async () => {
    const grant = await start();
    await rpc("threads/send", { botId, text: "Follow up while busy", clientNonce: randomUUID() });
    await sync(grant, [{ sequence: 1, event: { type: "completed" } }]);
    await app.awaitIdle?.();
    const next = await db.run.findFirstOrThrow({
      where: { threadId: grant.threadId, trigger: "follow_up" },
      orderBy: { createdAt: "desc" },
    });
    expect(next.status).not.toBe("queued");
  });

  it("adds intervening messages on resume and forgets native sessions when the conversation is cleared", async () => {
    const grant = await start();
    const addMessage = (text: string) =>
      db.$transaction((tx) =>
        createThreadMessageInTransaction(tx, {
          threadId: grant.threadId,
          role: "user",
          authorUserId: actor.userId,
          blocks: [{ kind: "text", text }],
        }),
      );
    await addMessage("Sent while the desktop was working");
    await sync(grant, [
      {
        sequence: 1,
        event: {
          type: "session",
          session: { id: "context-session", engineVersion: "fixture-version" },
        },
      },
      { sequence: 2, event: { type: "text", text: "First reply" } },
      { sequence: 3, event: { type: "completed" } },
    ]);
    await addMessage("Intervening server message");
    const next = await start();
    await sync(next, [{ sequence: 1, event: { type: "cancelled" } }]);
    expect(next.session?.id).toBe("context-session");
    expect(next.context).toEqual([
      { role: "user", content: "Sent while the desktop was working" },
      { role: "user", content: "Intervening server message" },
    ]);
    await rpc("threads/clear", { botId });
    const fresh = await start();
    expect(fresh.session).toBeUndefined();
    expect(fresh.context).toEqual([]);
    await sync(fresh, [{ sequence: 1, event: { type: "cancelled" } }]);
  });

  it("rebuilds desktop history when the bot's instructions change", async () => {
    const grant = await start(request({ text: "Before the edit" }));
    await sync(grant, [
      {
        sequence: 1,
        event: {
          type: "session",
          session: { id: "before-edit", engineVersion: "fixture-version" },
        },
      },
      { sequence: 2, event: { type: "completed" } },
    ]);
    const { instructions } = await db.bot.findUniqueOrThrow({ where: { id: botId } });
    await db.bot.update({ where: { id: botId }, data: { instructions: "New instructions" } });
    try {
      const next = await start();
      await sync(next, [{ sequence: 1, event: { type: "cancelled" } }]);
      expect(next.session).toBeUndefined();
      expect(next.context.at(-1)).toEqual({ role: "user", content: "Before the edit" });
    } finally {
      await db.bot.update({ where: { id: botId }, data: { instructions } });
    }
  });

  it("keeps a cleared conversation empty when an old run syncs", async () => {
    const input = request();
    const grant = await start(input);
    await sync(grant, [{ sequence: 1, event: { type: "text", text: "Old cleared output" } }]);
    await rpc("threads/clear", { botId });
    expect(await db.message.count({ where: { threadId: grant.threadId } })).toBe(0);
    expect((await sync(grant, [])).stopped).toBe(true);
    expect(await db.message.count({ where: { threadId: grant.threadId } })).toBe(0);
    expect((await response("executions/host/start", input)).status).toBe(409);
    expect((await sync(grant, [])).stopped).toBe(true);
    expect(await db.message.count({ where: { threadId: grant.threadId } })).toBe(0);
  });

  it("never accepts an unscoped desktop send or guesses a different chat", async () => {
    const { chat, ...legacy } = request();
    expect((await response("executions/host/start", { ...legacy, botId })).status).toBe(400);
    expect(
      (
        await response("executions/host/start", {
          ...legacy,
          chat: { ...chat, expectedThreadId: "stale" },
        })
      ).status,
    ).toBe(409);
    expect(await db.message.count({ where: { clientNonce: legacy.clientNonce } })).toBe(0);
  });

  it("isolates a device side chat's history, receipt, reply and stop from its shared parent", async () => {
    const main = await start(request({ text: "Visible at the fork" }));
    const anchor = await db.message.findFirstOrThrow({ where: { runId: main.runId } });
    const side = await rpc<{ id: string }>("threads/startSideChat", {
      botId,
      messageId: anchor.id,
    });
    await sync(main, [
      { sequence: 1, event: { type: "text", text: "After the fork" } },
      { sequence: 2, event: { type: "completed" } },
    ]);
    const chat = { botId, sideThreadId: side.id, expectedThreadId: side.id };
    const input = request({ chat, text: "Private follow-up" });
    const grant = await start(input);
    try {
      expect(grant.threadId).toBe(side.id);
      expect(grant.parent?.threadId).toBe(main.threadId);
      expect(grant.context.at(-1)?.content).toBe("Visible at the fork");
      expect(grant.context.map((entry) => entry.content)).not.toContain("After the fork");
      expect((await start(input)).runId).toBe(grant.runId);
      expect((await response("threads/stop", { botId, expectedThreadId: side.id })).status).toBe(
        409,
      );
      await rpc("threads/stop", { botId });
      expect((await sync(grant, [])).stopped).toBe(false);
      await sync(grant, [
        { sequence: 1, event: { type: "text", text: "Private answer" } },
        { sequence: 2, event: { type: "completed" } },
      ]);
      const rows = await db.message.findMany({
        where: { runId: grant.runId },
        orderBy: { seq: "asc" },
      });
      expect(rows.map((row) => row.threadId)).toEqual([side.id, side.id]);
      expect(await db.event.count({ where: { runId: grant.runId, threadId: mainThreadId } })).toBe(
        0,
      );
    } finally {
      await rpc("threads/stop", chat);
    }
    const next = await start(request({ clientNonce: input.clientNonce }));
    try {
      expect(next.runId).not.toBe(grant.runId);
      expect(next.context.map((entry) => entry.content)).not.toContain("Private follow-up");
      await rpc("threads/stop", chat);
      expect((await sync(next, [])).stopped).toBe(false);
    } finally {
      await sync(next, [{ sequence: 1, event: { type: "cancelled" } }]);
    }
  });

  it("keeps local work in the member chat after a bot changes mode", async () => {
    await db.bot.update({ where: { id: botId }, data: { conversationMode: "private" } });
    try {
      expect((await response("executions/host/start", request())).status).toBe(409);
      const { threadId } = await rpc<ThreadSnapshot>("threads/get", { botId });
      expect(threadId).not.toBe(mainThreadId);
      const chat = { botId, expectedThreadId: threadId };
      expect(
        (await response("executions/host/start", request({ chat, target: "computer" }))).status,
      ).toBe(400);
      const grant = await start(request({ chat }));
      try {
        expect(grant.threadId).toBe(threadId);
        expect(grant.context).toEqual([]);
      } finally {
        await sync(grant, [{ sequence: 1, event: { type: "cancelled" } }]);
      }
    } finally {
      await db.bot.update({ where: { id: botId }, data: { conversationMode: "shared" } });
    }
  });

  it("uses the locked generation when clear overtakes a starting run", async () => {
    const previous = await start();
    await sync(previous, [
      {
        sequence: 1,
        event: {
          type: "session",
          session: { id: "before-clear-session", engineVersion: "fixture-version" },
        },
      },
      { sequence: 2, event: { type: "completed" } },
    ]);
    const findFirst = app.prisma.bot.findFirst.bind(app.prisma.bot);
    let release!: () => void;
    let read!: () => void;
    const barrier = new Promise<void>((resolve) => {
      release = resolve;
    });
    const observed = new Promise<void>((resolve) => {
      read = resolve;
    });
    const spy = vi.spyOn(app.prisma.bot, "findFirst").mockImplementationOnce((args) => {
      const query = findFirst(args);
      const then = query.then.bind(query);
      // biome-ignore lint/suspicious/noThenProperty: delay the real Prisma thenable after its read.
      query.then = (fulfilled, rejected) =>
        then(async (thread) => {
          read();
          await barrier;
          return thread;
        }).then(fulfilled, rejected);
      return query;
    });
    const pending = start();
    try {
      await observed;
      await rpc("threads/clear", { botId });
    } finally {
      release();
      spy.mockRestore();
    }
    const grant = await pending;
    try {
      expect(grant.session).toBeUndefined();
    } finally {
      await sync(grant, [{ sequence: 1, event: { type: "cancelled" } }]);
    }
  });
});
