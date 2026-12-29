import { deferred } from "@rakazo/core/test-async";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { ComputerStatusView } from "../entry/src/main/ets/features/computers/computer-rules.ets";
import type {
  ComputerRpc,
  ComputerSessionDeps,
  ComputerSessionTimers,
} from "../entry/src/main/ets/features/computers/computer-session.ets";
import { rules, sessions } from "./computer-port-loader";

interface CallRow {
  proc: string;
  body: Record<string, unknown>;
  timeoutMs?: number;
}

function computer(overrides: Partial<ComputerStatusView> = {}): ComputerStatusView {
  return {
    botId: "bot-1",
    computerId: "computer-1",
    mode: "team",
    kind: "fake",
    state: "running",
    controlHolder: "none",
    controlBotId: null,
    takeoverRequested: false,
    screenAvailable: true,
    screenWidth: 1280,
    screenHeight: 800,
    homeRevision: null,
    busyBotName: null,
    canUpdate: true,
    terminalAvailable: true,
    ...overrides,
  };
}

const timers: ComputerSessionTimers = {
  setTimeout: (action, ms) => globalThis.setTimeout(action, ms) as unknown as number,
  clearTimeout: (id) => globalThis.clearTimeout(id),
  setInterval: (action, ms) => globalThis.setInterval(action, ms) as unknown as number,
  clearInterval: (id) => globalThis.clearInterval(id),
};

function harness(initial: ComputerStatusView) {
  let current = initial;
  let screenUrl = "https://app.example.test/novnc/session/view/token/embed.html";
  const calls: CallRow[] = [];
  const probe = vi.fn(async () => 200);
  const call = vi.fn<ComputerRpc>(async (proc, body, timeoutMs) => {
    calls.push({ proc, body: body as Record<string, unknown>, timeoutMs });
    if (proc === "computer/status") return current;
    if (proc === "computer/boot") {
      current = { ...current, state: "running" };
      return current;
    }
    if (proc === "computer/keepAwake") {
      current = {
        ...current,
        awakeUntil:
          body.hours === 0
            ? null
            : new Date(Date.now() + Number(body.hours) * 3_600_000).toISOString(),
      };
      return current;
    }
    if (proc === "bots/setComputer") {
      current = { ...current, state: "stopped", mode: String(body.mode) };
      return current;
    }
    if (proc === "computer/screenUrl") {
      return {
        url: current.state === "running" ? screenUrl : null,
      };
    }
    if (proc === "computer/takeover") {
      current = computer({
        state: "running",
        controlHolder: "user",
        controlBotId: "bot-1",
        controlLeaseId: "lease-1",
      });
      return { leaseId: "lease-1", expiresAt: "2026-12-28T00:00:00.000Z" };
    }
    if (proc === "computer/preview") return { image: null };
    return { ok: true };
  });
  const deps: ComputerSessionDeps = {
    call,
    probe,
    now: () => Date.now(),
    errorText: (error) => error.message,
    bootError: (error, starting) => {
      const timeout = (error as Error & { timedOut?: boolean }).timedOut === true;
      const status = (error as Error & { status?: number }).status ?? 0;
      if (starting && (timeout || status >= 500)) return "";
      return !starting && timeout ? "Request timed out" : error.message;
    },
    translate: (msgid) => msgid,
    retryable: () => true,
    timedOut: (error) => (error as Error & { timedOut?: boolean }).timedOut === true,
    errorCode: (error) => (error as Error & { code?: string }).code ?? "",
  };
  const session = new sessions.ComputerSession(deps, timers);
  return {
    session,
    calls,
    probe,
    getCurrent: () => current,
    setCurrent: (next: ComputerStatusView) => {
      current = next;
    },
    setScreenUrl: (next: string) => {
      screenUrl = next;
    },
    call,
  };
}

async function settle() {
  await vi.advanceTimersByTimeAsync(0);
  await Promise.resolve();
}

beforeEach(() => vi.useFakeTimers());
afterEach(() => vi.useRealTimers());

