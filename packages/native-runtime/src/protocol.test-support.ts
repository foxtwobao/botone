import type { HarnessProcess } from "./driver.js";
import type { NativeExecutionScope, NativeExecutionStart } from "./types.js";

export { safeHostConfiguration } from "./host-policy.test-support.js";

export const scope: NativeExecutionScope = {
  spaceId: "space-a",
  userId: "user-a",
  botId: "bot-a",
  threadId: "thread-a",
  computerId: "computer-a",
  profileId: "profile-a",
  revision: 1,
};

export function startRequest(overrides: Partial<NativeExecutionStart> = {}): NativeExecutionStart {
  return {
    runId: "run-a",
    scope,
    fence: 1,
    leaseExpiresAt: new Date(Date.now() + 60_000).toISOString(),
    prompt: "Create a file",
    instructions: "Use the workspace",
    ...overrides,
  };
}

export class FakeHarnessProcess implements HarnessProcess {
  platformTool?: HarnessProcess["platformTool"];
  externalTools?: HarnessProcess["externalTools"];
  readonly workspace = "/workspace";
  readonly sent: Record<string, unknown>[] = [];
  stopped = false;
  private line: (line: string) => void = () => {};
  private exit: () => void = () => {};
  reply: (frame: Record<string, unknown>) => void = () => {};

  onLine(listener: (line: string) => void) {
    this.line = listener;
  }
  onExit(listener: () => void) {
    this.exit = listener;
  }
  receive(frame: unknown) {
    this.line(JSON.stringify(frame));
  }
  async write(frame: unknown) {
    const value = frame as Record<string, unknown>;
    this.sent.push(value);
    this.reply(value);
  }
  async stop() {
    if (this.stopped) return;
    this.stopped = true;
    this.exit();
  }
}

export const tick = () => new Promise<void>((resolve) => setImmediate(resolve));
