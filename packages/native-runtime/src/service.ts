import { createHash, randomUUID } from "node:crypto";
import {
  closeSync,
  existsSync,
  fsyncSync,
  mkdirSync,
  openSync,
  readdirSync,
  writeFileSync,
} from "node:fs";
import path from "node:path";
import type { HarnessDriver, HarnessDriverFactory, HarnessProcess } from "./driver.js";
import type { JournalHeader, JournalPosition } from "./execution-journal.js";
import { isTerminal, openJournal, pageSize, readPage } from "./execution-journal.js";
import type {
  NativeExecutionControl,
  NativeExecutionEvent,
  NativeExecutionFrame,
  NativeExecutionScope,
  NativeExecutionSnapshot,
  NativeExecutionStart,
} from "./types.js";

export interface ExecutionProfileAdmission {
  id: string;
  revision: number;
  spaceId: string;
  userId: string;
  computerId: string;
  engineVersion: string;
  driver: HarnessDriverFactory;
  launch(request: NativeExecutionStart): Promise<HarnessProcess>;
}

interface Archived extends JournalHeader {
  state: Exclude<NativeExecutionSnapshot["state"], "running">;
  history: JournalPosition;
}

interface Entry extends JournalHeader, JournalPosition {
  expiresAt: number;
  state: NativeExecutionSnapshot["state"];
  frames: NativeExecutionFrame[];
  sessionIds: Set<string>;
  driver?: HarnessDriver;
  process?: HarnessProcess;
  launching?: Promise<HarnessProcess>;
  timer?: NodeJS.Timeout;
  stopping?: Promise<void>;
}

const sameScope = (a: NativeExecutionScope, b: NativeExecutionScope) =>
  a.spaceId === b.spaceId &&
  a.userId === b.userId &&
  a.botId === b.botId &&
  a.threadId === b.threadId &&
  a.computerId === b.computerId &&
  a.profileId === b.profileId &&
  a.revision === b.revision;

/** Process cache backed by a private journal. A restart makes unfinished work unknown, never runnable. */
export class NativeHarnessExecutionService {
  private readonly entries = new Map<string, Entry>();
  private readonly archived = new Map<string, Archived>();
  private readonly sessions = new Map<string, string>();
  private readonly sessionScopes = new Map<string, NativeExecutionScope>();

  constructor(
    private readonly root: string,
    private readonly maxEventBytes = 4 * 1024 * 1024,
    private readonly onFrame?: (runId: string, frame: NativeExecutionFrame) => void,
  ) {
    mkdirSync(root, { recursive: true, mode: 0o700 });
    for (const file of readdirSync(root)) {
      if (!/^[a-f0-9]{64}\.jsonl$/.test(file)) continue;
      const journal = openJournal(path.join(root, file));
      if (!journal) continue;
      const { header, sessions, state, ...position } = journal;
      if (path.basename(this.file(header.runId)) !== file)
        throw new Error("execution_journal_corrupt");
      for (const id of sessions) {
        const key = this.sessionKey(header.scope, id);
        const bound = this.sessionScopes.get(key);
        if (bound && !sameScope(bound, header.scope)) throw new Error("execution_journal_corrupt");
        this.sessionScopes.set(key, header.scope);
      }
      if (state) {
        this.archived.set(header.runId, { ...header, state, history: position });
      } else {
        // Never attach an old approval to a replacement process.
        this.append(
          {
            ...header,
            ...position,
            expiresAt: 0,
            state: "failed",
            frames: [],
            sessionIds: new Set(sessions),
          },
          { type: "failed", code: "execution_process_lost" },
        );
      }
    }
  }

  private lookup(runId: string) {
    return this.entries.get(runId) ?? this.archived.get(runId);
  }

  private header({ runId, scope, fingerprint, generation, fence }: JournalHeader): JournalHeader {
    return { runId, scope, fingerprint, generation, fence };
  }