describe("ComputerSession boot and control", () => {
  it("hands a boot deadline over to status and recovers without a second boot", async () => {
    const fixture = harness(computer({ state: "suspended" }));
    fixture.session.start("bot-1");
    await settle();
    fixture.call.mockImplementation(async (proc, body, timeoutMs) => {
      fixture.calls.push({ proc, body: body as Record<string, unknown>, timeoutMs });
      if (proc === "computer/boot") {
        fixture.setCurrent(computer({ state: "booting" }));
        throw Object.assign(new Error("deadline"), { timedOut: true });
      }
      if (proc === "computer/status") return fixture.getCurrent();
      if (proc === "computer/screenUrl") return { url: null };
      return { ok: true };
    });
    const opening = fixture.session.openComputer(false);
    await vi.advanceTimersByTimeAsync(2_000);
    await expect(opening).resolves.toBe(false);
    expect(fixture.session.error).toBe("");
    expect(fixture.session.status?.state).toBe("booting");
    expect(fixture.calls.filter((row) => row.proc === "computer/boot")).toHaveLength(1);
    expect(fixture.calls.find((row) => row.proc === "computer/boot")?.timeoutMs).toBe(120_000);
    fixture.setCurrent(computer());
    await settle();
    expect(fixture.session.status?.state).toBe("booting");
    await vi.advanceTimersByTimeAsync(2_000);
    expect(fixture.session.status?.state).toBe("running");
    expect(fixture.calls.filter((row) => row.proc === "computer/boot")).toHaveLength(1);
    expect(fixture.session.canRetry()).toBe(false);
    fixture.session.dispose();
  });

  it("keeps the loaded desktop across token rotation but reconnects a changed stream", async () => {
    const fixture = harness(computer());
    const initial = "https://app.example.test/novnc/session/view/old/embed.html";
    const rotated = "https://app.example.test/novnc/session/view/new/embed.html";
    const control = "https://app.example.test/novnc/session/control/new/embed.html";
    fixture.setScreenUrl(initial);
    fixture.session.start("bot-1");
    await settle();
    await expect(fixture.session.openComputer(false)).resolves.toBe(true);
    expect(fixture.session.loadedScreenUrl).toBe(initial);
    fixture.setScreenUrl(rotated);
    await fixture.session.refresh(true);
    expect(fixture.session.screenUrl).toBe(rotated);
    expect(fixture.session.loadedScreenUrl).toBe(initial);
    fixture.setScreenUrl(control);
    await fixture.session.refresh(true);
    expect(fixture.session.loadedScreenUrl).toBe(control);
    fixture.session.dispose();
  });

  it("keeps Try again after a failed start and clears it when another client runs", async () => {
    const fixture = harness(computer({ state: "suspended" }));
    fixture.session.start("bot-1");
    await settle();
    fixture.call.mockImplementation(async (proc, body) => {
      fixture.calls.push({ proc, body: body as Record<string, unknown> });
      if (proc === "computer/boot")
        throw Object.assign(new Error("Computer is busy"), { code: "COMPUTER_BUSY" });
      if (proc === "computer/status") return fixture.getCurrent();
      if (proc === "computer/screenUrl") return { url: null };
      return { ok: true };
    });
    await expect(fixture.session.openComputer(false)).rejects.toThrow("Computer is busy");
    expect(fixture.session.bootFailed).toBe(true);
    expect(fixture.session.canRetry()).toBe(true);
    fixture.setCurrent(computer());
    await fixture.session.refresh(true);
    expect(fixture.session.error).toBe("");
    expect(fixture.session.canRetry()).toBe(false);
    fixture.session.dispose();
  });

  it("keeps a takeover granted after its timeout and releases that exact lease on close", async () => {
    const fixture = harness(computer({ state: "suspended" }));
    fixture.session.start("bot-1");
    await settle();
    fixture.call.mockImplementation(async (proc, body) => {
      fixture.calls.push({ proc, body: body as Record<string, unknown> });
      if (proc === "computer/takeover") {
        fixture.setCurrent(
          computer({
            controlHolder: "user",
            controlBotId: "bot-1",
            controlLeaseId: "lease-1",
          }),
        );
        throw Object.assign(new Error("deadline"), { timedOut: true });
      }
      if (proc === "computer/status") {
        return computer({
          controlHolder: "user",
          controlBotId: "bot-1",
          controlLeaseId: "lease-1",
        });
      }
      if (proc === "computer/screenUrl") {
        return { url: "https://app.example.test/novnc/session/control/token/embed.html" };
      }
      return { ok: true };
    });
    await expect(fixture.session.openComputer(true)).resolves.toBe(true);
    expect(fixture.session.hasControl()).toBe(true);
    fixture.session.closeComputer();
    await settle();
    const releases = fixture.calls.filter((row) => row.proc === "computer/release");
    expect(releases).toHaveLength(1);
    expect(releases[0]?.body).toEqual({ botId: "bot-1", leaseId: "lease-1" });
    fixture.session.dispose();
    await settle();
    expect(fixture.calls.filter((row) => row.proc === "computer/release")).toHaveLength(1);
  });

  it("reports a refused takeover timeout without turning it into a boot retry", async () => {
    const fixture = harness(computer());
    fixture.session.start("bot-1");
    await settle();
    fixture.call.mockImplementation(async (proc, body) => {
      fixture.calls.push({ proc, body: body as Record<string, unknown> });
      if (proc === "computer/takeover") {
        throw Object.assign(new Error("deadline"), { timedOut: true });
      }
      if (proc === "computer/status") return fixture.getCurrent();
      return { ok: true };
    });
    await expect(fixture.session.openComputer(true)).rejects.toThrow("deadline");
    expect(fixture.session.error).toBe("Request timed out");
    expect(fixture.session.bootFailed).toBe(false);
    expect(fixture.session.canRetry()).toBe(false);
    expect(fixture.session.open).toBe(false);
    fixture.session.dispose();
  });

  it("auto-boots a switched computer only after the switching guard clears", async () => {
    const fixture = harness(computer({ state: "suspended" }));
    fixture.session.start("bot-1");
    await settle();
    await fixture.session.openComputer(false);
    expect(await fixture.session.setMode("dedicated")).toBe(true);
    await settle();
    expect(fixture.session.switching).toBe(false);
    expect(fixture.session.status?.state).toBe("running");
    expect(fixture.calls.filter((row) => row.proc === "bots/setComputer")).toHaveLength(1);
    expect(
      fixture.calls.filter((row) => row.proc === "computer/boot").length,
    ).toBeGreaterThanOrEqual(2);
    fixture.session.dispose();
  });

  it("does not let the mode notification supersede the mutation refresh", async () => {
    const fixture = harness(computer({ state: "suspended" }));
    fixture.session.start("bot-1");
    await settle();
    await fixture.session.openComputer(false);
    const original = fixture.call.getMockImplementation()!;
    fixture.call.mockImplementation(async (proc, body, timeoutMs) => {
      const result = await original(proc, body, timeoutMs);
      if (proc === "bots/setComputer") void fixture.session.refresh(false);
      return result;
    });
    await expect(fixture.session.setMode("dedicated")).resolves.toBe(true);
    await settle();
    expect(fixture.session.status?.mode).toBe("dedicated");
    expect(fixture.session.status?.state).toBe("running");
    expect(
      fixture.calls.filter((row) => row.proc === "computer/boot").length,
    ).toBeGreaterThanOrEqual(2);
    fixture.session.dispose();
  });

  it("sends Skip and Done reasons once and retains a failure for retry", async () => {
    const fixture = harness(
      computer({
        state: "running",
        controlHolder: "user",
        controlBotId: "bot-1",
        controlLeaseId: "lease-1",
        takeoverRequested: true,
      }),
    );
    fixture.session.start("bot-1");
    await settle();
    let failRelease = true;
    fixture.call.mockImplementation(async (proc, body) => {
      fixture.calls.push({ proc, body: body as Record<string, unknown> });
      if (proc === "computer/release" && failRelease) {
        failRelease = false;
        throw new Error("offline");
      }
      return computer();
    });
    expect(await fixture.session.releaseComputer("skipped")).toBe(false);
    expect(await fixture.session.releaseComputer("done")).toBe(true);
    const releases = fixture.calls.filter((row) => row.proc === "computer/release");
    expect(releases.map((row) => row.body.reason)).toEqual(["skipped", "done"]);
    expect(fixture.session.open).toBe(false);
    fixture.session.dispose();
  });

  it("writes only supported keep-awake choices and refreshes awakeUntil", async () => {
    const fixture = harness(computer({ awakeUntil: null }));
    fixture.session.start("bot-1");
    await settle();
    expect(await fixture.session.keepAwake(2)).toBe(false);
    expect(fixture.calls.some((row) => row.proc === "computer/keepAwake")).toBe(false);
    expect(await fixture.session.keepAwake(4)).toBe(true);
    expect(fixture.calls.find((row) => row.proc === "computer/keepAwake")?.body).toEqual({
      botId: "bot-1",
      computerId: "computer-1",
      hours: 4,
    });
    expect(fixture.session.status?.awakeUntil).toEqual(expect.any(String));
    expect(await fixture.session.keepAwake(0)).toBe(true);
    expect(fixture.session.status?.awakeUntil).toBeNull();
    fixture.session.dispose();
  });
});

