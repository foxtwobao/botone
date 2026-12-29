import { createScreenReconnect } from "@rakazo/core";
import { deferred } from "@rakazo/core/test-async";
import {
  embeddableScreenUrl as referenceEmbeddable,
  fromScreenPage as referenceFromPage,
  nextLoadedScreenUrl as referenceNextLoaded,
  screenRenewReadAt as referenceRenewReadAt,
  retainScreenSource as referenceRetainSource,
  screenStreamKey as referenceStreamKey,
} from "@rakazo/mobile/lib/computers/computer";
import {
  createComputerKeyboardBridge,
  computerKeyboardChanges as referenceChanges,
  commandsForKeyboardChange as referenceCommands,
  computerKeyboardScript as referenceScript,
} from "@rakazo/mobile/lib/computers/computer-keyboard";
import { describe, expect, it, vi } from "vitest";
import type {
  ComputerCardReleaseRequest,
  ComputerCardReleaseSend,
} from "../entry/src/main/ets/features/computers/computer-rules.ets";
import type { ThreadSnapshot } from "../entry/src/main/ets/thread/thread-snapshot.ets";
import { orientation, rules } from "./computer-port-loader";

const keyboardEdits: [string, string][] = [
  ["", "4"],
  ["4", "48"],
  ["48", "4"],
  ["abc", ""],
  ["44", "44"],
  ["a", "a😀"],
  ["a😀", "a"],
  ["שלו", "שלום"],
  ["ㅎ", "하"],
  ["k", "か"],
  ["読む にほん", "読む 日本"],
  ["你好 pin", "你好 拼"],
  ["a😀", "a😁"],
  ["482", "42"],
];