  private record(entry: Entry) {
    const line = `${JSON.stringify(this.header(entry))}\n`;
    this.write(this.file(entry.runId), line, true);
    entry.begin = Buffer.byteLength(line);
    this.entries.set(entry.runId, entry);
  }

  private file(runId: string) {
    return path.join(this.root, `${createHash("sha256").update(runId).digest("hex")}.jsonl`);
  }

  private sessionKey(scope: NativeExecutionScope, sessionId: string) {
    return JSON.stringify([scope.profileId, scope.revision, sessionId]);
  }

  private write(file: string, value: string, exclusive = false) {
    const descriptor = openSync(file, exclusive ? "wx" : "a", 0o600);
    try {
      writeFileSync(descriptor, value);
      fsyncSync(descriptor);
    } finally {
      closeSync(descriptor);
    }
    if (exclusive && process.platform !== "win32") {
      const directory = openSync(this.root, "r");
      try {
        fsyncSync(directory);
      } finally {
        closeSync(directory);
      }
    }
  }

  private leaseDate(value: string) {
    const time = Date.parse(value);
    if (!Number.isFinite(time) || time <= Date.now() || time > Date.now() + 5 * 60_000)
      throw new Error("invalid_execution_lease");
    return time;
  }

  private control(request: NativeExecutionControl) {
    const entry = this.lookup(request.runId);
    if (!entry || !sameScope(entry.scope, request.scope) || entry.generation !== request.generation)
      throw new Error("execution_not_found");
    if (request.fence < entry.fence) throw new Error("execution_fenced");
    if (entry.state === "running" && entry.expiresAt <= Date.now()) {
      void this.stopEntry(entry, "execution_lease_expired");
      throw new Error("execution_lease_expired");
    }
    entry.fence = request.fence;
    return entry;
  }

  private arm(entry: Entry) {
    clearTimeout(entry.timer);
    entry.timer = setTimeout(
      () => {
        void this.stopEntry(entry, "execution_lease_expired");
      },
      Math.max(1, entry.expiresAt - Date.now()),
    );
    entry.timer.unref();
  }

  private append(entry: Entry, event: NativeExecutionEvent) {
    const frame = { sequence: entry.count + 1, event };
    const line = `${JSON.stringify(frame)}\n`;
    if (entry.size + Buffer.byteLength(line) > this.maxEventBytes && event.type !== "failed") {
      if (isTerminal(event)) this.append(entry, { type: "failed", code: "execution_event_limit" });
      else void this.stopEntry(entry, "execution_event_limit");
      return;
    }
    if (entry.count % pageSize === 0) entry.pages[entry.count / pageSize] = entry.size;
    if (isTerminal(event)) {
      const index = { pages: entry.pages, sessions: [...entry.sessionIds], bytes: entry.size };
      const last = `${JSON.stringify({ ...frame, index })}\n`;
      this.write(this.file(entry.runId), last);
      entry.state = event.type;
      clearTimeout(entry.timer);
      for (const id of entry.sessionIds) {
        const key = this.sessionKey(entry.scope, id);
        if (this.sessions.get(key) === entry.runId) this.sessions.delete(key);
      }
      this.entries.delete(entry.runId);
      const archived: Archived = {
        ...this.header(entry),
        state: event.type,
        history: {
          begin: entry.begin,
          pages: entry.pages,
          count: frame.sequence,
          size: entry.size + Buffer.byteLength(last),
        },
      };
      this.archived.set(entry.runId, archived);
      entry.frames.length = 0;
      entry.driver = undefined;
      entry.process = undefined;
      entry.launching = undefined;
    } else {
      this.write(this.file(entry.runId), line);
      entry.size += Buffer.byteLength(line);
      entry.count++;
      entry.frames.push(frame);
    }
    this.onFrame?.(entry.runId, frame);
  }

  private stopEntry(entry: Entry, code: string) {
    return this.finish(entry, { type: "failed", code }, "automatic");
  }

