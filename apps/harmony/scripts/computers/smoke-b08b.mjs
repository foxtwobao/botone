// B08b emulator steps: real destinations, real fixture RPC/HTTP writes, native alerts and both themes.
export function createB08bSmokeSteps({
  center,
  dumpNodes,
  findNode,
  fixture,
  sh,
  shot,
  sleep,
  step,
  tap,
  tapExact,
  tapText,
  waitFor,
}) {
  const state = () => JSON.parse(fixture("/__computerState"));
  const settings = () => state().settings;
  const signal = () => fixture("/__signal", { type: "computerUpdates" });
  const back = () => {
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(700);
  };
  const waitState = (label, predicate) => {
    const deadline = Date.now() + 15_000;
    for (;;) {
      const current = state();
      if (predicate(current)) return current;
      if (Date.now() > deadline) throw new Error(`B08b ${label} timed out`);
      sleep(250);
    }
  };
  const waitGone = (label, variants) => {
    const deadline = Date.now() + 12_000;
    for (;;) {
      if (!findNode(...variants)) return;
      if (Date.now() > deadline) throw new Error(`B08b ${label} remained visible`);
      sleep(350);
    }
  };
  const assertSheetActionVisible = (label, actionId, copyVariants) => {
    waitFor(`${label} label`, copyVariants);
    const action = waitFor(label, [actionId]);
    const sheet = findNode("computer-update-sheet");
    if (!sheet) throw new Error(`B08b ${label} sheet bounds missing`);
    const [left, top, right, bottom] = action.bounds;
    const [sheetLeft, sheetTop, sheetRight, sheetBottom] = sheet.bounds;
    if (left < sheetLeft || top < sheetTop || right > sheetRight || bottom > sheetBottom) {
      throw new Error(`B08b ${label} is clipped: action=${action.bounds}, sheet=${sheet.bounds}`);
    }
    return action;
  };
  const assertComputerSizeClearOfPill = (theme) => {
    const size = waitFor(`${theme} computer size`, ["Computer size", "电脑规格", "電腦規格"]);
    const pill = dumpNodes().find((node) => node.id?.startsWith("computer-update-"));
    if (!pill) throw new Error(`B08b ${theme} update pill missing beside computer size`);
    const [left, top, right, bottom] = size.bounds;
    const [pillLeft, pillTop, pillRight, pillBottom] = pill.bounds;
    if (left < pillRight && right > pillLeft && top < pillBottom && bottom > pillTop) {
      throw new Error(
        `B08b ${theme} update pill covers computer size: size=${size.bounds}, pill=${pill.bounds}`,
      );
    }
  };
  const scrollTo = (label, variants) => {
    for (let index = 0; index < 12; index += 1) {
      const hit = findNode(...variants);
      if (hit && hit.bounds[3] > 100 && hit.bounds[1] < 2000) return hit;
      sh("hdc shell uitest uiInput swipe 540 1500 540 650 350");
      sleep(400);
    }
    throw new Error(`B08b ${label} not found after scrolling`);
  };
  const openComputers = () => {
    sh(
      "hdc shell aa start -a EntryAbility -b com.botone.app -A ohos.want.action.viewData --ps harmonySmokeDestination computers",
    );
    sleep(1200);
  };
  const openBotSettings = () => {
    tapText("Alpha");
    waitFor("B08b profile", ["Edit", "编辑", "編輯"]);
    tapText("Edit", "编辑", "編輯");
    waitFor("B08b bot settings", ["Chat settings", "聊天设置", "聊天設定"]);
  };
  const openAdvanced = () => {
    scrollTo("Advanced", ["Advanced", "高级", "高級", "進階"]);
    tapText("Advanced", "高级", "高級", "進階");
    scrollTo("B08b execution settings", ["Agent", "智能体", "代理程式"]);
  };
  const pullRefresh = () => {
    const before = settings().deviceRequests.filter((row) => row.method === "GET").length;
    for (let attempt = 0; attempt < 3; attempt += 1) {
      sh("hdc shell uitest uiInput swipe 540 550 540 1400 500");
      sleep(1200);
      const after = settings().deviceRequests.filter((row) => row.method === "GET").length;
      if (after > before) return;
    }
    throw new Error("B08b pull refresh did not re-read paired devices");
  };
  const dismissAssistantOnboarding = () => {
    if (findNode("小艺对话")) {
      tapText("取消");
      waitGone("assistant onboarding", ["小艺对话"]);
    }
  };
  const updateFixture = {
    id: "update-global",
    botId: "bot-1",
    name: "Alpha",
    action: "update",
    mode: "team",
    status: "running",
    stage: "saving",
  };

  return {
    globalUpdates() {
      step("B08b global update pill, sheet, recovery, dismiss and ordinary navigation", () => {
        dismissAssistantOnboarding();
        if (dumpNodes().some((node) => node.id?.startsWith("computer-update-"))) {
          throw new Error("update pill rendered without an update");
        }
        fixture("/__computerSettings", { updates: [updateFixture] });
        signal();
        waitFor("global update pill", ["computer-update-update-global"]);
        shot("global-update-pill-light");
        tapText("computer-update-update-global");
        waitFor("global update sheet", [
          "Saving your workspace",
          "正在保存工作区",
          "正在儲存工作空間",
        ]);
        assertSheetActionVisible("global update background action", "computer-update-background", [
          "Continue in Background",
          "在后台继续",
          "在背景繼續",
        ]);
        shot("global-update-sheet-light");
        shot("fix-global-update-sheet-light");
        tapText("Continue in Background", "在后台继续", "在背景繼續");
        waitGone("update sheet", ["Continue in Background", "在后台继续", "在背景繼續"]);

        // The floating pill must not consume the destination's normal navigation.
        dismissAssistantOnboarding();
        tapText("Alpha");
        if (findNode("小艺对话")) {
          dismissAssistantOnboarding();
          tapText("Alpha");
        }
        waitFor("ordinary chat with update pill", ["thread-send"]);
        back();
        waitFor("inbox with update pill", ["Beta"]);

        fixture("/__computerSettings", {
          updates: [{ ...updateFixture, status: "failed" }],
        });
        signal();
        try {
          waitFor("failed update pill", ["Update failed", "更新失败", "更新失敗"]);
        } catch (error) {
          throw new Error(
            `${error.message}; fixtureUpdates=${JSON.stringify(settings().updates)}; updateReads=${state().writes.filter((row) => row.procedure === "computer.updates").length}`,
          );
        }
        tapText("computer-update-update-global");
        waitFor("failed update recovery", ["Restore last save", "恢复上次保存", "恢復上次儲存"]);
        waitFor("failed update dismiss", ["Dismiss", "忽略"]);
        shot("global-update-failed-light");
        tapText("Restore last save", "恢复上次保存", "恢復上次儲存");
        waitState("global recovery RPC", (current) =>
          current.writes.some((row) => row.procedure === "computer.recover"),
        );
        waitFor("recovery progress sheet", ["Continue in Background", "在后台继续", "在背景繼續"]);
        assertSheetActionVisible("recovery background action", "computer-update-background", [
          "Continue in Background",
          "在后台继续",
          "在背景繼續",
        ]);
        tapText("Continue in Background", "在后台继续", "在背景繼續");
        tapText("computer-update-update-global");
        tapText("Dismiss", "忽略");
        waitState(
          "dismissUpdate RPC",
          (current) =>
            current.writes.some((row) => row.procedure === "computer.dismissUpdate") &&
            !current.settings.updates.some((update) => update.id === "update-global"),
        );
        fixture("/__computerSettings", { updates: [] });
        signal();
        waitGone("remaining recovery pill", ["computer-update-update-bot-1-recover"]);
      });
    },

    executionSettings() {
      step("B08b execution profile conflict cancel and confirmed switch", () => {
        openBotSettings();
        openAdvanced();
        scrollTo("execution problem status", ["Not installed", "未安装", "未安裝"]);
        scrollTo("execution retry", ["Retry", "重试", "重試"]);
        fixture("/__computerSettings", { executionConflict: true });
        scrollTo("execution picker", ["Built-in", "内置", "內建"]);
        tapText("Built-in", "内置", "內建");
        tapText("Fixture Agent");
        waitFor("stop tasks confirmation", [
          "Stop current tasks?",
          "停止当前任务？",
          "停止目前任務？",
        ]);
        shot("execution-stop-confirm-light");
        tapText("Cancel", "取消");
        if (settings().executionConfigurations["bot-1"]) {
          throw new Error("cancelling conflict changed the execution profile");
        }
        if (
          state().writes.some(
            (row) => row.procedure === "executions.configure" && row.input.stopActiveRuns === true,
          )
        ) {
          throw new Error("cancelling conflict stopped active tasks");
        }
        scrollTo("execution picker after cancel", ["Built-in", "内置", "內建"]);
        tapText("Built-in", "内置", "內建");
        tapText("Fixture Agent");
        tapText("Stop and switch", "停止并切换", "停止並切換");
        waitState(
          "confirmed execution configure",
          (current) =>
            current.writes.some(
              (row) =>
                row.procedure === "executions.configure" && row.input.stopActiveRuns === true,
            ) && current.settings.executionConfigurations["bot-1"]?.profileId === "fixture-agent",
        );
        scrollTo("selected execution profile", ["Fixture Agent"]);
        scrollTo("execution model choices", ["Fake Fast Model"]);
        shot("bot-settings-execution-light");
        back();
        waitFor("profile after execution", ["Edit", "编辑", "編輯"]);
        back();
        waitFor("chat after execution", ["thread-send"]);
      });
    },

    ownComputer() {
      step("B08b Own computer switch saves through bots/setComputer", () => {
        openBotSettings();
        openAdvanced();
        const own = scrollTo("Own computer", ["Own computer", "专属电脑", "專屬電腦"]);
        const y = (own.bounds[1] + own.bounds[3]) / 2;
        const toggle = dumpNodes().find(
          (node) => node.toggle && Math.abs((node.bounds[1] + node.bounds[3]) / 2 - y) < 90,
        );
        if (!toggle) throw new Error("Own computer switch missing");
        tap(...center(toggle.bounds));
        waitFor("Own computer draft Save", ["Save", "保存", "儲存"]);
        tapText("Save", "保存", "儲存");
        waitFor("profile after Own computer save", ["Edit", "编辑", "編輯"]);
        waitState(
          "Own computer write",
          (current) =>
            current.writes.some(
              (row) => row.procedure === "bots.setComputer" && row.input.mode === "dedicated",
            ) && current.computers["bot-1"].mode === "dedicated",
        );
        back();
        waitFor("chat after Own computer", ["thread-send"]);
      });
    },

    maintenanceAndHome() {
      step("B08b maintenance ordering, keep-awake, recover/reset and home restore errors", () => {
        openBotSettings();
        openAdvanced();
        scrollTo("bot-settings keep awake", [
          "Keep computer awake",
          "保持电脑唤醒",
          "讓電腦保持喚醒",
        ]);
        tapText("Keep computer awake", "保持电脑唤醒", "讓電腦保持喚醒");
        tapExact("1 hour", "1 小时", "1 小時");
        waitState("bot-settings keepAwake", (current) =>
          current.writes.some(
            (row) => row.procedure === "computer.keepAwake" && row.input.hours === 1,
          ),
        );
        tapText("Keep computer awake", "保持电脑唤醒", "讓電腦保持喚醒");
        tapExact("Automatic sleep", "自动休眠", "自動休眠");
        waitState(
          "bot-settings automatic sleep",
          (current) => current.computers["bot-1"].awakeHours === 0,
        );

        fixture("/__computerControl", {
          botId: "bot-1",
          state: "error",
          awakeSupported: false,
          canUpdate: true,
        });
        signal();
        scrollTo("maintenance repair", ["Restore last save", "恢复上次保存", "恢復上次儲存"]);
        const nodes = dumpNodes();
        const own = nodes.find((node) =>
          ["Own computer", "专属电脑", "專屬電腦"].includes(node.text),
        );
        const repair = nodes.find((node) =>
          ["Restore last save", "恢复上次保存", "恢復上次儲存"].includes(node.text),
        );
        const home = nodes.find((node) =>
          ["Restore earlier version", "恢复更早的版本", "恢復較早版本"].includes(node.text),
        );
        if (
          !own ||
          !repair ||
          !home ||
          own.bounds[1] > repair.bounds[1] ||
          repair.bounds[1] > home.bounds[1]
        ) {
          throw new Error("Own computer group is not ordered switch → maintenance → home");
        }
        shot("bot-settings-maintenance-light");
        tapText("Restore last save", "恢复上次保存", "恢復上次儲存");
        waitFor("repair confirmation", ["Restore last save?", "恢复上次保存？", "恢復上次儲存？"]);
        tapExact("Restore", "恢复", "恢復");
        waitState("bot-settings recover", (current) =>
          current.writes.some((row) => row.procedure === "computer.recover"),
        );
        waitFor("maintenance opened global sheet", [
          "Continue in Background",
          "在后台继续",
          "在背景繼續",
        ]);
        shot("bot-settings-recovery-sheet-light");
        tapText("Continue in Background", "在后台继续", "在背景繼續");

        fixture("/__computerControl", {
          botId: "bot-1",
          state: "error",
          awakeSupported: false,
          canUpdate: false,
        });
        fixture("/__computerSettings", { repairError: true });
        signal();
        scrollTo("reset repair", ["Restore last save", "恢复上次保存", "恢復上次儲存"]);
        tapText("Restore last save", "恢复上次保存", "恢復上次儲存");
        tapExact("Restore", "恢复", "恢復");
        scrollTo("maintenance repair error", [
          "Could not update computer",
          "无法更新电脑",
          "無法更新電腦",
        ]);
        fixture("/__computerControl", { botId: "bot-1", state: "running" });
        signal();
        waitGone("repair error after the repair branch disappears", [
          "Could not update computer",
          "无法更新电脑",
          "無法更新電腦",
        ]);

        fixture("/__computerControl", { botId: "bot-1", state: "error", canUpdate: false });
        signal();
        scrollTo("reset repair retry", ["Restore last save", "恢复上次保存", "恢復上次儲存"]);
        tapText("Restore last save", "恢复上次保存", "恢復上次儲存");
        tapExact("Restore", "恢复", "恢復");
        waitState(
          "bot-settings reset",
          (current) =>
            current.writes.filter((row) => row.procedure === "computer.reset").length === 2 &&
            current.computers["bot-1"].state === "stopped",
        );

        fixture("/__computerSettings", { restoreError: true });
        scrollTo("home versions", ["Restore earlier version", "恢复更早的版本", "恢復較早版本"]);
        tapText("Restore earlier version", "恢复更早的版本", "恢復較早版本");
        const version = waitFor("home version date", ["2026"]);
        shot("bot-settings-home-versions-light");
        tap(
          ...[
            (version.bounds[0] + version.bounds[2]) / 2,
            (version.bounds[1] + version.bounds[3]) / 2,
          ],
        );
        waitFor("home restore confirmation", [
          "current files stay restorable",
          "当前的文件仍可恢复",
          "目前的檔案仍可還原",
        ]);
        tapExact("Restore", "恢复", "恢復");
        scrollTo("home restore error row", [
          "Could not restore files",
          "无法恢复文件",
          "無法恢復檔案",
        ]);
        tapText("Restore earlier version", "恢复更早的版本", "恢復較早版本");
        const retryVersion = waitFor("home version retry date", ["2026"]);
        tap(
          ...[
            (retryVersion.bounds[0] + retryVersion.bounds[2]) / 2,
            (retryVersion.bounds[1] + retryVersion.bounds[3]) / 2,
          ],
        );
        tapExact("Restore", "恢复", "恢復");
        waitState(
          "home restore success",
          (current) =>
            current.writes.filter((row) => row.procedure === "computer.restoreHomeVersion")
              .length === 2,
        );
        waitGone("home restore error cleared", [
          "Could not restore files",
          "无法恢复文件",
          "無法恢復檔案",
        ]);
        fixture("/__computerSettings", { updates: [] });
        signal();
        fixture("/__computerSettings", { homeReadError: true });
        back();
        waitFor("profile before home reload", ["Edit", "编辑", "編輯"]);
        tapText("Edit", "编辑", "編輯");
        waitFor("settings for home reload", ["Chat settings", "聊天设置", "聊天設定"]);
        openAdvanced();
        scrollTo("home read failure", [
          "Could not load earlier versions",
          "无法加载更早的版本",
          "無法載入先前的版本",
        ]);
        fixture("/__computerSettings", { homeReadError: false });
        back();
        waitFor("profile after maintenance", ["Edit", "编辑", "編輯"]);
        back();
        waitFor("chat after maintenance", ["thread-send"]);
      });
    },

    computersSettings() {
      step(
        "B08b computers size, plan guard, paired-device refresh/remove/404 and empty state",
        () => {
          fixture("/__computerSettings", {
            cloud: {
              savedSize: "standard",
              size: "standard",
              available: ["standard", "large"],
              canManage: true,
            },
            devices: [
              {
                deviceId: "device-office",
                name: "Office Mac",
                platform: "darwin",
                connected: true,
              },
              {
                deviceId: "device-offline",
                name: "Offline PC",
                platform: "linux",
                connected: false,
              },
            ],
            deviceListStatus: 200,
            removeStatus: 200,
            resetDeletes: true,
            updates: [updateFixture],
          });
          signal();
          waitFor("computers update pill", ["computer-update-update-global"]);
          openComputers();
          waitFor("computers destination", ["Office Mac"]);
          waitFor("account computer size", ["Computer size", "电脑规格", "電腦規格"]);
          waitFor("connected device", ["Connected", "已连接", "已連接"]);
          waitFor("offline device", ["Offline", "离线", "離線"]);
          assertComputerSizeClearOfPill("light");
          shot("fix-computers-pill-light");
          tapText("Computer size", "电脑规格", "電腦規格");
          tapText("Extra large", "超大", "特大");
          waitFor("size plan guard", [
            "Your plan does not include this size.",
            "你的方案不包含此规格。",
            "你的方案不包含此規格。",
          ]);
          if (findNode("Upgrade", "升级", "升級"))
            throw new Error("payments-disabled build rendered Upgrade");
          back();
          tapText("Computer size", "电脑规格", "電腦規格");
          tapExact("Large (uses 2× hours)", "大（消耗 2 倍时长）", "大（消耗 2 倍時數）");
          waitState(
            "account size save",
            (current) => current.settings.cloud?.savedSize === "large",
          );
          waitFor("size next-start detail", [
            "Applies on next start.",
            "下次启动时生效。",
            "下次啟動時生效。",
          ]);
          shot("computers-light");
          fixture("/__computerSettings", { updates: [] });
          signal();
          waitGone("computers update pill after size save", ["computer-update-update-global"]);

          tapText("Offline PC");
          waitFor("device remove confirmation", ["Remove Offline PC?", "移除 Offline PC？"]);
          tapText("Cancel", "取消");
          if (settings().deviceDeletes.includes("device-offline")) {
            throw new Error("cancelling device confirmation sent DELETE");
          }
          tapText("Offline PC");
          tapExact("Remove", "移除");
          waitState(
            "paired device DELETE and refresh",
            (current) =>
              current.settings.deviceDeletes.includes("device-offline") &&
              current.settings.deviceRequests.some(
                (row) => row.method === "DELETE" && row.path === "/api/devices/device-offline",
              ) &&
              current.settings.devices.length === 1,
          );
          waitGone("removed offline device", ["Offline PC"]);

          fixture("/__computerSettings", {
            devices: [{ deviceId: "device-ghost", name: "Ghost PC", connected: false }],
            removeStatus: 404,
          });
          const readsBefore = settings().deviceRequests.filter(
            (row) => row.method === "GET",
          ).length;
          pullRefresh();
          waitFor("pull-refreshed device", ["Ghost PC"]);
          if (
            settings().deviceRequests.filter((row) => row.method === "GET").length <= readsBefore
          ) {
            throw new Error("pull refresh did not re-read paired devices");
          }
          tapText("Ghost PC");
          tapExact("Remove", "移除");
          waitState("404 removal", (current) =>
            current.settings.deviceDeletes.includes("device-ghost"),
          );
          if (findNode("Could not remove", "无法移除", "無法移除")) {
            throw new Error("404 device removal showed an error");
          }

          fixture("/__computerSettings", { devices: [], cloud: null, removeStatus: 200 });
          pullRefresh();
          waitFor("paired computer empty state", [
            "No paired computers",
            "没有已配对的电脑",
            "沒有已配對的電腦",
          ]);
          shot("computers-empty-light");
          fixture("/__computerSettings", { deviceListStatus: 500 });
          pullRefresh();
          waitFor("computers load failure", ["Could not load", "无法加载", "無法載入"]);
          waitFor("computers load retry", ["Retry", "重试", "重試"]);
          fixture("/__computerSettings", { deviceListStatus: 200 });
          tapText("Retry", "重试", "重試");
          waitFor("computers retry recovered", [
            "No paired computers",
            "没有已配对的电脑",
            "沒有已配對的電腦",
          ]);
          back();
          waitFor("settings after computers", ["Settings", "设置", "設定"]);
        },
      );
    },

    darkCaptures() {
      step("B08b dark global update and computers settings", () => {
        fixture("/__computerSettings", {
          updates: [{ ...updateFixture, id: "update-dark" }],
          cloud: {
            savedSize: "standard",
            size: "standard",
            available: ["standard", "large"],
            canManage: true,
          },
          devices: [
            { deviceId: "device-office", name: "Office Mac", connected: true },
            { deviceId: "device-offline", name: "Offline PC", connected: false },
          ],
          deviceListStatus: 200,
        });
        signal();
        waitFor("dark global update", ["computer-update-update-dark"]);
        shot("global-update-dark");
        openComputers();
        waitFor("dark computers destination", ["Office Mac"]);
        assertComputerSizeClearOfPill("dark");
        shot("fix-computers-pill-dark");
        shot("computers-dark");
        back();
        waitFor("settings after dark computers", ["Settings", "设置", "設定"]);
        tapText("computer-update-update-dark");
        assertSheetActionVisible(
          "dark global update background action",
          "computer-update-background",
          ["Continue in Background", "在后台继续", "在背景繼續"],
        );
        shot("fix-global-update-sheet-dark");
        tapText("Continue in Background", "在后台继续", "在背景繼續");
        waitGone("dark update sheet", ["Continue in Background", "在后台继续", "在背景繼續"]);
        fixture("/__computerSettings", { updates: [] });
        signal();
      });
    },

    prepareSignOut() {
      fixture("/__computerSettings", {
        updates: [{ ...updateFixture, id: "update-signout", status: "failed" }],
      });
      signal();
      waitFor("update before sign-out", ["computer-update-update-signout"]);
    },

    verifySignedOut() {
      if (dumpNodes().some((node) => node.id?.startsWith("computer-update-"))) {
        throw new Error("signed-out screen retained a computer update pill");
      }
      if (findNode("Update failed", "更新失败", "更新失敗")) {
        throw new Error("signed-out screen retained update failure copy");
      }
      openComputers();
      if (findNode("account-computer-size", "Office Mac")) {
        throw new Error("signed-out smoke Want opened the computers destination");
      }
      waitFor("signed-out smoke Want ignored", [
        "登录 BotONE",
        "Sign in to BotONE",
        "注册 BotONE",
        "Sign up for BotONE",
      ]);
    },
  };
}
