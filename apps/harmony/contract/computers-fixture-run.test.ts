// The computer card's Skip lives or dies with the snapshot's waiting run: the fixture replays
// events to build the threads/get snapshot, so a terminal event for one run must not end another
// run (the real server keeps runs by database state, and its snapshot cannot lose one).
import type { AddressInfo } from "node:net";
import { afterAll, beforeAll, beforeEach, describe, expect, it } from "vitest";
import { spikeServer } from "../scripts/spike-sse-server.mjs";

let port = 0;
beforeAll(async () => {
  await new Promise<void>((resolve) => spikeServer.listen(0, "127.0.0.1", resolve));
  port = (spikeServer.address() as AddressInfo).port;
});
afterAll(async () => {
  await new Promise<void>((resolve) => spikeServer.close(() => resolve()));
});
beforeEach(async () => {
  await call("/__reset", {});
});

async function call(path: string, input?: unknown) {
  // RPC endpoints read a {json:…} envelope; the __ debug endpoints read the body verbatim.
  const raw = path.startsWith("/__");
  const response = await fetch(`http://127.0.0.1:${port}${path}`, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      authorization: "Bearer fake-token",
      "x-rakazo-space-id": "space-fake",
    },
    body: input === undefined ? "" : raw ? JSON.stringify(input) : JSON.stringify({ json: input }),
  });
  const body = (await response.json()) as Record<string, unknown>;
  return body.json as Record<string, unknown>;
}

const inject = (type: string, runId: string, payload: Record<string, unknown> = {}) =>
  call("/__threadEvent", { botId: "bot-1", type, runId, payload });

function threadSnapshot() {
  return call("/rpc/threads/get", { botId: "bot-1" });
}

describe("the fixture's thread run replay", () => {
  it("keeps the waiting computer run when an unrelated run completes", async () => {
    // The smoke's card state: the card run starts, asks for takeover, and an earlier send's
    // terminal event lands afterwards. The takeover must survive that unrelated completion.
    await inject("run.started", "card-run", { userId: "user-fake" });
    await inject("thread.message.created", "card-run", {
      messageId: "card-message",
      role: "bot",
      blocks: [{ kind: "computer", state: "Needs you", text: "Sign in to the test site" }],
    });
    await inject("computer.takeover.requested", "card-run", { userId: "user-fake" });
    await inject("run.completed", "unrelated-run");
    const snapshot = await threadSnapshot();
    // Guards the injection path: an empty snapshot (injections landing nowhere) must fail
    // here instead of passing the run assertions vacuously.
    expect(snapshot.messages.some((m) => m.id === "card-message")).toBe(true);
    expect(snapshot.activeRuns).toEqual([
      expect.objectContaining({
        id: "card-run",
        status: "waiting_takeover",
        userId: "user-fake",
      }),
    ]);
    expect(snapshot.run).toMatchObject({
      id: "card-run",
      status: "waiting_takeover",
      userId: "user-fake",
    });
  });

  it("ends the run its own terminal event names", async () => {
    await inject("run.started", "card-run", { userId: "user-fake" });
    await inject("run.completed", "card-run");
    const snapshot = await threadSnapshot();
    expect(snapshot.run).toBeNull();
    expect(snapshot.activeRuns).toEqual([]);
  });
});