  private finish(
    entry: Entry | Archived,
    event: NativeExecutionEvent,
    cancel?: "automatic" | "requested",
  ) {
    if ("history" in entry) return Promise.resolve();
    if (entry.stopping) return entry.stopping;
    // Fence controlled operations before awaiting process-tree termination.
    entry.state = "failed";
    clearTimeout(entry.timer);
    entry.stopping = (async () => {
      await entry.launching?.then(
        (process) => {
          entry.process = process;
        },
        () => undefined,
      );
      if (cancel) await entry.driver?.cancel().catch(() => undefined);
      // Background cleanup has no caller to retry a transient failure. Explicit
      // Stop and Quit must still report an unconfirmed cancellation to their caller.
      for (let attempt = 0; ; attempt++) {
        try {
          await entry.process?.stop();
          break;
        } catch (error) {
          if (cancel === "requested" || attempt === 2) throw error;
          await new Promise((resolve) => setTimeout(resolve, attempt ? 500 : 100));
        }
      }
      this.append(entry, event);
    })().catch((error) => {
      entry.stopping = undefined;
      throw error;
    });
    // Observe background cleanup failures without claiming the process stopped.
    void entry.stopping.catch(() => {});
    return entry.stopping;
  }

  private snapshot(entry: Entry | Archived, after = 0): NativeExecutionSnapshot {
    if (!("history" in entry) && entry.state === "failed" && !entry.stopping)
      throw new Error("execution_cleanup_unconfirmed");
    const count = "history" in entry ? entry.history.count : entry.count;
    if (!Number.isSafeInteger(after) || after < 0 || after > count)
      throw new Error("execution_event_gap");
    const frames =
      "history" in entry
        ? readPage(this.file(entry.runId), entry, after)
        : entry.frames.slice(after, after + pageSize);
    return {
      generation: entry.generation,
      state: entry.state,
      frames,
      nextSequence: frames.at(-1)?.sequence ?? after,
    };
  }

  /** Read a journal after restart without authorizing a replacement process or prompt. */
  recover(runId: string, scope: NativeExecutionScope): NativeExecutionSnapshot | null {
    const entry = this.lookup(runId);
    return entry && sameScope(entry.scope, scope) ? this.snapshot(entry) : null;
  }

