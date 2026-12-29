// The Harmony store and the real core createComputerUpdates run the same lifecycle script.

import { ComputerUpdateSchema } from "@rakazo/contracts";
import { createComputerUpdates, isRetryableError, retryDelayMs } from "@rakazo/core";
import { describe, expect, it, vi } from "vitest";
import { updates as port } from "./computer-port-loader";

const initial = ComputerUpdateSchema.parse({
  id: "update-1",
  botId: "bot-1",
  name: "Alpha",
  mode: "dedicated",
  action: "update",
  status: "running",
  stage: "saving",
});
const recovered = ComputerUpdateSchema.parse({
  ...initial,
  id: "recovery-1",
  action: "recover",
  stage: "restoring",
});

async function flush(): Promise<void> {
  for (let index = 0; index < 12; index += 1) await Promise.resolve();
}

async function scenario(usePort: boolean, withRetry: boolean): Promise<unknown[]> {
  let listed = [initial];
  let fail = withRetry;
  let spaceListener: (() => void) | undefined;
  const log: unknown[] = [];
  const client = {
    list: async () => {
      if (fail) {
        fail = false;
        throw Object.assign(new Error("retry"), { status: 429, retryAfterMs: 5_000 });
      }
      return listed;
    },
    start: async (_botId: string, action: "update" | "recover") =>
      action === "recover" ? recovered : initial,
    dismiss: async (_id: string) => ({ ok: true }),
    onSpaceChange: (listener: () => void) => {
      spaceListener = listener;
      return () => {
        spaceListener = undefined;
      };
    },
  };
  const store = usePort
    ? new port.ComputerUpdatesStore({
        ...client,
        start: async (botId: string, action: string) =>
          client.start(botId, action === "recover" ? "recover" : "update"),
        now: () => Date.now(),
        retryable: (error: Error) => isRetryableError(error),
        retryDelay: (error: Error, fallback: number) => retryDelayMs(error, fallback, () => 0.5),
      })
    : createComputerUpdates(client);
  const unwatch = store.watch();
  await flush();
  if (withRetry) {
    log.push(store.getSnapshot());
    await vi.advanceTimersByTimeAsync(5_000);
    await flush();
  }
  log.push(store.getSnapshot());
  store.open(initial.id);
  log.push(store.getSnapshot());
  await store.start(initial.botId, "recover");
  log.push(store.getSnapshot());
  listed = [{ ...initial, id: "other-space" }];
  spaceListener?.();
  await flush();
  log.push(store.getSnapshot());
  await store.dismiss("other-space");
  log.push(store.getSnapshot());
  unwatch();
  log.push(store.getSnapshot());
  return structuredClone(log);
}

describe("Harmony computer update store", () => {
  it("matches core across watch, open, recover, Space switch, dismiss and unwatch", async () => {
    expect(await scenario(true, false)).toEqual(await scenario(false, false));
  });

  it("matches core retry-after recovery without sleeping in real time", async () => {
    vi.useFakeTimers();
    try {
      expect(await scenario(true, true)).toEqual(await scenario(false, true));
    } finally {
      vi.useRealTimers();
    }
  });
});
