// B08a real emulator steps. Native layout proves destinations and controls; fixture state proves writes.

/** The start and end y of a swipe that scrolls the chat itself, from one layout dump. */
export function chatSwipeRange(nodes) {
  const composerTop = nodes.find((entry) => entry.id === "thread-attach")?.bounds[1] ?? 1510;
  const headerBottom = nodes.find((entry) => entry.id === "thread-actions")?.bounds[3] ?? 590;
  return [composerTop - 60, headerBottom + 60];
}

export function createB08aSmokeSteps({
  dumpNodes,
  fixture,
  findNode,
  sh,
  shot,
  sleep,
  step,
  tapExact,
  tapText,
  waitFor,
}) {
  const computerState = () => JSON.parse(fixture("/__computerState"));
  const waitForComputer = (label, predicate) => {
    const deadline = Date.now() + 12_000;
    for (;;) {
      const state = computerState();
      if (predicate(state)) return state;
      if (Date.now() > deadline) throw new Error(`waitForComputer(${label}) timed out`);
      sleep(200);
    }
  };
  const signal = () => fixture("/__signal", { type: "computerUpdates" });
  const back = () => {
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(700);
  };
  // Rows outside the chat viewport are not reported at all, and the send leaves the soft keyboard
  // up, which shrinks that viewport to the strip above the composer. A swipe that starts at a
  // fixed point near the screen bottom then starts on the keyboard: the chat does not move and
  // the gesture types into the draft. Start just above the composer and end just below the header.
  const swipeChatUp = () => {
    const [startY, endY] = chatSwipeRange(dumpNodes());
    sh(`hdc shell "uitest uiInput swipe 540 ${startY} 540 ${endY} 350"`);
  };
  const scrollChatTo = (...variants) => {
    for (let index = 0; index < 5 && !findNode(...variants); index += 1) {
      swipeChatUp();
      sleep(400);
    }
  };

  return {
    lightBaseline() {
      step("light theme baseline", () => {
        tapText("inbox-settings");
        waitFor("settings before light captures", ["Settings", "设置"]);
        tapText("General", "通用", "一般");
        tapText("Appearance", "外观", "外觀");
        tapText("Light", "浅色", "淺色");
        sleep(700);
        back();
        back();
        waitFor("inbox in light theme", ["Alpha", "Beta"]);
      });
    },

    profileAndDesktop() {
      step("bot computer preview, control, keyboard, orientation and disk cleanup", () => {
        fixture("/__computerControl", {
          botId: "bot-1",
          state: "running",
          mode: "team",
          awakeSupported: true,
          canUpdate: true,
        });
        signal();
        tapText("Alpha");
        waitFor("profile computer row", ["Computer", "电脑", "電腦"]);
        waitFor("computer running subtitle", ["Running", "运行中", "執行中"]);
        shot("bot-profile-computer-light");
        tapExact("Computer", "电脑", "電腦");
        for (let attempt = 0; attempt < 3 && !findNode("computer-preview"); attempt += 1) {
          if (findNode("Could not reach the server", "无法连接服务器", "無法連接伺服器")) {
            back();
            waitFor("profile before preview retry", ["Computer", "电脑", "電腦"]);
            tapExact("Computer", "电脑", "電腦");
          }
          sleep(500);
        }
        waitFor("computer page", ["computer-preview"]);
        waitFor("running ArkWeb preview", ["computer-screen-preview"]);
        shot("computer-running-light");

        fixture("/__computerControl", { botId: "bot-1", control: "other" });
        signal();
        tapText("computer-take-control");
        waitFor("other member control refusal", [
          "Someone else is using this computer",
          "其他成员正在使用这台电脑",
        ]);
        shot("computer-takeover-refused-light");
        fixture("/__computerControl", { botId: "bot-1", control: "none" });
        signal();
        sleep(500);

        tapText("computer-preview");
        waitFor("full computer window", ["computer-close"]);
        shot("computer-full-view-light");
        tapText("computer-full-take-control");
        waitFor("interactive ArkWeb desktop", ["computer-screen-control"], 15_000);
        waitFor("computer keyboard bar", ["Ctrl"]);
        tapExact("Ctrl");
        shot("computer-keyboard-ctrl-light");
        tapExact("Esc");
        waitForComputer("Ctrl+Escape keyboard command", (state) =>
          state.writes.some(
            (row) =>
              row.procedure === "screen.keyboard" &&
              row.input.command?.name === "Escape" &&
              row.input.command?.control,
          ),
        );
        tapExact("Tab");
        waitForComputer("Tab keyboard command", (state) =>
          state.writes.some(
            (row) => row.procedure === "screen.keyboard" && row.input.command?.name === "Tab",
          ),
        );
        tapText("computer-orientation");
        waitFor("portrait restore action", ["Portrait", "竖屏", "直向"]);
        shot("computer-landscape-light");
        // No /__signal: the mounted page's own status poll must reveal the lost control.
        fixture("/__computerControl", { botId: "bot-1", control: "none" });
        waitFor("take control after automatic status poll", ["computer-full-take-control"]);
        tapText("computer-full-take-control");
        waitFor(
          "interactive desktop after landscape takeover",
          ["computer-screen-control"],
          15_000,
        );
        waitFor("landscape kept across open", ["Portrait", "竖屏", "直向"]);
        shot("computer-landscape-retake-control");
        // A takeover request also arrives through status, not a test-only notification.
        fixture("/__computerControl", { botId: "bot-1", takeoverRequested: true });
        waitFor("takeover answers after automatic status poll", [
          "I’m done",
          "我已完成",
          "我做完了",
        ]);
        shot("computer-auto-refresh-no-signal");
        fixture("/__computerControl", { botId: "bot-1", takeoverRequested: false });
        signal();
        waitFor("computer hand back after automatic poll", [
          "Hand back control",
          "交还控制权",
          "交還控制權",
        ]);
        tapText("computer-orientation");
        waitFor("landscape action restored", ["Landscape", "横屏", "橫向"]);
        fixture("/__computerControl", { botId: "bot-1", takeoverRequested: true });
        signal();
        waitFor("computer takeover answers", ["I’m done", "我已完成", "我做完了"]);
        const takeoverClose = findNode("computer-close");
        const takeoverSkip = findNode("Skip", "跳过", "跳過");
        if (!takeoverClose || !takeoverSkip || takeoverClose.bounds[3] > takeoverSkip.bounds[1]) {
          throw new Error("takeover actions displaced the full-window close control");
        }
        shot("computer-takeover-actions-light");
        fixture("/__computerControl", { botId: "bot-1", takeoverRequested: false });
        signal();
        waitFor("computer hand back", ["Hand back control", "交还控制权", "交還控制權"]);
        tapText("computer-close");
        waitFor("closed full computer", ["computer-preview"]);
        waitForComputer("lease handed back on close", (state) =>
          state.computers["bot-1"].releases.some((row) => row.leaseId === "lease-bot-1-2"),
        );

        fixture("/__computerControl", { botId: "bot-1", diskFullPercent: 91 });
        signal();
        waitFor("disk warning", ["91% full", "91% 空间", "91% 空間"]);
        shot("computer-disk-warning-light");
        tapExact("Dismiss", "忽略", "忽略");
        waitForComputer(
          "disk warning dismissed",
          (state) => state.computers["bot-1"].diskDismissedPercent === 91,
        );
        fixture("/__computerControl", { botId: "bot-1", diskFullPercent: 92 });
        signal();
        waitFor("disk cleanup action", ["92% full", "92% 空间", "92% 空間"]);
        tapExact("Clean up", "清理", "清理");
        const consentDeadline = Date.now() + 5_000;
        let consent = null;
        while (Date.now() < consentDeadline && !consent) {
          consent = findNode("Allow", "允许");
          if (!consent) sleep(300);
        }
        for (let attempt = 0; attempt < 6 && findNode("Allow", "允许"); attempt += 1) {
          tapExact("Allow", "允许");
          sleep(700);
        }
        if (findNode("Not now", "暂不")) throw new Error("disk cleanup consent did not close");
        waitForComputer(
          "disk cleanup request",
          (state) => state.computers["bot-1"].diskDismissedPercent === 92,
        );
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "run.completed",
          runId: "thread-bot-1-send-1",
        });

        fixture("/__computerControl", { botId: "bot-1", state: "suspended" });
        signal();
        waitFor("asleep computer", [
          "Computer is asleep. Take control to wake it.",
          "电脑已休眠。接管控制即可唤醒。",
          "電腦已休眠。接管控制即可喚醒。",
        ]);
        shot("computer-asleep-light");
        fixture("/__computerControl", { botId: "bot-1", state: "booting" });
        signal();
        waitFor("booting computer", [
          "Booting live desktop…",
          "正在启动实时桌面…",
          "正在啟動即時桌面…",
        ]);
        shot("computer-booting-light");
        fixture("/__computerControl", { botId: "bot-1", state: "running" });
        signal();
        waitFor("restored running preview", ["computer-screen-preview"]);
        const loadsBeforeDrop = computerState().computers["bot-1"].screenLoads;
        fixture("/__computerControl", { botId: "bot-1", screenEvent: "dropOnce" });
        tapText("computer-mode-private");
        waitForComputer(
          "private computer mode",
          (state) =>
            state.computers["bot-1"].mode === "dedicated" &&
            state.computers["bot-1"].state === "running",
        );
        if (findNode("Reconnect", "重新连接", "重新連線")) {
          tapExact("Reconnect", "重新连接", "重新連線");
        }
        waitForComputer(
          "screen reconnect after a real page drop",
          (state) => state.computers["bot-1"].screenLoads >= loadsBeforeDrop + 2,
        );
        waitFor("private running ArkWeb preview", ["computer-screen-preview"]);
        shot("computer-private-light");
        for (let index = 0; index < 5 && !findNode("computer-awake"); index += 1) {
          sh("hdc shell uitest uiInput swipe 540 1450 540 700 350");
          sleep(350);
        }
        waitFor("keep computer awake row", ["computer-awake"]);
        tapText("Keep computer awake", "保持电脑唤醒", "讓電腦保持喚醒");
        waitFor("keep awake duration menu", ["4 hours", "4 小时", "4 小時"]);
        shot("computer-awake-menu-light");
        tapExact("4 hours", "4 小时", "4 小時");
        waitForComputer(
          "four hour keep awake",
          (state) => state.computers["bot-1"].awakeHours === 4,
        );
        waitFor("keep awake until value", ["Until", "直到"]);
        shot("computer-awake-light");
        tapText("Keep computer awake", "保持电脑唤醒", "讓電腦保持喚醒");
        waitFor("automatic sleep menu", ["Automatic sleep", "自动休眠", "自動休眠"]);
        tapExact("Automatic sleep", "自动休眠", "自動休眠");
        waitForComputer(
          "automatic sleep restored",
          (state) => state.computers["bot-1"].awakeHours === 0,
        );
        back();
        waitFor("profile after computer", ["Routines", "例行任务", "例行任務"]);
        if (!findNode("Computer", "电脑", "電腦"))
          throw new Error("Computer row missing after return");
        back();
        waitFor("chat after computer", ["thread-send"]);
      });
    },

    darkCaptures() {
      step("computer dark preview and full desktop", () => {
        back();
        waitFor("inbox before dark computer", ["Alpha", "Beta"]);
        tapText("Alpha");
        waitFor("chat for dark computer", ["thread-send"]);
        tapText("Alpha");
        waitFor("profile for dark computer", ["Computer", "电脑", "電腦"]);
        tapExact("Computer", "电脑", "電腦");
        waitFor("dark computer preview", ["computer-screen-preview"]);
        shot("computer-running-dark");
        tapText("computer-preview");
        waitFor("dark full computer", ["computer-close"]);
        shot("computer-full-view-dark");
        tapText("computer-close");
        waitFor("closed dark full computer", ["computer-preview"]);
        back();
        waitFor("profile after dark computer", ["Routines", "例行任务", "例行任務"]);
        back();
        waitFor("chat after dark computer", ["thread-send"]);
        back();
        waitFor("inbox after dark computer", ["Alpha", "Beta"]);
        tapText("inbox-settings");
        waitFor("settings after dark computer", ["Settings", "设置"]);
      });
    },

    chatCard() {
      step("computer chat card preview, Skip and Open computer", () => {
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "run.started",
          runId: "smoke-computer-run",
          payload: { userId: "user-fake" },
        });
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "thread.message.created",
          runId: "smoke-computer-run",
          payload: {
            messageId: "smoke-computer-card",
            role: "bot",
            blocks: [{ kind: "computer", state: "Needs you", text: "Sign in to the test site" }],
          },
        });
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "computer.takeover.requested",
          runId: "smoke-computer-run",
          payload: { userId: "user-fake" },
        });
        waitFor("computer card", ["Sign in to the test site"]);
        scrollChatTo("computer-card-preview");
        waitFor("computer card preview", ["computer-card-preview"]);
        shot("chat-computer-card-light");
        scrollChatTo("computer-card-open");
        waitFor("computer card open", ["computer-card-open"]);
        shot("chat-computer-card-actions-light");
        tapExact("Skip", "跳过", "跳過");
        waitForComputer("card Skip release", (state) =>
          state.computers["bot-1"].releases.some(
            (row) => row.runId === "smoke-computer-run" && row.reason === "skipped",
          ),
        );
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "thread.message.updated",
          runId: "smoke-computer-run",
          payload: {
            messageId: "smoke-computer-card",
            role: "bot",
            blocks: [{ kind: "computer", state: "Skipped", text: "Sign in to the test site" }],
          },
        });
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "run.completed",
          runId: "smoke-computer-run",
        });
        waitFor("settled computer card", ["Skipped", "已跳过", "已略過"]);
        shot("chat-computer-card-settled-light");

        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "run.started",
          runId: "smoke-computer-open-run",
          payload: { userId: "user-fake" },
        });
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "thread.message.created",
          runId: "smoke-computer-open-run",
          payload: {
            messageId: "smoke-computer-open-card",
            role: "bot",
            blocks: [{ kind: "computer", state: "Needs you", text: "Open the desktop" }],
          },
        });
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "computer.takeover.requested",
          runId: "smoke-computer-open-run",
          payload: { userId: "user-fake" },
        });
        waitFor("second computer card", ["Open the desktop"]);
        scrollChatTo("computer-card-open");
        tapText("computer-card-open");
        waitFor("computer destination from card", ["computer-preview"]);
        shot("chat-computer-open-light");
        back();
        waitFor("chat after computer card", ["thread-send"]);
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "run.completed",
          runId: "smoke-computer-open-run",
        });
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "run.started",
          runId: "smoke-computer-other-run",
          payload: { userId: "user-other" },
        });
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "thread.message.updated",
          runId: "smoke-computer-other-run",
          payload: {
            messageId: "smoke-computer-open-card",
            role: "bot",
            blocks: [{ kind: "computer", state: "Needs you", text: "Wait for another member" }],
          },
        });
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "computer.takeover.requested",
          runId: "smoke-computer-other-run",
          payload: { userId: "user-other" },
        });
        waitFor("other member computer card", ["Wait for another member"]);
        waitFor("other member waiting label", ["Waiting", "等待中"]);
        const answers = dumpNodes().filter((entry) =>
          ["Skip", "跳过", "跳過", "I’m done", "我已完成", "我做完了"].includes(entry.text),
        );
        if (answers.length > 0) {
          throw new Error("another member's computer request exposed answer buttons");
        }
        scrollChatTo("computer-card-open-single");
        waitFor("other member full-width open", ["computer-card-open-single"]);
        shot("chat-computer-card-other-member");
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "thread.message.updated",
          runId: "smoke-computer-other-run",
          payload: {
            messageId: "smoke-computer-open-card",
            role: "bot",
            blocks: [{ kind: "computer", state: "Done", text: "Wait for another member" }],
          },
        });
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "run.completed",
          runId: "smoke-computer-other-run",
        });
        // Keep the next real card in the live viewport after these extra computer-card fixtures.
        swipeChatUp();
        sleep(400);
      });
    },
  };
}