  async start(profile: ExecutionProfileAdmission, request: NativeExecutionStart) {
    const { scope } = request;
    if (
      profile.id !== scope.profileId ||
      profile.revision !== scope.revision ||
      profile.spaceId !== scope.spaceId ||
      profile.computerId !== scope.computerId ||
      profile.userId !== scope.userId
    )
      throw new Error("execution_not_authorized");
    const expiresAt = this.leaseDate(request.leaseExpiresAt);
    const fingerprint = createHash("sha256")
      .update(JSON.stringify({ ...request, fence: 0, leaseExpiresAt: "" }))
      .digest("hex");
    const existing = this.lookup(request.runId);
    if (existing) {
      if (!sameScope(existing.scope, request.scope) || existing.fingerprint !== fingerprint)
        throw new Error("execution_conflict");
      return this.snapshot(this.control({ ...request, generation: existing.generation }));
    }
    const sessionKey = request.session
      ? this.sessionKey(request.scope, request.session.id)
      : undefined;
    if (
      sessionKey &&
      !sameScope(this.sessionScopes.get(sessionKey) ?? ({} as NativeExecutionScope), request.scope)
    )
      throw new Error("execution_session_not_authorized");
    if (sessionKey && this.sessions.has(sessionKey)) throw new Error("execution_session_busy");
    if (request.session && request.session.engineVersion !== profile.engineVersion)
      throw new Error("execution_session_incompatible");
    const entry: Entry = {
      runId: request.runId,
      scope: request.scope,
      fingerprint,
      fence: request.fence,
      generation: randomUUID(),
      expiresAt,
      state: "running",
      frames: [],
      size: 0,
      begin: 0,
      count: 0,
      pages: [],
      sessionIds: new Set(request.session ? [request.session.id] : []),
    };
    // Exclusive durable intent precedes every fallible launch. No result permits prompt replay.
    if (existsSync(this.file(request.runId))) throw new Error("execution_result_unknown");
    this.record(entry);
    if (sessionKey) this.sessions.set(sessionKey, request.runId);
    this.arm(entry);
    entry.launching = Promise.resolve().then(() => {
      if (entry.state !== "running") throw new Error("execution_stopped");
      return profile.launch(request);
    });
    // Different runs launch immediately; there is no global process slot or work queue.
    void (async () => {
      try {
        entry.process = await entry.launching!;
        entry.launching = undefined;
        // Cancellation owns cleanup even when it raced the launch.
        if (entry.state !== "running") return;
        entry.driver = profile.driver(entry.process, profile.engineVersion, (event) => {
          if (entry.state !== "running") {
            if (event.type === "session") throw new Error("execution_stopped");
            return;
          }
          if (event.type === "session") {
            const key = this.sessionKey(entry.scope, event.session.id);
            const bound = this.sessionScopes.get(key);
            const owner = this.sessions.get(key);
            const code =
              bound && !sameScope(bound, entry.scope)
                ? "execution_session_not_authorized"
                : owner && owner !== entry.runId
                  ? "execution_session_busy"
                  : undefined;
            if (code) {
              // Abort start synchronously, without sending a cancel to somebody else's session.
              void this.finish(entry, { type: "failed", code });
              throw new Error(code);
            }
            this.sessionScopes.set(key, entry.scope);
            entry.sessionIds.add(event.session.id);
            this.sessions.set(key, entry.runId);
          }
          if (isTerminal(event)) void this.finish(entry, event);
          else this.append(entry, event);
          if (event.type === "session" && entry.state !== "running")
            throw new Error("execution_stopped");
        });
        await entry.driver.start(request);
      } catch {
        if (entry.state === "running") await this.stopEntry(entry, "execution_start_failed");
      }
    })().catch(() => {
      // Cleanup remains unconfirmed; explicit stop/close callers retain its rejection.
    });
    return this.snapshot(entry);
  }

  async attach(request: NativeExecutionControl & { after: number; leaseExpiresAt: string }) {
    const entry = this.control(request);
    if (entry.state === "running") {
      entry.expiresAt = this.leaseDate(request.leaseExpiresAt);
      this.arm(entry);
    }
    return this.snapshot(entry, request.after);
  }

  async respond(request: NativeExecutionControl & { requestId: string; answer: string }) {
    const entry = this.control(request);
    if (entry.state !== "running") return "expired";
    return (await entry.driver?.respond(request.requestId, request.answer))
      ? "delivered"
      : "expired";
  }

  async cancel(request: NativeExecutionControl) {
    await this.finish(this.control(request), { type: "cancelled" }, "requested");
  }

  /** A durable cancellation intent also fences a start racing with Stop. */
  async stop(request: { runId: string; scope: NativeExecutionScope; fence: number }) {
    const existing = this.lookup(request.runId);
    if (existing) {
      const entry = this.control({ ...request, generation: existing.generation });
      await this.finish(entry, { type: "cancelled" }, "requested");
      return;
    }
    // The transport authorizes owner scope. Cancelling undispatched work needs no ready engine.
    const entry: Entry = {
      ...request,
      fingerprint: "cancelled-before-start",
      generation: randomUUID(),
      expiresAt: 0,
      state: "cancelled",
      frames: [],
      size: 0,
      begin: 0,
      count: 0,
      pages: [],
      sessionIds: new Set(),
    };
    this.record(entry);
    this.append(entry, { type: "cancelled" });
  }

  async close(options: { cancelled?: boolean } = {}) {
    await Promise.all(
      [...this.entries.values()].map((entry) =>
        this.finish(
          entry,
          options.cancelled
            ? { type: "cancelled" }
            : { type: "failed", code: "execution_service_stopped" },
          "requested",
        ),
      ),
    );
  }
}