describe("Harmony computer rules differential", () => {
  it("matches upstream computer answerability and guards all four release scenarios", async () => {
    const snapshot = (status: string, userId: string): ThreadSnapshot => ({
      threadId: "thread-1",
      cursor: 1,
      olderCursor: null,
      messages: [
        {
          id: "message-1",
          threadId: "thread-1",
          role: "bot",
          runId: "run-1",
          blocks: [{ kind: "computer", state: "Needs you", text: "Sign in" }],
          createdAt: "2026-12-28T00:00:00.000Z",
        },
      ],
      run: null,
      activeRuns: [
        {
          id: "run-1",
          botId: "bot-1",
          threadId: "thread-1",
          taskId: "run-1",
          status,
          trigger: "user",
          routineId: null,
          userId,
          modelProvider: null,
          modelId: null,
          error: null,
          startedAt: null,
          completedAt: null,
          createdAt: "2026-12-28T00:00:00.000Z",
        },
      ],
    });
    const own = snapshot("waiting_takeover", "user-fake");
    const other = snapshot("waiting_takeover", "user-other");
    const ended = snapshot("completed", "user-fake");
    expect([...rules.answerableComputerMessageIds(own, "user-fake")]).toEqual(["message-1"]);
    expect(rules.answerableComputerMessageIds(other, "user-fake").size).toBe(0);
    expect(rules.answerableComputerMessageIds(ended, "user-fake").size).toBe(0);
    expect(rules.answerableComputerMessageIds(own, "").size).toBe(0);
    const send = vi.fn<ComputerCardReleaseSend>(async () => ({}));
    const request: ComputerCardReleaseRequest = {
      state: "Needs you",
      canRelease: true,
      botId: "bot-1",
      runId: "run-1",
      readOnly: false,
      reason: "done",
    };
    await expect(rules.releaseComputerCard(request, send)).resolves.toBe(true);
    expect(send).toHaveBeenCalledWith({ botId: "bot-1", reason: "done", runId: "run-1" });
    for (const blocked of [
      { ...request, canRelease: rules.answerableComputerMessageIds(other, "user-fake").size > 0 },
      { ...request, canRelease: rules.answerableComputerMessageIds(ended, "user-fake").size > 0 },
      { ...request, readOnly: true },
    ]) {
      await expect(rules.releaseComputerCard(blocked, send)).resolves.toBe(false);
    }
    expect(send).toHaveBeenCalledTimes(1);
  });

  it("matches every upstream keyboard edit and Ctrl chord", () => {
    for (const [before, after] of keyboardEdits) {
      const actual = rules.computerKeyboardChanges(before, after);
      expect(actual, `${before} → ${after}`).toEqual(referenceChanges(before, after));
      for (const control of [false, true]) {
        expect(rules.commandsForKeyboardChange(actual, control)).toEqual(
          referenceCommands(referenceChanges(before, after), control),
        );
      }
    }
    for (const changes of [
      { backspaces: 0, text: "a\nb" },
      { backspaces: 0, text: "a\r\nb" },
      { backspaces: 2, text: "e" },
      { backspaces: 0, text: "cd" },
      { backspaces: 0, text: "" },
    ]) {
      for (const control of [false, true]) {
        expect(rules.commandsForKeyboardChange(changes, control)).toEqual(
          referenceCommands(changes, control),
        );
      }
    }
  });

  it("emits the same safe WebView JavaScript and queues until ready", () => {
    const command = { type: "text", text: '</script>\u2028");alert(1)' };
    expect(rules.computerKeyboardScript(command)).toBe(referenceScript(command));
    expect(rules.computerKeyboardScript(command)).not.toContain("<");
    const actual = new rules.ComputerKeyboardBridge();
    const expected = createComputerKeyboardBridge();
    const enter = { type: "key", name: "Return" } as const;
    expect(actual.push(command)).toEqual(expected.push(command));
    expect(actual.push(enter)).toEqual(expected.push(enter));
    expect(actual.ready()).toEqual(expected.ready());
    expect(actual.isReady()).toBe(false); // no ArkWeb sender attached yet
    const sent: unknown[] = [];
    actual.attach((value) => sent.push(value));
    expect(actual.isReady()).toBe(true);
    expect(actual.push(command)).toEqual(expected.push(command));
    expect(sent).toEqual([command]);
    expect(actual.ready()).toEqual(expected.ready());
    actual.reset();
    expect(actual.push(enter)).toEqual([]);
    expect(actual.ready()).toEqual([enter]);
    expect(sent).toEqual([command, enter]);
    const probe = rules.computerKeyboardReadyProbe('1"</script>');
    expect(probe).toContain("window.rakazoComputerKeyboard");
    expect(probe).toContain("ReactNativeWebView.postMessage");
    expect(probe).not.toContain("<");
    expect(rules.isComputerKeyboardReadyMessage("rakazo-computer-keyboard-ready:4", "4")).toBe(
      true,
    );
    expect(rules.isComputerKeyboardReadyMessage("rakazo-computer-keyboard-ready:4", "5")).toBe(
      false,
    );
  });

  it("matches screen URL policy, stream identity and message origin", () => {
    const api = "https://api.rakazo.test";
    const targets = [
      null,
      "https://sandbox.e2b.app/stream?authKey=abc&view_only=true",
      "http://screen.example/embed.html",
      "http://8.8.8.8/embed.html",
      "http://localhost:16080/embed.html?view_only=true",
      "http://127.0.0.1:5173/novnc/session/view/1.t/embed.html?view_only=true",
      "https://192.168.1.20/novnc/session/view/1.t/embed.html?view_only=true",
      "https://screens.example.test/novnc/session/view/1.t/embed.html",
      "fake://screen/fake-team-home/researcher",
      "not a URL",
    ];
    for (const target of targets) {
      for (const base of [api, "http://localhost:3100", "http://10.0.2.2:3100"]) {
        expect(rules.embeddableScreenUrl(target, base), `${target} via ${base}`).toBe(
          referenceEmbeddable(target, base),
        );
      }
      if (target) {
        expect(rules.screenStreamKey(target)).toBe(referenceStreamKey(target));
        expect(rules.isProxiedScreenPage(target)).toBe(target.includes("/novnc/session/"));
      }
    }
    const screen = "https://app.example.test/novnc/session/control/1.t/vnc.html";
    for (const page of [screen, "https://elsewhere.example.test/", "", "not a url", "null"]) {
      for (const loaded of [
        null,
        screen,
        "https://app.example.test/novnc/session/control/1.t/embed.html",
      ]) {
        expect(rules.fromScreenPage(page, screen, loaded)).toBe(
          referenceFromPage(page, screen, loaded),
        );
      }
    }
    const proxied = "https://app.example.test/novnc/session/control/1.t/embed.html";
    for (const loaded of [
      null,
      proxied,
      "https://app.example.test/novnc/session/view/2.t/embed.html",
    ]) {
      expect(rules.fromScreenPage("null", proxied, loaded)).toBe(
        referenceFromPage("null", proxied, loaded),
      );
    }
    expect(rules.screenProbeUrl(`${screen}#x`)).toBe(`${screen}?rakazo_probe=1#x`);
    expect(rules.computerScriptRules("http://10.0.2.2:8787/__computerScreen?botId=bot-1")).toEqual([
      "http://10.0.2.2:8787",
    ]);
    expect(rules.computerScriptRules(screen)).toEqual(["https://app.example.test/*"]);
    expect(rules.computerScriptRules("not a URL")).toEqual([]);
  });

  it("trusts the page's own location.href in the bridge envelope before ArkWeb commits its frame URL", () => {
    const screen = "https://app.example.test/novnc/session/control/1.t/vnc.html";
    const state = JSON.stringify({ rakazoScreen: "connected" });
    const envelope = JSON.stringify({ pageUrl: screen, data: state });
    for (const bridgeFrame of ["", "about:blank"]) {
      expect(rules.trustedComputerBridgeMessage(envelope, bridgeFrame, screen, null)).toBe(state);
      expect(rules.trustedComputerBridgeMessage(state, bridgeFrame, screen, null)).toBeNull();
    }
    // A concrete foreign native frame is never overridden by an envelope's self-reported pageUrl.
    for (const bridgeFrame of [
      "https://elsewhere.example.test/old",
      "https://elsewhere.example.test/novnc/session/control/1.t/vnc.html",
    ]) {
      expect(rules.trustedComputerBridgeMessage(envelope, bridgeFrame, screen, null)).toBeNull();
      expect(rules.trustedComputerBridgeMessage(state, bridgeFrame, screen, null)).toBeNull();
    }
    const foreign = JSON.stringify({ pageUrl: "https://elsewhere.example.test/evil", data: state });
    expect(rules.trustedComputerBridgeMessage(foreign, screen, screen, null)).toBeNull();
    expect(rules.trustedComputerBridgeMessage(state, screen, screen, null)).toBe(state);
    expect(rules.trustedComputerBridgeMessage('{"pageUrl":1}', screen, screen, null)).toBe(
      '{"pageUrl":1}',
    );
    expect(
      rules.trustedComputerBridgeMessage(
        '{"pageUrl":"https://elsewhere.example.test","data":"x"}',
        "",
        screen,
        null,
      ),
    ).toBeNull();
  });

  it("retains a visible stream across token rotation and adopts renewals like Expo", () => {
    const now = 1_710_000_000_000;
    const view = (token: string, expiresAt = now + 60 * 60_000) =>
      `https://app.example/novnc/session/view/${expiresAt}.${token}/embed.html?view_only=true`;
    const control = (token: string) =>
      `https://app.example/novnc/session/control/${now + 60 * 60_000}.${token}/embed.html?view_only=false`;
    const pairs = [
      [view("old"), view("new")],
      [view("old", now + 10 * 60_000), view("new", now + 60 * 60_000)],
      [view("old"), control("new")],
      [view("old"), "https://sandbox.example/stream?authKey=two&view_only=true"],
      [
        "https://sandbox.example/stream?authKey=one&view_only=true",
        "https://sandbox.example/stream?authKey=two&view_only=true",
      ],
    ];
    for (const [held, next] of pairs) {
      expect(rules.retainScreenSource(held, next, now)).toBe(
        referenceRetainSource(held, next, now),
      );
      for (const visible of [true, false]) {
        expect(rules.nextLoadedScreenUrl(held, next, visible, now)).toBe(
          referenceNextLoaded(held, next, visible, now),
        );
      }
    }
    expect(rules.nextLoadedScreenUrl(null, view("new"), true, now)).toBe(view("new"));
    const reused = view("reused", now + 40 * 60_000);
    expect(rules.screenRenewReadAt(reused, now + 20 * 60_000)).toBe(
      referenceRenewReadAt(reused, now + 20 * 60_000),
    );
    expect(rules.screenRenewReadAt(null, now)).toBe(referenceRenewReadAt(null, now));
  });

  it("matches the reconnect state machine through unstable and stable drops", () => {
    const actual = new rules.ComputerReconnect();
    const expected = createScreenReconnect();
    for (const [state, now] of [
      ["loading", 0],
      ["failed", 1],
      ["connected", 2],
      ["disconnected", 3],
      ["failed", 4],
      ["connected", 10],
      ["failed", 11],
      ["connected", 20],
      ["disconnected", 21],
      ["connected", 22],
      ["disconnected", 10_000],
      ["failed", 10_001],
    ] as const) {
      expect(actual.report(state, now), `${state}@${now}`).toBe(expected.report(state, now));
      expect(actual.delayMs()).toBe(expected.delayMs());
    }
    actual.reset();
    expected.reset();
    expect(actual.report("failed", 20_000)).toBe(expected.report("failed", 20_000));
  });

  it("decodes screen messages strictly and maps upstream card visibility", () => {
    expect(rules.screenPageState('{"rakazoScreen":"connected"}')).toBe("connected");
    for (const invalid of [
      '{"rakazoScreen":"connected","detail":"text"}',
      '{"rakazoScreen":"reconnect"}',
      '["connected"]',
      '"connected"',
      "null",
      "not json",
    ]) {
      expect(rules.screenPageState(invalid)).toBeNull();
    }
    expect(rules.computerCardLabel("Needs you", true)).toBe("Needs you");
    expect(rules.computerCardLabel("Needs you", false)).toBe("Waiting");
    expect(rules.computerCardLabel("Done", true)).toBe("Done");
    expect(rules.computerCardCanAnswer("Needs you", true, "bot-1", "run-1", false)).toBe(true);
    expect(rules.computerCardCanAnswer("Needs you", false, "bot-1", "run-1", false)).toBe(false);
    expect(rules.computerCardCanAnswer("Needs you", true, "bot-1", "run-1", true)).toBe(false);
    expect(rules.computerCardCanAnswer("Done", true, "bot-1", "run-1", false)).toBe(false);
    expect(rules.isComputerAllowanceUsed("No computer hours left. Add hours in Billing.")).toBe(
      true,
    );
    expect(rules.isComputerAllowanceUsed("Computer is busy")).toBe(false);
  });
});

describe("Computer orientation restoration", () => {
  it("restores the captured orientation once and drops the window after failure", async () => {
    const apply = vi.fn<(value: number) => Promise<void>>().mockResolvedValue(undefined);
    const host = { read: () => 1, apply };
    const controller = new orientation.ComputerOrientationController();
    await controller.landscape(host);
    await controller.restore();
    await controller.restore();
    expect(apply.mock.calls).toEqual([[2], [1]]);
    apply.mockRejectedValueOnce(new Error("closed"));
    await controller.landscape(host);
    await controller.restore();
    expect(apply.mock.calls.at(-1)).toEqual([1]);
  });

  it("queues restoration behind an in-flight rotation", async () => {
    const rotation = deferred<void>();
    const apply = vi.fn<(value: number) => Promise<void>>((value) =>
      value === 2 ? rotation.promise : Promise.resolve(),
    );
    const controller = new orientation.ComputerOrientationController();
    const rotating = controller.landscape({ read: () => 1, apply });
    await Promise.resolve();
    await Promise.resolve();
    const restoring = controller.restore();
    expect(apply.mock.calls).toEqual([[2]]);
    rotation.resolve();
    await rotating;
    await restoring;
    expect(apply.mock.calls).toEqual([[2], [1]]);
  });
});
