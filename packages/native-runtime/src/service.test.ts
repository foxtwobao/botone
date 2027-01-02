import {
  appendFileSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it, vi } from "vitest";
import { createHostCodexDriver } from "./codex.js";
import type { HarnessDriverFactory } from "./driver.js";
import { FakeHarnessProcess, scope, startRequest, tick } from "./protocol.test-support.js";
import { NativeHarnessExecutionService } from "./service.js";
import type { NativeExecutionControl, NativeExecutionEvent } from "./types.js";

const cleanup: Array<() => void | Promise<void>> = [];
it("requires the device owner's current admission before starting", async () => {
  const { service, profile, processes } = fixture();
  for (const change of [
    { userId: "other" },
    { revision: 2 },
    { computerId: "other" },
    { spaceId: "other" },
    { id: "other" },
  ])
    await expect(service.start({ ...profile, ...change }, startRequest())).rejects.toThrow(
      "execution_not_authorized",
    );
  expect(processes).toHaveLength(0);
});

it("records stop before dispatch and never launches the stopped run", async () => {
  const { root, processes, profile } = fixture();
  const service = new NativeHarnessExecutionService(root);
  await service.stop({ runId: "run-a", scope, fence: 1 });
  await expect(service.start(profile, startRequest())).rejects.toThrow("execution_conflict");
  expect(processes).toHaveLength(0);
});

afterEach(async () => {
  for (const fn of cleanup.splice(0).reverse()) await fn();
});

function fixture(options: { limit?: number; launch?: () => Promise<FakeHarnessProcess> } = {}) {
  const root = mkdtempSync(path.join(tmpdir(), "native-runtime-test-"));
  cleanup.push(() => rmSync(root, { recursive: true, force: true }));
  const processes: FakeHarnessProcess[] = [];
  const events = new Map<string, (event: NativeExecutionEvent) => void>();
  let starts = 0;
  let responses = 0;
  const driver: HarnessDriverFactory = (_process, _version, emit) => ({
    async start(request) {
      starts++;
      events.set(request.runId, emit);
    },
    async respond() {
      responses++;
      return true;
    },
    async cancel() {},
  });
  const profile = {
    id: scope.profileId,
    revision: 1,
    spaceId: scope.spaceId,
    userId: scope.userId,
    computerId: scope.computerId,
    engineVersion: "test",
    driver,
    launch:
      options.launch ??
      (async () => {
        const process = new FakeHarnessProcess();
        processes.push(process);
        return process;
      }),
  };
  const service = new NativeHarnessExecutionService(root, options.limit);
  cleanup.push(() => service.close());
  const control = (generation: string): NativeExecutionControl => ({
    runId: "run-a",
    scope,
    generation,
    fence: 1,
  });
  return {
    service,
    root,
    profile,
    processes,
    events,
    control,
    get starts() {
      return starts;
    },
    get responses() {
      return responses;
    },
  };
}