describe("ComputerSession timers and recovery", () => {
  it("polls a healthy computer every 2s and sees a server change without a signal", async () => {
    const fixture = harness(computer());
    fixture.session.start("bot-1");
    await settle();
    const reads = fixture.calls.filter((row) => row.proc === "computer/status").length;
    fixture.setCurrent(computer({ takeoverRequested: true }));
    await vi.advanceTimersByTimeAsync(1_999);
    expect(fixture.calls.filter((row) => row.proc === "computer/status")).toHaveLength(reads);
    expect(fixture.session.status?.takeoverRequested).toBe(false);
    await vi.advanceTimersByTimeAsync(1);
    expect(fixture.calls.filter((row) => row.proc === "computer/status")).toHaveLength(reads + 1);
    expect(fixture.session.status?.takeoverRequested).toBe(true);
    await vi.advanceTimersByTimeAsync(2_000);
    expect(fixture.calls.filter((row) => row.proc === "computer/status")).toHaveLength(reads + 2);
    fixture.session.dispose();
  });

  it("pauses status polling in the background, resumes immediately, and stops on dispose", async () => {
    const fixture = harness(computer());
    fixture.session.start("bot-1");
    await settle();
    fixture.session.setForeground(false);
    const backgroundReads = fixture.calls.filter((row) => row.proc === "computer/status").length;
    await vi.advanceTimersByTimeAsync(10_000);
    expect(fixture.calls.filter((row) => row.proc === "computer/status")).toHaveLength(
      backgroundReads,
    );
    fixture.session.setForeground(true);
    await settle();
    expect(fixture.calls.filter((row) => row.proc === "computer/status")).toHaveLength(
      backgroundReads + 1,
    );
    fixture.session.dispose();
    const disposedReads = fixture.calls.filter((row) => row.proc === "computer/status").length;
    await vi.advanceTimersByTimeAsync(10_000);
    expect(fixture.calls.filter((row) => row.proc === "computer/status")).toHaveLength(
      disposedReads,
    );
  });

  it("defers scheduled reads during takeover and resumes one timer after the write", async () => {
    const fixture = harness(computer());
    fixture.session.start("bot-1");
    await settle();
    const takeover = deferred<Record<string, unknown>>();
    const original = fixture.call.getMockImplementation()!;
    fixture.call.mockImplementation(async (proc, body, timeoutMs) => {
      if (proc === "computer/takeover") {
        fixture.calls.push({ proc, body: body as Record<string, unknown>, timeoutMs });
        return takeover.promise;
      }
      return original(proc, body, timeoutMs);
    });
    const opening = fixture.session.openComputer(true);
    await settle();
    const reads = fixture.calls.filter((row) => row.proc === "computer/status").length;
    await vi.advanceTimersByTimeAsync(10_000);
    expect(fixture.calls.filter((row) => row.proc === "computer/status")).toHaveLength(reads);
    takeover.resolve({ leaseId: "lease-1", expiresAt: "2026-12-28T00:00:00.000Z" });
    await expect(opening).resolves.toBe(true);
    const refreshed = fixture.calls.filter((row) => row.proc === "computer/status").length;
    await vi.advanceTimersByTimeAsync(1_999);
    expect(fixture.calls.filter((row) => row.proc === "computer/status")).toHaveLength(refreshed);
    await vi.advanceTimersByTimeAsync(1);
    expect(fixture.calls.filter((row) => row.proc === "computer/status")).toHaveLength(
      refreshed + 1,
    );
    fixture.session.dispose();
  });

  it("renews a sealed screen after the upstream interval", async () => {
    const fixture = harness(computer());
    const expiresAt = Date.now() + 60 * 60_000;
    fixture.setScreenUrl(
      `https://app.example.test/novnc/session/view/${expiresAt}.token/embed.html`,
    );
    fixture.session.start("bot-1");
    await settle();
    const reads = fixture.calls.filter((row) => row.proc === "computer/screenUrl").length;
    await vi.advanceTimersByTimeAsync(rules.SCREEN_URL_RENEW_MS - 1);
    expect(fixture.calls.filter((row) => row.proc === "computer/screenUrl")).toHaveLength(reads);
    await vi.advanceTimersByTimeAsync(1);
    expect(fixture.calls.filter((row) => row.proc === "computer/screenUrl")).toHaveLength(
      reads + 1,
    );
    fixture.session.dispose();
  });

  it("reads awakeUntil again at its deadline", async () => {
    const fixture = harness(computer({ awakeUntil: new Date(Date.now() + 1_000).toISOString() }));
    fixture.session.start("bot-1");
    await settle();
    const reads = fixture.calls.filter((row) => row.proc === "computer/status").length;
    fixture.setCurrent(computer({ awakeUntil: null }));
    await vi.advanceTimersByTimeAsync(999);
    expect(fixture.calls.filter((row) => row.proc === "computer/status")).toHaveLength(reads);
    await vi.advanceTimersByTimeAsync(1);
    expect(fixture.session.status?.awakeUntil).toBeNull();
    expect(fixture.calls.filter((row) => row.proc === "computer/status")).toHaveLength(reads + 1);
    fixture.session.dispose();
  });
  it("uses 60s watch and 15s control heartbeats, then stops all timers", async () => {
    const fixture = harness(computer());
    fixture.session.start("bot-1");
    await settle();
    const initial = fixture.calls.filter((row) => row.proc === "computer/heartbeat").length;
    await vi.advanceTimersByTimeAsync(60_000);
    expect(fixture.calls.filter((row) => row.proc === "computer/heartbeat")).toHaveLength(
      initial + 1,
    );
    await fixture.session.openComputer(true);
    await settle();
    fixture.session.noteInput();
    const before = fixture.calls.filter((row) => row.proc === "computer/heartbeat").length;
    await vi.advanceTimersByTimeAsync(15_000);
    const heartbeats = fixture.calls.filter((row) => row.proc === "computer/heartbeat");
    expect(heartbeats).toHaveLength(before + 1);
    expect(heartbeats.at(-1)?.body).toEqual({
      botId: "bot-1",
      controlLeaseId: "lease-1",
      userInput: true,
    });
    fixture.session.setForeground(false);
    await vi.advanceTimersByTimeAsync(120_000);
    expect(fixture.calls.filter((row) => row.proc === "computer/heartbeat")).toHaveLength(
      before + 1,
    );
    fixture.session.dispose();
    await vi.advanceTimersByTimeAsync(120_000);
    expect(fixture.calls.filter((row) => row.proc === "computer/heartbeat")).toHaveLength(
      before + 1,
    );
  });

  it("reconnects a connected proxy screen after 1s and cancels on close", async () => {
    const fixture = harness(computer());
    fixture.session.start("bot-1");
    await settle();
    await fixture.session.openComputer(false);
    fixture.session.onScreenLoadStart();
    fixture.session.onScreenState("connected");
    fixture.session.onScreenState("disconnected");
    await vi.advanceTimersByTimeAsync(999);
    expect(fixture.session.reloadKey).toBe(0);
    await vi.advanceTimersByTimeAsync(1);
    expect(fixture.session.reloadKey).toBe(1);
    expect(fixture.probe).toHaveBeenCalledWith(
      "https://app.example.test/novnc/session/view/token/embed.html?rakazo_probe=1",
    );
    fixture.session.onScreenLoadStart();
    fixture.session.onScreenState("connected");
    fixture.session.onScreenState("disconnected");
    fixture.session.closeComputer();
    await vi.advanceTimersByTimeAsync(20_000);
    expect(fixture.session.reloadKey).toBe(1);
    fixture.session.dispose();
  });

  it("dismisses disk warnings and sends the exact cleanup request", async () => {
    const fixture = harness(computer({ diskFullPercent: 90 }));
    fixture.session.start("bot-1");
    await settle();
    expect(fixture.session.status?.diskFullPercent).toBe(90);
    fixture.session.dismissDiskWarning();
    expect(fixture.session.status?.diskFullPercent).toBeUndefined();
    await settle();
    expect(fixture.calls.some((row) => row.proc === "computer/dismissDiskWarning")).toBe(true);
    await fixture.session.cleanUpDisk();
    const send = fixture.calls.find((row) => row.proc === "threads/send");
    expect(send?.body).toEqual({
      botId: "bot-1",
      text: "Your computer's disk is nearly full. Free up space by removing build output and caches you no longer need.",
    });
    fixture.session.dispose();
  });

  it("cancels overlapping screen retry sleeps without late reads or timers", async () => {
    const fixture = harness(computer({ state: "suspended" }));
    fixture.session.start("bot-1");
    await settle();
    const opening = fixture.session.openComputer(false);
    await vi.advanceTimersByTimeAsync(0);
    const latest = fixture.session.refresh(true, 5);
    await vi.advanceTimersByTimeAsync(0);
    fixture.session.dispose();
    const readsAtDispose = fixture.calls.filter((row) => row.proc === "computer/screenUrl").length;
    await opening;
    await latest;
    expect(fixture.calls.filter((row) => row.proc === "computer/screenUrl")).toHaveLength(
      readsAtDispose,
    );
    expect(vi.getTimerCount()).toBe(0);
  });

  it("fails a stalled proxied page after its report deadline", async () => {
    const fixture = harness(computer());
    fixture.session.start("bot-1");
    await settle();
    await fixture.session.openComputer(false);
    fixture.session.onScreenLoadStart();
    await vi.advanceTimersByTimeAsync(14_999);
    expect(fixture.session.screenError).toBe("");
    await vi.advanceTimersByTimeAsync(1);
    expect(fixture.session.screenError).toBe("Could not connect to the computer screen");
    fixture.session.onScreenLoadStart();
    fixture.session.onScreenState("connected");
    await vi.advanceTimersByTimeAsync(15_000);
    expect(fixture.session.screenError).toBe("");
    fixture.session.dispose();
  });

  it("bounds renderer recovery and resets the budget on manual retry and disposal", async () => {
    const fixture = harness(computer());
    fixture.session.start("bot-1");
    await settle();
    await fixture.session.openComputer(false);
    for (let attempt = 0; attempt < 3; attempt += 1) {
      fixture.session.onRendererLost();
      await settle();
      expect(fixture.session.screenError).toBe("");
    }
    fixture.session.onRendererLost();
    expect(fixture.session.screenError).toBe("Could not connect to the computer screen");
    await fixture.session.reloadScreen(true);
    fixture.session.onRendererLost();
    await settle();
    expect(fixture.session.screenError).toBe("");
    fixture.session.onRendererLost();
    fixture.session.onRendererLost();
    fixture.session.onRendererLost();
    fixture.session.dispose();
    expect(fixture.session.screenError).toBe("");
    expect(fixture.session.canRetry()).toBe(false);
  });
});
