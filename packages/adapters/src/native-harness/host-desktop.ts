import { createHash, createHmac, randomBytes, randomUUID } from "node:crypto";
import {
  chmodSync,
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { realpath } from "node:fs/promises";
import path from "node:path";
import { createORPCClient } from "@orpc/client";
import { RPCLink } from "@orpc/client/fetch";
import type { ContractRouterClient } from "@orpc/contract";
import type { AppContract, DesktopHostSelection, HostIpcInput } from "@rakazo/contracts";
import {
  HostComputerCallSchema,
  HostPlatformCallSchema,
  hostComputerTools,
} from "@rakazo/contracts";
import { deadlineSignal, settleWithTimeout } from "@rakazo/core";
import type { ExecutionProfileAdmission } from "@rakazo/native-runtime/service";
import { NativeHarnessExecutionService } from "@rakazo/native-runtime/service";
import type { NativeExecutionControl, NativeExecutionScope } from "@rakazo/native-runtime/types";
import { z } from "zod";
import type { HostHarnessAdapter } from "./host-adapter.js";
import { inspectHostHarness, resolveHostExecutable } from "./host-adapter.js";
import { launchHostProcess } from "./host-process.js";
import { probeMacosHostOwnership } from "./host-process-macos.js";
import { hostProcessOwnershipAvailable } from "./host-process-owner.js";

export {
  hostProcessOwnershipAvailable,
  inspectHostHarness,
  launchHostProcess,
  probeMacosHostOwnership,
  resolveHostExecutable,
};

type Client = ContractRouterClient<AppContract>;
const key = (value: unknown) => createHash("sha256").update(JSON.stringify(value)).digest("hex");
const selectionSchema = z.object({
  profileId: z.string(),
  workspace: z.string(),
  target: z.enum(["workspace", "computer"]),
  model: z.string().optional(),
  fullDeviceAccess: z.literal(true).optional(),
});
const stateSchema = z.object({
  installationId: z.string(),
  seed: z.string(),
  selections: z.record(z.string(), selectionSchema),
});
const metaSchema = z.object({
  origin: z.string().url(),
  userId: z.string(),
  spaceId: z.string(),
  botId: z.string(),
  runId: z.string(),
  taskId: z.string(),
  threadId: z.string(),
  sideThreadId: z.string().optional(),
  clientNonce: z.string(),
  version: z.string(),
  identity: z.string(),
  selection: selectionSchema,
  cursor: z.number().int(),
  after: z.number().int(),
  leaseExpiresAt: z.string(),
});
type Metadata = z.infer<typeof metaSchema>;
interface Intent {
  origin: string;
  spaceId: string;
  botId: string;
  expectedThreadId?: string;
  abort: AbortController;
}
interface Active {
  meta: Metadata;
  rpc: Client;
  service: NativeHarnessExecutionService;
  control: NativeExecutionControl;
  token: string;
  abort: AbortController;
  approvals: Map<string, () => void>;
  heartbeat?: NodeJS.Timeout;
  retry?: NodeJS.Timeout;
  textFlush?: NodeJS.Timeout;
  pumping?: Promise<void>;
  dirty: boolean;
  finished: boolean;
}
interface DesktopHarnessOptions {
  root: string;
  currentOrigin(): string | null;
  fetch: typeof fetch;
  chooseDirectory(): Promise<string | null>;
  confirm(input: {
    botName: string;
    origin: string;
    workspace: string;
    target: "workspace" | "computer";
  }): Promise<boolean>;
  inspect?: typeof inspectHostHarness;
  client?: (origin: string, spaceId: string) => Client;
}

/** Private main-process state. The renderer never receives a run grant, CLI path or account. */
export class DesktopHarness {
  private readonly state: z.infer<typeof stateSchema>;
  private readonly services = new Map<string, NativeHarnessExecutionService>();
  private readonly runs = new Map<string, Active>();
  private readonly restoring = new Set<string>();
  private readonly pending = new Set<Intent>();
  private readonly dispatches = new Map<string, ReturnType<DesktopHarness["dispatch"]>>();
  private closing = false;
  private closed = false;
  private shutdown?: Promise<void>;
  constructor(private readonly options: DesktopHarnessOptions) {
    mkdirSync(options.root, { recursive: true, mode: 0o700 });
    const file = path.join(options.root, "settings.json");
    this.state = existsSync(file)
      ? stateSchema.parse(JSON.parse(readFileSync(file, "utf8")))
      : { installationId: randomUUID(), seed: randomBytes(32).toString("hex"), selections: {} };
    this.saveState();
  }
  private write(file: string, data: unknown) {
    writeFileSync(`${file}.tmp`, JSON.stringify(data), { mode: 0o600 });
    chmodSync(`${file}.tmp`, 0o600);
    renameSync(`${file}.tmp`, file);
  }
  private saveState() {
    this.write(path.join(this.options.root, "settings.json"), this.state);
  }
  private metaFile(runId: string) {
    return path.join(this.options.root, `run-${key(runId)}.json`);
  }
  private saveRun(run: Active) {
    this.write(this.metaFile(run.meta.runId), run.meta);
  }
  private client(origin: string, spaceId: string): Client {
    if (this.options.client) return this.options.client(origin, spaceId);
    return createORPCClient(
      new RPCLink({
        url: `${origin}/rpc`,
        fetch: async (input, init) => {
          if (this.options.currentOrigin() !== origin || this.closed)
            throw new Error("Local execution disconnected");
          const request = new Request(input, init);
          const headers = new Headers(request.headers);
          headers.set("x-rakazo-space-id", spaceId);
          headers.set("origin", origin);
          // Re-authenticate through the window's server session on every call and stream.
          return this.options.fetch(new Request(request, { headers, credentials: "include" }));
        },
      }),
    );
  }
  private async owner(origin: string, spaceId: string) {
    if (origin !== this.options.currentOrigin() || this.closing || this.closed)
      throw new Error("Local agent unavailable");
    const rpc = this.client(origin, spaceId);
    const me = await rpc.me();
    if (me.spaceId !== spaceId) throw new Error("Space unavailable");
    return { rpc, userId: me.userId, spaceId };
  }
  private intent(
    origin: string,
    input: { spaceId: string; botId: string; expectedThreadId?: string },
  ) {
    const intent = {
      origin,
      spaceId: input.spaceId,
      botId: input.botId,
      expectedThreadId: input.expectedThreadId,
      abort: new AbortController(),
    };
    this.assertIntent(intent);
    this.pending.add(intent);
    return intent;
  }
  private assertIntent(intent: Intent) {
    if (
      intent.abort.signal.aborted ||
      this.closing ||
      this.options.currentOrigin() !== intent.origin
    )
      throw new Error("Local execution disconnected");
  }
  private revoke(
    origin?: string,
    input?: { spaceId: string; botId: string; expectedThreadId?: string | null },
  ) {
    for (const intent of this.pending)
      if (
        !input ||
        (intent.origin === origin &&
          intent.spaceId === input.spaceId &&
          intent.botId === input.botId &&
          (input.expectedThreadId == null ||
            !intent.expectedThreadId ||
            intent.expectedThreadId === input.expectedThreadId))
      )
        intent.abort.abort();
  }
  private selectionKey(origin: string, userId: string, spaceId: string, botId: string) {
    return key([origin, userId, spaceId, botId]);
  }
  private profileId(selection: DesktopHostSelection, identity: string) {
    return key([
      selection.profileId,
      selection.workspace,
      selection.target,
      selection.model ?? null,
      identity,
    ]);
  }
  private scope(meta: Metadata): NativeExecutionScope {
    return {
      spaceId: meta.spaceId,
      userId: meta.userId,
      botId: meta.botId,
      threadId: meta.threadId,
      computerId: this.state.installationId,
      profileId: this.profileId(meta.selection, meta.identity),
      revision: 1,
    };
  }
  private proof(meta: Pick<Metadata, "origin" | "userId" | "spaceId" | "botId" | "clientNonce">) {
    return createHmac("sha256", this.state.seed)
      .update(
        JSON.stringify([meta.origin, meta.userId, meta.spaceId, meta.botId, meta.clientNonce]),
      )
      .digest("hex");
  }
  private admission(
    meta: Metadata,
    adapter: HostHarnessAdapter,
    intent: Intent,
    platformTools?: boolean,
  ): ExecutionProfileAdmission {
    const { workspace, target } = meta.selection;
    return {
      id: this.profileId(meta.selection, meta.identity),
      revision: 1,
      spaceId: meta.spaceId,
      userId: meta.userId,
      computerId: this.state.installationId,
      engineVersion: meta.version,
      driver: adapter.driver,
      launch: async ({ runId }) => {
        this.assertIntent(intent);
        // A restored journal can have the same run ID but never inherits this launch.
        const active = () => {
          const run = this.runs.get(runId);
          if (!run || run.abort !== intent.abort || run.abort.signal.aborted)
            throw new Error("Local execution stopped");
          return run;
        };
        const process = await adapter.launch(
          workspace,
          target === "computer"
            ? {
                specs: hostComputerTools,
                invoke: async (id, name, input) => {
                  const run = active();
                  const call = HostComputerCallSchema.parse({ name, input });
                  return (
                    await run.rpc.executions.host.tool(
                      { runId: run.meta.runId, token: run.token, id, call },
                      { signal: deadlineSignal(60_000, run.abort.signal) },
                    )
                  ).result;
                },
              }
            : "this-device",
        );
        if (platformTools)
          process.platformTool = async (id, name, input) =>
            this.platformTool(active(), id, name, input);
        return process;
      },
    };
  }
  private service(meta: Metadata) {
    const id = key([
      meta.origin,
      meta.userId,
      meta.spaceId,
      this.profileId(meta.selection, meta.identity),
      meta.version,
    ]);
    let service = this.services.get(id);
    if (!service) {
      service = new NativeHarnessExecutionService(
        path.join(this.options.root, "journals", id),
        undefined,
        (runId, frame) => {
          const run = this.runs.get(runId);
          if (!run || run.service !== service || run.dirty || run.finished || this.closing) return;
          const flush = () => {
            run.dirty = true;
            queueMicrotask(() => void this.pump(run));
          };
          if (frame.event.type === "text") {
            // Bound the wait from the first token even if the CLI never pauses.
            run.textFlush ??= setTimeout(flush, 125);
          } else {
            flush();
          }
        },
      );
      if (!this.closed) this.services.set(id, service);
    }
    return service;
  }
  private async restore(origin: string, userId: string, spaceId: string) {
    const scopeKey = key([origin, userId, spaceId]);
    if (this.restoring.has(scopeKey)) return;
    this.restoring.add(scopeKey);
    try {
      for (const file of readdirSync(this.options.root)) {
        if (!/^run-[a-f0-9]{64}\.json$/.test(file)) continue;
        const meta = metaSchema.parse(
          JSON.parse(readFileSync(path.join(this.options.root, file), "utf8")),
        );
        if (
          meta.origin !== origin ||
          meta.userId !== userId ||
          meta.spaceId !== spaceId ||
          this.runs.has(meta.runId)
        )
          continue;
        if (this.closing) return;
        const service = this.service(meta);
        const snapshot = service.recover(meta.runId, this.scope(meta));
        if (!snapshot) {
          rmSync(path.join(this.options.root, file));
          continue;
        }
        const run = this.entry(meta, service, snapshot.generation);
        this.runs.set(meta.runId, run);
        await this.pump(run);
      }
    } finally {
      this.restoring.delete(scopeKey);
    }
  }
  private entry(
    meta: Metadata,
    service: NativeHarnessExecutionService,
    generation: string,
    abort = new AbortController(),
  ): Active {
    return {
      meta,
      service,
      rpc: this.client(meta.origin, meta.spaceId),
      control: { runId: meta.runId, scope: this.scope(meta), generation, fence: 1 },
      token: this.proof(meta),
      approvals: new Map(),
      abort,
      dirty: true,
      finished: false,
    };
  }
  async profiles(origin: string, input: HostIpcInput<"profiles">) {
    const { userId } = await this.owner(origin, input.spaceId);
    await this.restore(origin, userId, input.spaceId);
    return [(await (this.options.inspect ?? inspectHostHarness)(true)).profile];
  }
  async selection(origin: string, input: HostIpcInput<"selection">) {
    const { userId } = await this.owner(origin, input.spaceId);
    await this.restore(origin, userId, input.spaceId);
    return (
      this.state.selections[this.selectionKey(origin, userId, input.spaceId, input.botId)] ?? null
    );
  }
  async configure(origin: string, input: HostIpcInput<"configure">) {
    this.revoke(origin, input);
    const intent = this.intent(origin, input);
    try {
      const { rpc, userId } = await this.owner(origin, input.spaceId);
      const bot = await rpc.bots.get({ botId: input.botId });
      this.assertIntent(intent);
      const id = this.selectionKey(origin, userId, input.spaceId, input.botId);
      const assertIdle = () => {
        if (
          [...this.runs.values()].some(
            (run) =>
              !run.finished &&
              run.meta.origin === origin &&
              run.meta.spaceId === input.spaceId &&
              run.meta.botId === input.botId,
          )
        )
          throw new Error("Stop the current local task before changing its agent");
      };
      assertIdle();
      if (input.profileId === null) {
        delete this.state.selections[id];
        this.saveState();
        return null;
      }
      if (bot.ownerId !== userId) throw new Error("Only the bot owner can choose a local agent");
      const saveSelection = async (selection: DesktopHostSelection) => {
        const [owner, policy] = await Promise.all([
          this.owner(origin, input.spaceId),
          rpc.spacePolicy.get(),
        ]);
        if (owner.userId !== userId) throw new Error("Local execution scope changed");
        this.assertIntent(intent);
        assertIdle();
        if (policy.model) throw new Error("This Space's owner chose the model for every bot");
        this.state.selections[id] = selection;
        this.saveState();
        return selection;
      };
      const adapter = await (this.options.inspect ?? inspectHostHarness)(
        typeof input.model === "string",
      );
      this.assertIntent(intent);
      if (adapter.profile.id !== input.profileId || adapter.profile.status !== "ready")
        throw new Error("Local agent unavailable");
      const current = this.state.selections[id];
      if (input.model !== undefined) {
        if (!current || current.profileId !== input.profileId || input.target !== undefined)
          throw new Error("Choose a local agent first");
        if (input.model !== null && !adapter.profile.models?.some(({ id }) => id === input.model))
          throw new Error("Model unavailable");
        return await saveSelection({ ...current, model: input.model ?? undefined });
      }
      const target = input.target ?? current?.target ?? "workspace";
      const scratch = path.join(this.options.root, "scratch", id);
      if (target === "computer") mkdirSync(scratch, { recursive: true, mode: 0o700 });
      const picked = target === "computer" ? scratch : await this.options.chooseDirectory();
      this.assertIntent(intent);
      if (!picked) return this.state.selections[id] ?? null;
      const workspace = await realpath(picked);
      if (!(await this.options.confirm({ origin, workspace, target, botName: bot.name })))
        return this.state.selections[id] ?? null;
      return await saveSelection({
        profileId: input.profileId,
        workspace,
        target,
        ...(current?.model && current.profileId === input.profileId
          ? { model: current.model }
          : {}),
        ...(target === "workspace" ? { fullDeviceAccess: true as const } : {}),
      });
    } finally {
      this.pending.delete(intent);
    }
  }
  async send(origin: string, input: HostIpcInput<"send">) {
    const intent = this.intent(origin, input);
    try {
      const { rpc, userId } = await this.owner(origin, input.spaceId);
      this.assertIntent(intent);
      const id = key([
        origin,
        userId,
        input.spaceId,
        input.botId,
        input.expectedThreadId,
        input.clientNonce,
      ]);
      const previous = this.dispatches.get(id);
      if (previous) return await previous;
      const dispatch = this.dispatch(intent, rpc, userId, input).finally(() =>
        this.dispatches.delete(id),
      );
      this.dispatches.set(id, dispatch);
      return await dispatch;
    } finally {
      this.pending.delete(intent);
    }
  }
  private async dispatch(intent: Intent, rpc: Client, userId: string, input: HostIpcInput<"send">) {
    const { origin } = intent;
    const scope = this.selectionKey(origin, userId, input.spaceId, input.botId);
    const selection = this.state.selections[scope];
    if (!selection) throw new Error("Choose a local workspace first");
    if (selection.target === "workspace" && !selection.fullDeviceAccess) {
      const bot = await rpc.bots.get({ botId: input.botId });
      this.assertIntent(intent);
      if (
        !(await this.options.confirm({
          origin,
          workspace: selection.workspace,
          target: selection.target,
          botName: bot.name,
        }))
      )
        throw new Error("Local computer access declined");
      if (
        (await this.owner(origin, input.spaceId)).userId !== userId ||
        this.state.selections[scope] !== selection
      )
        throw new Error("Local execution scope changed");
      this.assertIntent(intent);
      selection.fullDeviceAccess = true;
      this.saveState();
    }
    const adapter = await (this.options.inspect ?? inspectHostHarness)();
    this.assertIntent(intent);
    if (this.state.selections[scope] !== selection)
      throw new Error("Local execution scope changed");
    if (
      adapter.profile.status !== "ready" ||
      adapter.profile.id !== selection.profileId ||
      !adapter.version ||
      !adapter.identity
    )
      throw new Error("Local agent unavailable");
    // Keep the proof input in the journal so older runs still reconcile with their original proof.
    const proofNonce = key([input.expectedThreadId, input.clientNonce]);
    const grant = await rpc.executions.host.start(
      {
        chat: {
          botId: input.botId,
          expectedThreadId: input.expectedThreadId,
          sideThreadId: input.sideThreadId,
        },
        text: input.text,
        clientNonce: input.clientNonce,
        token: this.proof({ ...input, origin, userId, clientNonce: proofNonce }),
        installationId: this.state.installationId,
        profileId: this.profileId(selection, adapter.identity),
        revision: 1,
        platformTools: true,
        engineVersion: adapter.version,
        target: selection.target,
        ...(selection.model ? { model: selection.model } : {}),
      },
      { signal: deadlineSignal(20_000, intent.abort.signal) },
    );
    if (
      grant.userId !== userId ||
      grant.spaceId !== input.spaceId ||
      grant.threadId !== input.expectedThreadId
    )
      throw new Error("Local execution scope changed");
    if (grant.stopped || this.runs.has(grant.runId))
      return { runId: grant.runId, taskId: grant.taskId, seq: grant.seq };
    const meta: Metadata = {
      botId: input.botId,
      spaceId: input.spaceId,
      clientNonce: proofNonce,
      origin,
      userId,
      runId: grant.runId,
      taskId: grant.taskId,
      threadId: grant.threadId,
      sideThreadId: input.sideThreadId,
      version: adapter.version,
      identity: adapter.identity,
      selection,
      cursor: grant.cursor,
      after: 0,
      leaseExpiresAt: grant.leaseExpiresAt,
    };
    const service = this.service(meta);
    // Persist dispatch identity before the journal starts. Recovery never dispatches it again.
    this.write(this.metaFile(meta.runId), meta);
    try {
      this.assertIntent(intent);
      if ((await this.owner(origin, input.spaceId)).userId !== userId)
        throw new Error("Local execution scope changed");
      this.assertIntent(intent);
      if (
        this.state.selections[this.selectionKey(origin, userId, input.spaceId, input.botId)] !==
        selection
      )
        throw new Error("Local execution scope changed");
    } catch (error) {
      await service.stop({ runId: grant.runId, scope: this.scope(meta), fence: 1 });
      if (this.closed || this.runs.has(meta.runId)) throw error;
      const snapshot = service.recover(meta.runId, this.scope(meta))!;
      const run = this.entry(meta, service, snapshot.generation);
      this.runs.set(meta.runId, run);
      if (!this.closing) await this.pump(run);
      throw error;
    }
    // Journal recovery needs no executable. Each new launch uses the adapter just verified.
    const snapshot = await service.start(
      this.admission(meta, adapter, intent, grant.platformTools),
      {
        runId: grant.runId,
        scope: this.scope(meta),
        fence: 1,
        leaseExpiresAt: grant.leaseExpiresAt,
        instructions: grant.instructions,
        prompt: input.text,
        context: grant.context,
        session: grant.session,
        ...(selection.model ? { model: selection.model } : {}),
      },
    );
    if (this.closed || this.runs.has(meta.runId))
      return { runId: grant.runId, taskId: grant.taskId, seq: grant.seq };
    const run = this.entry(meta, service, snapshot.generation, intent.abort);
    this.runs.set(meta.runId, run);
    run.heartbeat = setInterval(() => {
      run.dirty = true;
      void this.pump(run);
    }, 30_000);
    run.heartbeat.unref();
    void this.listen(run);
    // Clearing the parent deletes the side chat and its stream of events.
    if (run.meta.sideThreadId && grant.parent) void this.listen(run, grant.parent);
    void this.pump(run);
    return { runId: grant.runId, taskId: grant.taskId, seq: grant.seq };
  }
  private async listen(run: Active, parent?: { threadId: string; cursor: number }) {
    try {
      const stream = await run.rpc.threads.subscribe(
        {
          botId: run.meta.botId,
          sideThreadId: parent ? undefined : run.meta.sideThreadId,
          cursor: parent?.cursor ?? run.meta.cursor,
        },
        { signal: run.abort.signal },
      );
      for await (const event of stream) {
        if (run.finished) break;
        if (event.threadId !== (parent?.threadId ?? run.meta.threadId)) continue;
        if (parent && event.type !== "thread.cleared") continue;
        if (!parent) run.meta.cursor = event.seq;
        if (
          event.type === "thread.cleared" ||
          (event.runId === run.meta.runId &&
            ["run.cancelled", "run.failed", "run.completed"].includes(event.type))
        ) {
          await this.cancel(run);
          run.dirty = true;
          await this.pump(run);
        } else if (event.type === "thread.message.updated") {
          run.dirty = true;
          await this.pump(run);
        }
      }
      if (!run.finished) throw new Error("Execution stream ended");
    } catch (error) {
      if (!run.finished && !this.closing && !run.abort.signal.aborted)
        await this.disconnected(run, error);
    }
  }
  private async platformTool(run: Active, id: string, name: string, input: unknown) {
    const { runId } = run.meta;
    const call = HostPlatformCallSchema.parse({ name, input });
    const invoke = (resumeApproval?: string) =>
      run.rpc.executions.host.tool(
        { runId, token: run.token, id, call: { ...call, resumeApproval } },
        { signal: deadlineSignal(60_000, run.abort.signal) },
      );
    const { result, pendingApproval } = await invoke();
    if (!pendingApproval) return result;
    // The desktop keeps its lease and services Stop while the server waits for the owner.
    const { signal } = run.abort;
    signal.throwIfAborted();
    if (run.approvals.has(pendingApproval)) throw new Error("Duplicate approval request");
    await new Promise<void>((resolve, reject) => {
      const stop = () => reject(signal.reason);
      signal.addEventListener("abort", stop, { once: true });
      run.approvals.set(pendingApproval, () => {
        signal.removeEventListener("abort", stop);
        resolve();
      });
      run.dirty = true;
      void this.pump(run);
    }).finally(() => run.approvals.delete(pendingApproval));
    signal.throwIfAborted();
    return (await invoke(pendingApproval)).result;
  }
  private async pump(run: Active, shutdown?: AbortSignal): Promise<void> {
    if (run.pumping || run.finished || (this.closing && !shutdown)) return run.pumping;
    run.pumping = (async () => {
      while (run.dirty && !run.finished && (!this.closing || shutdown) && !shutdown?.aborted) {
        clearTimeout(run.textFlush);
        run.textFlush = undefined;
        run.dirty = false;
        const page = await run.service.attach({
          ...run.control,
          after: run.meta.after,
          leaseExpiresAt: run.meta.leaseExpiresAt,
        });
        const result = await run.rpc.executions.host.sync(
          { runId: run.meta.runId, token: run.token, frames: page.frames },
          { signal: deadlineSignal(15_000, shutdown) },
        );
        shutdown?.throwIfAborted();
        if (this.runs.get(run.meta.runId) !== run) break;
        if (result.after < run.meta.after || result.after > page.nextSequence)
          throw new Error("Execution acknowledgement mismatch");
        run.meta.after = result.after;
        run.meta.leaseExpiresAt = result.leaseExpiresAt;
        this.saveRun(run);
        if (result.stopped) {
          await this.cancel(run);
          this.release(run, "acknowledged");
          break;
        }
        if (page.state === "running")
          await run.service.attach({
            ...run.control,
            after: run.meta.after,
            leaseExpiresAt: result.leaseExpiresAt,
          });
        for (const answer of result.answers) {
          if (run.abort.signal.aborted) break;
          const resume = run.approvals.get(answer.requestId);
          if (resume) resume();
          else if (!answer.requestId.startsWith("platform:"))
            await run.service.respond({ ...run.control, ...answer });
        }
        if (page.frames.length === 128) run.dirty = true;
      }
    })()
      .catch((error) => {
        if (!this.closing) return this.disconnected(run, error);
      })
      .finally(() => {
        run.pumping = undefined;
        if (run.dirty && !run.finished && !this.closing && !run.abort.signal.aborted)
          queueMicrotask(() => void this.pump(run));
      });
    return run.pumping;
  }
  private cancel(run: Active) {
    // Revoke tool authority synchronously. The journal must still sync its cancellation.
    run.abort.abort();
    return run.service.cancel(run.control);
  }
  private async disconnected(run: Active, error?: unknown) {
    // An uncertain transport result authorizes event replay only, never a prompt replay.
    let stopped = false;
    try {
      await this.cancel(run);
      stopped = true;
    } catch {
      // Keep the entry live so Stop and Quit cannot claim unconfirmed process cleanup.
    }
    clearInterval(run.heartbeat);
    clearTimeout(run.textFlush);
    if (!stopped) return;
    const code = error && typeof error === "object" && "code" in error ? error.code : undefined;
    if (
      this.options.currentOrigin() !== run.meta.origin ||
      ["UNAUTHORIZED", "FORBIDDEN", "NOT_FOUND"].includes(String(code)) ||
      Date.parse(run.meta.leaseExpiresAt) <= Date.now()
    ) {
      this.release(run, "park");
      return;
    }
    if (run.finished || this.closing || run.retry) return;
    run.retry = setTimeout(() => {
      run.retry = undefined;
      run.dirty = true;
      void this.pump(run);
    }, 3_000);
    run.retry.unref();
  }
  private release(run: Active, outcome: "acknowledged" | "park") {
    run.finished = true;
    clearInterval(run.heartbeat);
    clearTimeout(run.textFlush);
    clearTimeout(run.retry);
    run.abort.abort();
    run.approvals.clear();
    if (this.runs.get(run.meta.runId) !== run) return;
    this.runs.delete(run.meta.runId);
    // Only acknowledged runs can discard the pointer to their durable journal.
    if (outcome === "acknowledged") rmSync(this.metaFile(run.meta.runId), { force: true });
  }
  private localRun(origin: string, runId: string) {
    if (this.closing || this.closed || this.options.currentOrigin() !== origin) return;
    const run = this.runs.get(runId);
    if (run && run.meta.origin === origin && !run.finished && !run.abort.signal.aborted) return run;
  }
  // A display hint only. The actual answer rechecks the account and uses the private grant.
  ownsRun(origin: string, input: HostIpcInput<"ownsRun">) {
    return Boolean(this.localRun(origin, input.runId));
  }
  async answer(origin: string, input: HostIpcInput<"answer">) {
    const run = this.localRun(origin, input.runId);
    if (!run) return false;
    const { userId } = await this.owner(origin, run.meta.spaceId);
    if (userId !== run.meta.userId) throw new Error("Local execution scope changed");
    if (this.localRun(origin, input.runId) !== run) return false;
    const result = await run.rpc.executions.host.answer({
      runId: input.runId,
      token: run.token,
      messageId: input.messageId,
      answer: input.answer,
    });
    if (!result.ok) throw new Error("The local request expired");
    run.dirty = true;
    await this.pump(run);
    return true;
  }
  async stop(origin: string, input: HostIpcInput<"stop">) {
    if (origin !== this.options.currentOrigin() || this.closed)
      throw new Error("Local agent unavailable");
    this.revoke(origin, input);
    // Cancellation uses the trusted window and stored run scope, even while offline.
    // It grants no authority to launch a process or answer a pending request.
    await Promise.all(
      [...this.runs.values()]
        .filter(
          (run) =>
            run.meta.origin === origin &&
            run.meta.spaceId === input.spaceId &&
            run.meta.botId === input.botId &&
            (input.expectedThreadId === null || run.meta.threadId === input.expectedThreadId) &&
            !run.finished,
        )
        .map(async (run) => {
          await this.cancel(run);
          run.dirty = true;
          await this.pump(run, this.closing ? AbortSignal.timeout(5000) : undefined);
        }),
    );
  }
  hasRuns() {
    return !this.closed && (this.pending.size > 0 || this.runs.size > 0);
  }
  close() {
    if (this.shutdown) return this.shutdown;
    this.closing = true;
    this.revoke();
    for (const run of this.runs.values()) {
      clearInterval(run.heartbeat);
      clearTimeout(run.textFlush);
      clearTimeout(run.retry);
      run.abort.abort();
    }
    this.shutdown = (async () => {
      await Promise.all(
        [...this.services.values()].map((service) => service.close({ cancelled: true })),
      );
      const abort = new AbortController();
      try {
        const draining = Promise.all(
          [...this.runs.values()].map(async (run) => {
            await run.pumping;
            run.dirty = true;
            await this.pump(run, abort.signal);
          }),
        );
        if ((await settleWithTimeout(draining, 5000)) === "done") await draining;
      } finally {
        abort.abort();
      }
      for (const run of this.runs.values()) this.release(run, "park");
      this.services.clear();
      this.closed = true;
    })().catch((error) => {
      this.shutdown = undefined;
      throw error;
    });
    return this.shutdown;
  }
  /** A navigation loses its old native authority immediately, before another page runs. */
  async disconnectedWindow() {
    this.revoke();
    await Promise.all(
      [...this.runs.values()]
        .filter((run) => !run.finished)
        .map(async (run) => {
          await this.cancel(run);
          run.dirty = true;
          await this.pump(run);
          if (!run.finished) this.release(run, "park");
        }),
    );
  }
}

export { hostIpcSchemas } from "@rakazo/contracts";
export * from "./host-adapter.js";