describe("native execution lifecycle", () => {
  it("deduplicates dispatch and rejects a changed prompt or cross-user attach", async () => {
    const f = fixture();
    const request = startRequest();
    const result = await f.service.start(f.profile, request);
    await tick();
    expect((await f.service.start(f.profile, request)).generation).toBe(result.generation);
    expect(f.starts).toBe(1);
    await expect(
      f.service.start(f.profile, { ...request, prompt: "Different task" }),
    ).rejects.toThrow("execution_conflict");
    await expect(
      f.service.attach({
        ...f.control(result.generation),
        scope: { ...scope, userId: "user-b" },
        after: 0,
        leaseExpiresAt: request.leaseExpiresAt,
      }),
    ).rejects.toThrow("execution_not_found");
  });

  it("takes over the same execution with a new fence and refuses old approvals", async () => {
    const f = fixture();
    const request = startRequest();
    const result = await f.service.start(f.profile, request);
    await tick();
    f.events.get("run-a")!({ type: "text", text: "part" });
    const attached = await f.service.attach({
      ...f.control(result.generation),
      fence: 2,
      after: 0,
      leaseExpiresAt: request.leaseExpiresAt,
    });
    expect(attached.frames).toEqual([{ sequence: 1, event: { type: "text", text: "part" } }]);
    await expect(
      f.service.respond({
        ...f.control(result.generation),
        requestId: "approval",
        answer: "allow",
      }),
    ).rejects.toThrow("execution_fenced");
    expect(f.responses).toBe(0);
    expect(f.starts).toBe(1);
    await expect(
      f.service.attach({
        ...f.control(result.generation),
        fence: 2,
        after: 2,
        leaseExpiresAt: request.leaseExpiresAt,
      }),
    ).rejects.toThrow("execution_event_gap");
  });

  it("replays terminal pages from disk and keeps private session ownership after restart", async () => {
    const f = fixture();
    const request = startRequest();
    const run = f.control((await f.service.start(f.profile, request)).generation);
    await tick();
    const emit = f.events.get("run-a")!;
    const session = { id: "native-session", engineVersion: "test" };
    emit({ type: "session", session });
    for (let i = 0; i < 129; i++) emit({ type: "text", text: `正文 ${i} ${"🌏".repeat(32)}` });
    emit({ type: "completed" });
    await tick();
    const replay = { ...run, after: 126, leaseExpiresAt: request.leaseExpiresAt };
    const last = await f.service.attach(replay);
    expect(last.frames.map((frame) => frame.sequence)).toEqual([127, 128, 129, 130, 131]);
    expect(last.frames.at(-1)).toEqual({ sequence: 131, event: { type: "completed" } });
    expect(f.service.recover(run.runId, scope)?.nextSequence).toBe(128);
    const restarted = new NativeHarnessExecutionService(f.root);
    cleanup.push(() => restarted.close());
    expect((await restarted.attach(replay)).frames).toEqual(last.frames);
    await expect(restarted.start({ ...f.profile, userId: "other" }, request)).rejects.toThrow(
      "execution_not_authorized",
    );
    const retried = await restarted.start(f.profile, { ...request, fence: 2 });
    expect(retried.generation).toBe(run.generation);
    expect(retried.state).toBe("completed");
    await expect(restarted.start(f.profile, request)).rejects.toThrow("execution_fenced");
    await expect(restarted.start(f.profile, { ...request, prompt: "other" })).rejects.toThrow(
      "execution_conflict",
    );
    expect(f.starts).toBe(1);
    await expect(
      restarted.start(
        f.profile,
        startRequest({ runId: "bad", session, scope: { ...scope, threadId: "other" } }),
      ),
    ).rejects.toThrow("execution_session_not_authorized");
    expect((await restarted.start(f.profile, startRequest({ runId: "new", session }))).state).toBe(
      "running",
    );
  });

  it.each(["", '{"runId":'])(
    "isolates a torn first write without allowing a second launch (%s)",
    async (partial) => {
      const f = fixture();
      const request = startRequest();
      await f.service.stop(request);
      writeFileSync(path.join(f.root, readdirSync(f.root)[0]!), partial);
      const restarted = new NativeHarnessExecutionService(f.root);
      cleanup.push(() => restarted.close());
      await expect(restarted.start(f.profile, request)).rejects.toThrow("execution_result_unknown");
      expect((await restarted.start(f.profile, startRequest({ runId: "unrelated" }))).state).toBe(
        "running",
      );
      await tick();
      expect(f.starts).toBe(1);
    },
  );

  it("rebuilds an unindexed journal and discards a torn UTF-8 line without rerunning", async () => {
    const f = fixture();
    const request = startRequest();
    const run = f.control((await f.service.start(f.profile, request)).generation);
    await tick();
    f.events.get("run-a")!({ type: "text", text: "retained" });
    await f.service.cancel(run);
    const file = path.join(f.root, readdirSync(f.root)[0]!);
    const [header, text] = readFileSync(file, "utf8").split("\n");
    writeFileSync(file, `${header}\n${text}\n`);
    appendFileSync(
      file,
      Buffer.from('{"sequence":2,"event":{"type":"text","text":"🌏').subarray(0, -1),
    );
    const restarted = new NativeHarnessExecutionService(f.root);
    cleanup.push(() => restarted.close());
    expect((await restarted.start(f.profile, request)).frames).toEqual([
      { sequence: 1, event: { type: "text", text: "retained" } },
      { sequence: 2, event: { type: "failed", code: "execution_process_lost" } },
    ]);
    expect(f.starts).toBe(1);
  });

  it("refuses to replay a replaced journal under a cached generation", async () => {
    const f = fixture();
    const run = f.control((await f.service.start(f.profile, startRequest())).generation);
    await tick();
    await f.service.cancel(run);
    const file = path.join(f.root, readdirSync(f.root)[0]!);
    const original = readFileSync(file, "utf8");
    writeFileSync(file, original.replace(run.generation, "x".repeat(run.generation.length)));
    expect(() => f.service.recover(run.runId, scope)).toThrow("execution_journal_corrupt");
    await expect(f.service.start(f.profile, startRequest())).rejects.toThrow(
      "execution_journal_corrupt",
    );
    expect(f.starts).toBe(1);
  });

  it("prevents a second process from stealing a live session", async () => {
    const f = fixture();
    const session = { id: "claimed", engineVersion: "test" };
    const owner = f.control((await f.service.start(f.profile, startRequest())).generation);
    await tick();
    f.events.get("run-a")!({ type: "session", session });
    for (const [runId, threadId, code] of [
      ["same-chat", scope.threadId, "execution_session_busy"],
      ["other-chat", "other", "execution_session_not_authorized"],
    ] as const) {
      const other = new FakeHarnessProcess();
      other.reply = ({ method, id }) => {
        if (method === "initialize") other.receive({ id, result: { protocolVersion: 1 } });
        if (method === "thread/start")
          other.receive({
            id,
            result: {
              thread: session,
              cwd: other.workspace,
              sandbox: { type: "dangerFullAccess" },
              approvalPolicy: "never",
              approvalsReviewer: "user",
            },
          });
      };
      const request = startRequest({ runId, scope: { ...scope, threadId } });
      await f.service.start(
        { ...f.profile, driver: createHostCodexDriver, launch: async () => other },
        request,
      );
      await tick();
      expect(f.service.recover(runId, request.scope)?.frames.at(-1)?.event).toEqual({
        type: "failed",
        code,
      });
      expect(other.stopped).toBe(true);
      const methods = other.sent.map((frame) => frame.method);
      expect(methods).not.toContain("turn/start");
      expect(methods).not.toContain("turn/interrupt");
    }
    const next = startRequest({ runId: "run-c", session });
    await expect(f.service.start(f.profile, next)).rejects.toThrow("execution_session_busy");
    await f.service.cancel(owner);
    expect((await f.service.start(f.profile, next)).state).toBe("running");
  });

  it("never reruns a dispatched prompt after service restart", async () => {
    const f = fixture();
    const request = startRequest();
    await f.service.start(f.profile, request);
    await tick();
    const restarted = new NativeHarnessExecutionService(f.root);
    cleanup.push(() => restarted.close());
    const result = await restarted.start(f.profile, request);
    expect(result.state).toBe("failed");
    expect(result.frames.at(-1)?.event).toEqual({ type: "failed", code: "execution_process_lost" });
    expect(f.starts).toBe(1);
  });

  it("launches unrelated tasks while another launch is waiting", async () => {
    let release: (process: FakeHarnessProcess) => void = () => {};
    let launches = 0;
    const f = fixture({
      launch: async () => {
        launches++;
        if (launches === 1)
          return new Promise((resolve) => {
            release = resolve;
          });
        return new FakeHarnessProcess();
      },
    });
    await f.service.start(f.profile, startRequest());
    await f.service.start(
      f.profile,
      startRequest({ runId: "run-b", scope: { ...scope, botId: "bot-b" } }),
    );
    await tick();
    expect(f.starts).toBe(1);
    expect(f.events.has("run-b")).toBe(true);
    release(new FakeHarnessProcess());
    await tick();
    expect(f.starts).toBe(2);
  });

  it("confirms process termination before returning cancellation", async () => {
    const f = fixture();
    const result = await f.service.start(f.profile, startRequest());
    await tick();
    await f.service.cancel(f.control(result.generation));
    expect(f.processes[0]?.stopped).toBe(true);
    await expect(
      f.service.respond({
        ...f.control(result.generation),
        requestId: "approval",
        answer: "allow",
      }),
    ).resolves.toBe("expired");
  });

  it("stops on event overflow instead of returning a complete-looking truncated history", async () => {
    const f = fixture({ limit: 100 });
    const request = startRequest();
    const result = await f.service.start(f.profile, request);
    await tick();
    f.events.get("run-a")!({ type: "text", text: "x".repeat(200) });
    await tick();
    const snapshot = await f.service.attach({
      ...f.control(result.generation),
      after: 0,
      leaseExpiresAt: request.leaseExpiresAt,
    });
    expect(snapshot.state).toBe("failed");
    expect(snapshot.frames.at(-1)?.event).toEqual({
      type: "failed",
      code: "execution_event_limit",
    });
    expect(f.processes[0]?.stopped).toBe(true);
  });
});

