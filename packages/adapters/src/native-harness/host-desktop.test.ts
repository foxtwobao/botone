import { mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import type { ContractRouterClient } from "@orpc/contract";
import type { AppContract, HostFrame, HostStart } from "@rakazo/contracts";
import { deferred } from "@rakazo/core/test-async";
import { FakeHarnessProcess, tick } from "@rakazo/native-runtime/testing";
import type { NativeExecutionEvent, NativeExecutionStart } from "@rakazo/native-runtime/types";
import { afterEach, describe, expect, it, vi } from "vitest";
import type { HostHarnessAdapter } from "./host-adapter.js";
import { DesktopHarness, hostIpcSchemas } from "./host-desktop.js";

const cleanups: (() => Promise<void> | void)[] = [];
afterEach(async () => {
  for (const clean of cleanups.splice(0).reverse()) await clean();
});
const origin = "https://product.example.test";
const input = {
  spaceId: "space",
  botId: "bot",
  expectedThreadId: "thread",
  text: "Do the task",
  clientNonce: "message",
};

function fixture(platformTools = true) {
  const root = mkdtempSync(path.join(tmpdir(), "device-agent-fixture-"));
  cleanups.push(() => rmSync(root, { force: true, recursive: true }));
  const processes: FakeHarnessProcess[] = [];
  const emitters = new Map<string, (event: NativeExecutionEvent) => void>();
  const dispatches: NativeExecutionStart[] = [];
  let account = "user";
  let server: string | null = origin;
  let offline = false;
  const frames: HostFrame[] = [];
  const adapter: HostHarnessAdapter = {
    profile: {
      id: "fixture-cli",
      label: "Device agent",
      status: "ready",
      models: [{ id: "fixture-model", label: "Device model" }],
    },
    version: "fixture-version",
    identity: "fixture-account",
    launch: vi.fn(async (workspace, tools) => {
      const process = new FakeHarnessProcess();
      Object.defineProperty(process, "workspace", { value: workspace });
      // The fake driver uses the same main-process callback as a native dynamic tool.
      process.externalTools =
        tools !== "this-device" ? { ...tools, permissions: "fixture-read-only" } : undefined;
      processes.push(process);
      return process;
    }),
    driver: (_process, _version, emit) => ({
      async start(request) {
        dispatches.push(request);
        emitters.set(request.runId, emit);
      },
      async respond(id) {
        emit({ type: "interaction_closed", id, status: "delivered" });
        return true;
      },
      async cancel() {},
    }),
  };
  const starts = new Map<string, HostStart>();
  const start = vi.fn(async (request: HostStart) => {
    starts.set(request.clientNonce, request);
    return {
      runId: `run-${request.clientNonce}`,
      taskId: "task",
      threadId: request.chat.expectedThreadId,
      seq: 1,
      token: request.token,
      userId: account,
      spaceId: "space",
      generation: "server-generation",
      leaseExpiresAt: new Date(Date.now() + 90_000).toISOString(),
      cursor: 2,
      parent: request.chat.sideThreadId ? { threadId: "parent", cursor: 7 } : undefined,
      stopped: false,
      ...(platformTools ? { platformTools: request.platformTools } : {}),
      instructions: "Server instructions",
      context: [],
    };
  });
  const sync = vi.fn(async (request: { runId: string; frames: HostFrame[] }) => {
    if (offline) throw new Error("transport unavailable");
    for (const frame of request.frames)
      if (!frames.some((old) => old.sequence === frame.sequence)) frames.push(frame);
    return {
      after: frames.at(-1)?.sequence ?? 0,
      leaseExpiresAt: new Date(Date.now() + 90_000).toISOString(),
      stopped: frames.some((frame) =>
        ["completed", "failed", "cancelled"].includes(frame.event.type),
      ),
      answers: [] as { requestId: string; answer: string }[],
    };
  });
  const rpc = {
    me: vi.fn(async () => ({ userId: account, spaceId: "space" })),
    spacePolicy: {
      get: vi.fn(async () => ({ model: null as { provider: string; modelId: string } | null })),
    },
    bots: { get: vi.fn(async () => ({ id: "bot", name: "Notes", ownerId: account })) },
    executions: {
      host: {
        start,
        sync,
        answer: vi.fn(async () => ({ ok: true })),
        tool: vi.fn(
          async (): Promise<{ result: string; pendingApproval?: string }> => ({
            result: '{"written":true}',
          }),
        ),
      },
    },
    threads: {
      subscribe: vi.fn(async (_input: { cursor: number }, options: { signal: AbortSignal }) =>
        (async function* (): AsyncGenerator<{ type: string; threadId: string; seq: number }> {
          await new Promise<void>((resolve) => {
            if (options.signal.aborted) resolve();
            else options.signal.addEventListener("abort", () => resolve(), { once: true });
          });
        })(),
      ),
    },
  };
  const options = {
    root,
    currentOrigin: () => server,
    fetch,
    chooseDirectory: vi.fn(async () => root),
    confirm: vi.fn(async () => true),
    inspect: vi.fn(async () => adapter),
    client: () => rpc as unknown as ContractRouterClient<AppContract>,
  };
  const controller = new DesktopHarness(options);
  cleanups.push(() => controller.close());
  async function configure(target: "workspace" | "computer" = "workspace") {
    const { spaceId, botId } = input;
    return controller.configure(origin, { spaceId, botId, profileId: adapter.profile.id, target });
  }
  return {
    root,
    controller,
    options,
    adapter,
    processes,
    emitters,
    dispatches,
    frames,
    rpc,
    configure,
    setAccount: (value: string) => {
      account = value;
    },
    setOrigin: (value: string | null) => {
      server = value;
    },
    setOffline: (value: boolean) => {
      offline = value;
    },
  };
}

describe("desktop-owned execution", () => {
  it.each(["failed", "pending"])(
    "stops a local process without waiting for a %s server identity request",
    async (status) => {
      const f = fixture();
      await f.configure();
      await f.controller.send(origin, input);
      await tick();
      expect(f.processes[0]!.stopped).toBe(false);
      f.rpc.me.mockClear();
      if (status === "failed") f.rpc.me.mockRejectedValue(new Error("transport unavailable"));
      else f.rpc.me.mockImplementation(() => new Promise(() => {}));
      await f.controller.stop(origin, input);
      expect(f.processes[0]!.stopped).toBe(true);
      expect(f.rpc.me).not.toHaveBeenCalled();
      expect(f.frames.map((frame) => frame.event)).toContainEqual({ type: "cancelled" });
    },
  );

  it("subscribes to the selected side chat and ignores stops from another chat", async () => {
    const f = fixture();
    await f.configure();
    const side = { ...input, sideThreadId: "side", expectedThreadId: "side" };
    await f.controller.send(origin, side);
    await tick();
    expect(f.rpc.threads.subscribe).toHaveBeenCalledWith(
      { botId: input.botId, sideThreadId: "side", cursor: 2 },
      expect.anything(),
    );
    await expect(f.controller.stop("https://other.example.test", input)).rejects.toThrow(
      "Local agent unavailable",
    );
    await f.controller.stop(origin, { ...side, spaceId: "other-space" });
    await f.controller.stop(origin, { ...side, botId: "other-bot" });
    await f.controller.stop(origin, input);
    expect(f.processes[0]!.stopped).toBe(false);
    await f.controller.stop(origin, side);
    expect(f.processes[0]!.stopped).toBe(true);
  });

  it("stops a silent side chat when its parent is cleared", async () => {
    const f = fixture();
    await f.configure();
    const clear = deferred();
    const listen = f.rpc.threads.subscribe.getMockImplementation()!;
    f.rpc.threads.subscribe.mockImplementation(async (target, options) => {
      if (target.cursor !== 7) return listen(target, options);
      return (async function* () {
        yield { type: "thread.cleared", threadId: "other", seq: 8 };
        await clear.promise;
        yield { type: "thread.cleared", threadId: "parent", seq: 9 };
        yield* await listen(target, options);
      })();
    });
    await f.controller.send(origin, { ...input, sideThreadId: "side", expectedThreadId: "side" });
    await tick();
    expect(f.processes[0]!.stopped).toBe(false);
    clear.resolve();
    await vi.waitFor(() => expect(f.processes[0]!.stopped).toBe(true));
  });

  it.each(["disconnect", "stop", "configure", "close"])(
    "revokes a pending server grant on %s without replaying its prompt",
    async (action) => {
      const f = fixture();
      await f.configure();
      const original = f.rpc.executions.host.start.getMockImplementation()!;
      let release!: () => void;
      const barrier = new Promise<void>((resolve) => {
        release = resolve;
      });
      f.rpc.executions.host.start.mockImplementation(async (request) => {
        const grant = await original(request);
        await barrier;
        return grant;
      });
      const pending = f.controller.send(origin, input).catch((error) => error);
      await vi.waitFor(() => expect(f.rpc.executions.host.start).toHaveBeenCalled());
      expect(f.controller.hasRuns()).toBe(true);
      if (action === "disconnect") await f.controller.disconnectedWindow();
      if (action === "stop") await f.controller.stop(origin, input);
      if (action === "configure")
        await f.controller.configure(origin, { ...input, profileId: null });
      if (action === "close") await f.controller.close();
      release();
      expect(await pending).toBeInstanceOf(Error);
      await tick();
      expect(f.adapter.launch).not.toHaveBeenCalled();
      const restarted = new DesktopHarness(f.options);
      cleanups.push(() => restarted.close());
      await restarted.profiles(origin, input);
      if (action === "configure")
        await expect(restarted.send(origin, input)).rejects.toThrow("Choose a local workspace");
      else await restarted.send(origin, input).catch(() => undefined);
      expect(f.adapter.launch).not.toHaveBeenCalled();
      expect(f.dispatches).toHaveLength(0);
    },
  );

  it.each(["owner", "inspect"])("revokes authority while waiting for %s", async (stage) => {
    const f = fixture();
    await f.configure();
    let release!: () => void;
    const barrier = new Promise<void>((resolve) => {
      release = resolve;
    });
    if (stage === "owner")
      f.rpc.me.mockImplementationOnce(async () => {
        await barrier;
        return { userId: "user", spaceId: "space" };
      });
    else
      f.options.inspect.mockImplementationOnce(async () => {
        await barrier;
        return f.adapter;
      });
    const pending = f.controller.send(origin, input).catch((error) => error);
    await tick();
    expect(f.controller.hasRuns()).toBe(true);
    await f.controller.disconnectedWindow();
    release();
    expect(await pending).toBeInstanceOf(Error);
    expect(f.rpc.executions.host.start).not.toHaveBeenCalled();
    expect(f.adapter.launch).not.toHaveBeenCalled();
  });

  it("does not share a pending send or its proof between chats with the same nonce", async () => {
    const f = fixture();
    await f.configure();
    const start = f.rpc.executions.host.start;
    const original = start.getMockImplementation()!;
    start.mockImplementation(async (request) => ({
      ...(await original(request)),
      runId: request.chat.expectedThreadId,
      stopped: true,
    }));
    const receipts = await Promise.all([
      f.controller.send(origin, input),
      f.controller.send(origin, { ...input, expectedThreadId: "side", sideThreadId: "side" }),
    ]);
    expect(receipts.map((result) => result.runId)).toEqual(["thread", "side"]);
    expect(start.mock.calls[0]![0].token).not.toBe(start.mock.calls[1]![0].token);
  });

  it("refuses a grant for a different thread before launching the device agent", async () => {
    const f = fixture();
    await f.configure();
    const start = f.rpc.executions.host.start;
    const original = start.getMockImplementation()!;
    start.mockImplementationOnce(async (request) => ({
      ...(await original(request)),
      threadId: "other",
    }));
    await expect(f.controller.send(origin, input)).rejects.toThrow("scope changed");
    expect(f.adapter.launch).not.toHaveBeenCalled();
  });

  it("reauthenticates a granted launch after the signed-in account changes", async () => {
    const f = fixture();
    await f.configure();
    const original = f.rpc.executions.host.start.getMockImplementation()!;
    f.rpc.executions.host.start.mockImplementation(async (request) => {
      const grant = await original(request);
      f.setAccount("another-user");
      return grant;
    });
    await expect(f.controller.send(origin, input)).rejects.toThrow("scope changed");
    expect(f.adapter.launch).not.toHaveBeenCalled();
  });

  it.each(["disconnect", "stop", "close"])(
    "does not save consent that finishes after %s",
    async (action) => {
      const f = fixture();
      let release!: (value: boolean) => void;
      f.options.confirm.mockImplementationOnce(
        () =>
          new Promise<boolean>((resolve) => {
            release = resolve;
          }),
      );
      const pending = f.configure().catch((error) => error);
      await vi.waitFor(() => expect(f.options.confirm).toHaveBeenCalled());
      if (action === "disconnect") await f.controller.disconnectedWindow();
      if (action === "stop") await f.controller.stop(origin, input);
      if (action === "close") await f.controller.close();
      release(true);
      expect(await pending).toBeInstanceOf(Error);
      expect(
        JSON.parse(readFileSync(path.join(f.root, "settings.json"), "utf8")).selections,
      ).toEqual({});
    },
  );

  it("batches text for a bounded time and sends approvals and completion immediately", async () => {
    const f = fixture();
    await f.configure();
    await f.controller.send(origin, input);
    await tick();
    const emit = f.emitters.get("run-message")!;
    const sync = f.rpc.executions.host.sync;
    sync.mockClear();
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
    try {
      emit({ type: "text", text: "a" });
      await vi.advanceTimersByTimeAsync(100);
      emit({ type: "text", text: "b" });
      await tick();
      expect(sync).not.toHaveBeenCalled();
      await vi.advanceTimersByTimeAsync(25);
      await tick();
      expect(sync.mock.calls[0]![0].frames.map((f) => f.event.type)).toEqual(["text", "text"]);
      emit({ type: "text", text: "c" });
      await tick();
      emit({
        type: "interaction",
        request: { id: "ask", kind: "permission", title: "Allow?", actions: [] },
      });
      await tick();
      emit({ type: "text", text: "d" });
      await tick();
      emit({ type: "completed" });
      await tick();
      expect(
        sync.mock.calls.slice(1).map(([{ frames }]) => frames.map((f) => f.event.type)),
      ).toEqual([
        ["text", "interaction"],
        ["text", "completed"],
      ]);
      await vi.advanceTimersByTimeAsync(250);
      expect(sync).toHaveBeenCalledTimes(3);
    } finally {
      vi.useRealTimers();
    }
  });

  it("uploads cancellation and partial output only after orderly shutdown confirms cleanup", async () => {
    const f = fixture();
    await f.configure();
    await f.controller.send(origin, input);
    await tick();
    f.emitters.get("run-message")!({ type: "text", text: "Partial output" });
    const stop = f.processes[0]!.stop.bind(f.processes[0]);
    let release!: () => void;
    f.processes[0]!.stop = async () => {
      await new Promise<void>((resolve) => {
        release = resolve;
      });
      await stop();
    };
    const closing = f.controller.close();
    await tick();
    expect(f.frames.some((frame) => frame.event.type === "cancelled")).toBe(false);
    release();
    await closing;
    expect(f.frames.map((frame) => frame.event)).toContainEqual({
      type: "text",
      text: "Partial output",
    });
    expect(f.frames.map((frame) => frame.event)).toContainEqual({ type: "cancelled" });
    expect(f.frames.some((frame) => frame.event.type === "failed")).toBe(false);
    expect(readdirSync(f.root).some((name) => name.startsWith("run-"))).toBe(false);
  });

  it("keeps failed shutdown journals and allows Stop and Quit to retry cleanup", async () => {
    const f = fixture();
    await f.configure();
    await f.controller.send(origin, input);
    await tick();
    const stop = f.processes[0]!.stop.bind(f.processes[0]);
    f.processes[0]!.stop = vi
      .fn()
      .mockRejectedValueOnce(new Error("host_stop_unconfirmed"))
      .mockImplementation(stop);
    await expect(f.controller.close()).rejects.toThrow("host_stop_unconfirmed");
    expect(f.controller.hasRuns()).toBe(true);
    expect(f.frames.some((frame) => frame.event.type === "cancelled")).toBe(false);
    expect(readdirSync(f.root).some((name) => name.startsWith("run-"))).toBe(true);
    await f.controller.stop(origin, input);
    expect(f.frames.map((frame) => frame.event)).toContainEqual({ type: "cancelled" });
    await f.controller.close();
    expect(f.frames.map((frame) => frame.event)).toContainEqual({ type: "cancelled" });
    expect(f.controller.hasRuns()).toBe(false);
  });

  it("allows an explicit retry after a grant was rejected before any local launch", async () => {
    const f = fixture();
    await f.configure();
    f.rpc.executions.host.start.mockRejectedValueOnce(new Error("CONFLICT"));
    await expect(f.controller.send(origin, input)).rejects.toThrow("CONFLICT");
    await f.controller.send(origin, input);
    await tick();
    expect(f.adapter.launch).toHaveBeenCalledTimes(1);
    expect(f.dispatches).toHaveLength(1);
  });

  it("does not revoke another bot's pending launch when stopping one bot", async () => {
    const f = fixture();
    await f.configure();
    const original = f.rpc.executions.host.start.getMockImplementation()!;
    let release!: () => void;
    const barrier = new Promise<void>((resolve) => {
      release = resolve;
    });
    f.rpc.executions.host.start.mockImplementation(async (request) => {
      const grant = await original(request);
      await barrier;
      return grant;
    });
    const pending = f.controller.send(origin, input);
    await vi.waitFor(() => expect(f.rpc.executions.host.start).toHaveBeenCalled());
    await f.controller.stop(origin, { ...input, botId: "other-bot" });
    await f.controller.stop(origin, { ...input, expectedThreadId: "side" });
    release();
    await pending;
    await tick();
    expect(f.adapter.launch).toHaveBeenCalledTimes(1);
  });

  it("reconciles unacknowledged journals without an engine and uses the next verified launch", async () => {
    const f = fixture();
    await f.configure();
    await f.controller.send(origin, input);
    await f.controller.send(origin, { ...input, clientNonce: "second" });
    await tick();
    f.setOffline(true);
    await f.controller.close();
    expect(f.processes.every((process) => process.stopped)).toBe(true);
    const journals = () => readdirSync(f.root).filter((name) => name.startsWith("run-"));
    expect(journals()).toHaveLength(2);
    f.setOffline(false);
    f.options.inspect.mockClear();
    f.rpc.executions.host.sync.mockClear();
    const restarted = new DesktopHarness(f.options);
    cleanups.push(() => restarted.close());
    const unavailable = {
      ...f.adapter,
      profile: { ...f.adapter.profile, status: "missing" as const },
      launch: vi.fn(),
    };
    f.options.inspect.mockResolvedValue(unavailable);
    await restarted.selection(origin, input);
    expect(f.options.inspect).not.toHaveBeenCalled();
    expect(f.rpc.executions.host.sync.mock.calls.map(([request]) => request.runId).sort()).toEqual([
      "run-message",
      "run-second",
    ]);
    expect(journals()).toHaveLength(0);
    expect(f.frames.map((frame) => frame.event)).toContainEqual({ type: "cancelled" });
    expect(f.adapter.launch).toHaveBeenCalledTimes(2);
    f.frames.length = 0;
    f.options.inspect.mockResolvedValue(f.adapter);
    await restarted.send(origin, { ...input, clientNonce: "fresh" });
    await tick();
    expect(unavailable.launch).not.toHaveBeenCalled();
    expect(f.adapter.launch).toHaveBeenCalledTimes(3);
  });

  it("ignores a late sync after a disconnected journal is restored", async () => {
    const f = fixture();
    await f.configure();
    const late = deferred();
    const restored = deferred();
    const sync = f.rpc.executions.host.sync;
    const original = sync.getMockImplementation()!;
    sync
      .mockImplementationOnce(async (request) => {
        const reply = await original(request);
        await late.promise;
        return { ...reply, stopped: true };
      })
      .mockImplementationOnce(async (request) => {
        await restored.promise;
        return original(request);
      });
    f.rpc.threads.subscribe.mockRejectedValueOnce({ code: "UNAUTHORIZED" });
    await f.controller.send(origin, input);
    await tick();
    expect(f.controller.hasRuns()).toBe(false);
    const replay = f.controller.selection(origin, input);
    await tick();
    expect(sync).toHaveBeenCalledTimes(2);
    late.resolve();
    await tick();
    const retained = readdirSync(f.root).some((name) => name.startsWith("run-"));
    restored.resolve();
    await replay;
    expect(retained).toBe(true);
    expect(f.controller.hasRuns()).toBe(false);
    expect(f.adapter.launch).toHaveBeenCalledOnce();
  });

  it("bounds final synchronization even when its transport ignores cancellation", async () => {
    const f = fixture();
    await f.configure();
    await f.controller.send(origin, input);
    await tick();
    f.rpc.executions.host.sync.mockImplementationOnce(() => new Promise(() => {}));
    vi.useFakeTimers();
    try {
      const closing = f.controller.close();
      await vi.advanceTimersByTimeAsync(5000);
      await closing;
      expect(f.processes[0]!.stopped).toBe(true);
      expect(readdirSync(f.root).some((name) => name.startsWith("run-"))).toBe(true);
    } finally {
      vi.useRealTimers();
    }
  });
  it("keeps credentials and run proofs out of the renderer and launches a nonce once", async () => {
    const f = fixture();
    await f.configure();
    const receipts = await Promise.all([
      f.controller.send(origin, input),
      f.controller.send(origin, input),
    ]);
    await tick();
    expect(receipts[0]).toEqual({ runId: "run-message", taskId: "task", seq: 1 });
    expect(receipts[1]).toEqual(receipts[0]);
    expect(f.adapter.launch).toHaveBeenCalledTimes(1);
    expect(f.dispatches).toHaveLength(1);
    expect(f.dispatches[0]).toMatchObject({
      prompt: input.text,
      instructions: "Server instructions",
    });
    expect(f.rpc.executions.host.start.mock.calls[0]![0].token).toHaveLength(64);
    const metadata = readdirSync(f.root).filter((name) => name.startsWith("run-"));
    expect(metadata).toHaveLength(1);
    expect(readFileSync(path.join(f.root, metadata[0]!), "utf8")).not.toContain(input.text);
    f.emitters.get("run-message")!({ type: "text", text: "Native output" });
    f.emitters.get("run-message")!({ type: "completed" });
    await vi.waitFor(() =>
      expect(f.frames.some((frame) => frame.event.type === "completed")).toBe(true),
    );
    expect(f.processes[0]!.stopped).toBe(true);
    await f.controller.send(origin, input);
    await tick();
    expect(f.controller.hasRuns()).toBe(false);
    expect(f.adapter.launch).toHaveBeenCalledOnce();
  });

  it("releases a completed run ID without forwarding its old tools to another server", async () => {
    const f = fixture();
    await f.configure();
    await f.controller.send(origin, input);
    await tick();
    const oldTool = f.processes[0]!.platformTool!;
    f.emitters.get("run-message")!({ type: "completed" });
    await tick();
    expect(f.controller.hasRuns()).toBe(false);
    const other = "https://another.example.test";
    f.setOrigin(other);
    f.frames.length = 0;
    await f.controller.configure(other, { ...input, profileId: f.adapter.profile.id });
    await f.controller.send(other, input);
    await tick();
    expect(f.adapter.launch).toHaveBeenCalledTimes(2);
    expect(f.controller.hasRuns()).toBe(true);
    await expect(oldTool("late", "find_tool", {})).rejects.toThrow("stopped");
    expect(f.rpc.executions.host.tool).not.toHaveBeenCalled();
  });

  it("allows a former owner to clear but not change a device selection", async () => {
    const f = fixture();
    const selected = await f.configure();
    f.rpc.bots.get.mockResolvedValue({ id: "bot", name: "Notes", ownerId: "other" });
    f.options.inspect.mockClear();
    await expect(f.configure("computer")).rejects.toThrow("owner");
    expect(f.options.inspect).not.toHaveBeenCalled();
    expect(await f.controller.selection(origin, input)).toEqual(selected);
    await f.controller.configure(origin, { ...input, profileId: null });
    expect(await f.controller.selection(origin, input)).toBeNull();
  });

  it("requires native consent and isolates the selected workspace by server and signed-in user", async () => {
    const f = fixture();
    f.options.confirm.mockResolvedValueOnce(false);
    expect(await f.configure()).toBe(null);
    await expect(f.controller.send(origin, input)).rejects.toThrow("Choose a local workspace");
    await f.configure();
    f.setAccount("another-user");
    expect(await f.controller.selection(origin, input)).toBe(null);
    await expect(f.controller.send(origin, input)).rejects.toThrow("Choose a local workspace");
    f.setOrigin("https://another.example.test");
    await expect(f.controller.profiles(origin, input)).rejects.toThrow("Local agent unavailable");
    expect(f.adapter.launch).not.toHaveBeenCalled();
  });

  it("refuses device changes under a Space model lock but allows clearing the selection", async () => {
    const f = fixture();
    const selected = await f.configure();
    f.rpc.spacePolicy.get.mockResolvedValue({
      model: { provider: "managed", modelId: "fixture-model" },
    });
    const scope = { spaceId: input.spaceId, botId: input.botId };
    await expect(
      f.controller.configure(origin, {
        ...scope,
        profileId: f.adapter.profile.id,
        model: "fixture-model",
      }),
    ).rejects.toThrow("Space");
    expect(await f.controller.selection(origin, scope)).toEqual(selected);
    await f.controller.configure(origin, { ...scope, profileId: null });
    await expect(f.configure()).rejects.toThrow("Space");
    expect(await f.controller.selection(origin, scope)).toBeNull();
  });

  it("sends the selected device model after restart using the original folder grant", async () => {
    const f = fixture();
    const initial = await f.configure();
    await f.controller.configure(origin, {
      ...input,
      profileId: initial!.profileId,
      model: "fixture-model",
    });
    const restarted = new DesktopHarness(f.options);
    cleanups.push(() => restarted.close());
    await restarted.send(origin, input);
    expect(f.dispatches[0]?.model).toBe("fixture-model");
    expect(f.options.chooseDirectory).toHaveBeenCalledOnce();
    expect(f.options.confirm).toHaveBeenCalledOnce();
  });

  it("asks once before upgrading a saved folder grant, including after a declined send", async () => {
    const f = fixture();
    await f.configure();
    const file = path.join(f.root, "settings.json");
    const state = JSON.parse(readFileSync(file, "utf8"));
    for (const saved of Object.values(state.selections) as { fullDeviceAccess?: true }[])
      delete saved.fullDeviceAccess;
    writeFileSync(file, JSON.stringify(state));
    const restarted = new DesktopHarness(f.options);
    cleanups.push(() => restarted.close());
    f.options.confirm.mockClear().mockResolvedValueOnce(false);
    await expect(restarted.send(origin, input)).rejects.toThrow("access declined");
    expect(f.adapter.launch).not.toHaveBeenCalled();
    expect(f.rpc.executions.host.start).not.toHaveBeenCalled();
    await restarted.send(origin, input);
    expect(f.adapter.launch).toHaveBeenCalledWith(expect.any(String), "this-device");
    expect(JSON.parse(readFileSync(file, "utf8")).selections).toMatchObject({
      [Object.keys(state.selections)[0]!]: { fullDeviceAccess: true },
    });
    expect(f.options.confirm).toHaveBeenCalledTimes(2);
  });

  it("cancels on disconnect and reconciles a journal after restart without replaying the prompt", async () => {
    const f = fixture();
    await f.configure();
    await f.controller.send(origin, input);
    await tick();
    f.setOffline(true);
    f.emitters.get("run-message")!({ type: "text", text: "Durable partial output" });
    await vi.waitFor(() => expect(f.processes[0]!.stopped).toBe(true));
    await f.controller.close();
    f.setOffline(false);
    const restarted = new DesktopHarness(f.options);
    cleanups.push(() => restarted.close());
    await restarted.profiles(origin, { spaceId: "space" });
    expect(f.adapter.launch).toHaveBeenCalledTimes(1);
    expect(f.frames.map((frame) => frame.event.type)).toContain("cancelled");
    expect(f.frames.some((frame) => frame.event.type === "text")).toBe(true);
    expect(readdirSync(f.root).some((name) => name.startsWith("run-"))).toBe(false);
  });

  it("stops before logout and never gives another account an old approval", async () => {
    const f = fixture();
    await f.configure();
    await f.controller.send(origin, input);
    await tick();
    expect(f.controller.ownsRun(origin, { runId: "run-message" })).toBe(true);
    expect(f.controller.ownsRun(origin, { runId: "other-run" })).toBe(false);
    expect(f.controller.ownsRun("https://other.example.test", { runId: "run-message" })).toBe(
      false,
    );
    f.setAccount("another-user");
    await expect(
      f.controller.answer(origin, { runId: "run-message", messageId: "ask", answer: "allow" }),
    ).rejects.toThrow("scope changed");
    expect(f.rpc.executions.host.answer).not.toHaveBeenCalled();
    f.setAccount("user");
    await f.controller.disconnectedWindow();
    expect(f.processes[0]!.stopped).toBe(true);
    expect(f.controller.hasRuns()).toBe(false);
    expect(f.controller.ownsRun(origin, { runId: "run-message" })).toBe(false);
  });

  it("keeps older servers on their existing tool set", async () => {
    const f = fixture(false);
    await f.configure();
    await f.controller.send(origin, input);
    await tick();
    expect(f.processes[0]!.platformTool).toBeUndefined();
  });

  it.each(["workspace", "computer"] as const)(
    "waits for the matching platform answer on %s",
    async (target) => {
      const f = fixture();
      await f.configure(target);
      const { runId } = await f.controller.send(origin, input);
      await tick();
      const { tool, sync } = f.rpc.executions.host;
      const pendingApproval = "platform:edit";
      tool.mockResolvedValueOnce({ result: "pending", pendingApproval });
      const invoke = f.processes[0]!.platformTool!;
      const args = { name: "save_page", arguments: { pageId: "shared", title: "Plan" } };
      const result = invoke("edit", "use_tool", args);
      await tick();
      expect(tool).toHaveBeenCalledTimes(1);
      const original = sync.getMockImplementation()!;
      sync.mockImplementationOnce(async (request) => ({
        ...(await original(request)),
        answers: [{ requestId: pendingApproval, answer: "allow" }],
      }));
      await f.controller.answer(origin, { runId, messageId: "permission", answer: "allow" });
      await expect(result).resolves.toBe('{"written":true}');
      expect(tool).toHaveBeenLastCalledWith(
        expect.objectContaining({
          runId,
          id: "edit",
          call: { name: "use_tool", input: args, resumeApproval: pendingApproval },
        }),
        expect.anything(),
      );
      tool.mockResolvedValueOnce({ result: "pending", pendingApproval: "platform:next" });
      const stopped = expect(invoke("next", "use_tool", args)).rejects.toThrow();
      await tick();
      await f.controller.stop(origin, input);
      await stopped;
      expect(tool).toHaveBeenCalledTimes(3);
    },
  );

  it("ignores an approval already in flight when Stop revokes a tool", async () => {
    const f = fixture();
    await f.configure();
    const { runId } = await f.controller.send(origin, input);
    await tick();
    const { tool, sync } = f.rpc.executions.host;
    const pendingApproval = "platform:edit";
    tool.mockResolvedValueOnce({ result: "pending", pendingApproval });
    const result = expect(
      f.processes[0]!.platformTool!("edit", "use_tool", {
        name: "save_page",
        arguments: { pageId: "shared", title: "Plan" },
      }),
    ).rejects.toThrow();
    await tick();
    const started = deferred();
    const release = deferred();
    const original = sync.getMockImplementation()!;
    sync.mockImplementationOnce(async (request) => {
      const ack = await original(request);
      started.resolve();
      await release.promise;
      return { ...ack, answers: [{ requestId: pendingApproval, answer: "allow" }] };
    });
    const answering = f.controller.answer(origin, {
      runId,
      messageId: "approval",
      answer: "allow",
    });
    await started.promise;
    const stopping = f.controller.stop(origin, input);
    await vi.waitFor(() => expect(f.processes[0]?.stopped).toBe(true));
    release.resolve();
    await Promise.all([answering, stopping, result]);
    expect(tool).toHaveBeenCalledTimes(1);
    expect(f.frames.at(-1)?.event.type).toBe("cancelled");
  });

  it("uses a private read-only scratch area and grants only the selected remote computer's tools", async () => {
    const f = fixture();
    const selection = await f.configure("computer");
    expect(f.options.chooseDirectory).not.toHaveBeenCalled();
    expect(selection?.workspace).toContain(`${path.sep}scratch${path.sep}`);
    await f.controller.send(origin, input);
    await tick();
    const tools = f.processes[0]!.externalTools!;
    expect(tools.permissions).toBe("fixture-read-only");
    expect(
      await tools.invoke("operation", "computer_write_file", {
        path: "result.txt",
        text: "result",
      }),
    ).toBe('{"written":true}');
    expect(f.rpc.executions.host.tool).toHaveBeenCalledWith(
      expect.objectContaining({ runId: "run-message", id: "operation" }),
      expect.anything(),
    );
    await f.controller.stop(origin, input);
    await expect(
      tools.invoke("late", "computer_write_file", { path: "late.txt", text: "late" }),
    ).rejects.toThrow("stopped");
  });

  it("rejects renderer-supplied executable paths, scopes and run proofs", () => {
    expect(
      hostIpcSchemas.send.safeParse({ ...input, executable: "/untrusted/program" }).success,
    ).toBe(false);
    expect(
      hostIpcSchemas.answer.safeParse({
        runId: "run",
        messageId: "message",
        answer: "allow",
        token: "renderer-proof",
      }).success,
    ).toBe(false);
    expect(
      hostIpcSchemas.configure.safeParse({ ...input, profileId: "profile", userId: "other" })
        .success,
    ).toBe(false);
  });

  it("shares shutdown and keeps Quit blocked until process cleanup is confirmed", async () => {
    const f = fixture();
    await f.configure();
    await f.controller.send(origin, input);
    await tick();
    const original = f.processes[0]!.stop.bind(f.processes[0]);
    let release!: () => void;
    f.processes[0]!.stop = async () => {
      await new Promise<void>((resolve) => {
        release = resolve;
      });
      await original();
    };
    const closing = f.controller.close();
    expect(f.controller.close()).toBe(closing);
    await tick();
    expect(f.controller.hasRuns()).toBe(true);
    release();
    await closing;
    expect(f.controller.hasRuns()).toBe(false);
  });
});