it.each([true, false])(
  "retains session ownership through cleanup, transient=%s",
  async (transient) => {
    const f = fixture();
    const request = startRequest();
    const control = f.control((await f.service.start(f.profile, request)).generation);
    await tick();
    const process = f.processes[0]!;
    const stop = process.stop.bind(process);
    const emit = f.events.get("run-a")!;
    const session = { id: "pending-cleanup", engineVersion: "test" };
    emit({ type: "session", session });
    const next = startRequest({ runId: "next", session });
    const read = { ...control, after: 1, leaseExpiresAt: request.leaseExpiresAt };
    vi.useFakeTimers({ toFake: ["Date", "setTimeout", "clearTimeout"] });
    try {
      const failure = new Error("computer_stop_unconfirmed");
      process.stop = transient
        ? vi.fn(stop).mockRejectedValueOnce(failure)
        : vi.fn().mockRejectedValue(failure);
      emit({ type: "completed" });
      await tick();
      await expect(f.service.start(f.profile, next)).rejects.toThrow("execution_session_busy");
      await vi.advanceTimersByTimeAsync(1000);
      if (transient) {
        expect((await f.service.attach(read)).frames).toEqual([
          { sequence: 2, event: { type: "completed" } },
        ]);
      }
      expect(vi.getTimerCount()).toBe(0);
      if (!transient) {
        await expect(f.service.attach(read)).rejects.toThrow("execution_cleanup_unconfirmed");
        await expect(f.service.start(f.profile, next)).rejects.toThrow("execution_session_busy");
        await expect(f.service.stop(control)).rejects.toThrow("computer_stop_unconfirmed");
        await expect(f.service.close()).rejects.toThrow("computer_stop_unconfirmed");
        process.stop = stop;
        await f.service.close();
        expect(f.service.recover("run-a", scope)?.frames.at(-1)?.event).toEqual({
          type: "failed",
          code: "execution_service_stopped",
        });
      }
      expect(process.stopped).toBe(true);
      expect((await f.service.start(f.profile, next)).state).toBe("running");
    } finally {
      process.stop = stop;
      vi.useRealTimers();
    }
  },
);
