export function createB06bSmokeSteps({
  center,
  dumpNodes,
  findNode,
  fixture,
  longPressText,
  sh,
  shot,
  sleep,
  step,
  tapExact,
  tapText,
  typeAt,
  waitFor,
  waitForIntegration,
}) {
  return {
    share() {
      step("share a bot as a template and review its status", () => {
        tapText("Alpha");
        waitFor("chat for template sharing", ["thread-send"]);
        tapText("Alpha");
        waitFor("profile for template sharing", ["Edit", "编辑", "編輯"]);
        if (findNode("Could not reach the server", "无法连接服务器", "無法連接伺服器")) {
          sh('hdc shell "uitest uiInput keyEvent Back"');
          waitFor("chat before retrying profile", ["thread-send"]);
          tapText("Alpha");
          waitFor("profile after connection retry", ["Edit", "编辑", "編輯"]);
        }
        tapText("⋯");
        for (
          let index = 0;
          index < 20 && !findNode("Summary", "摘要") && !findNode("Retry", "重试", "重試");
          index += 1
        ) {
          if (findNode("Share as template", "共享为模板", "共享為範本")) {
            tapExact("Share as template", "共享为模板", "共享為範本");
          }
          sleep(400);
        }
        if (findNode("Retry", "重试", "重試")) tapExact("Retry", "重试", "重試");
        waitFor("template share form", ["Summary", "摘要"]);
        shot("share-summary-light");
        const summary = dumpNodes().find((entry) => entry.input);
        if (!summary) throw new Error("template summary field missing");
        typeAt(...center(summary.bounds), "A concise research helper");
        tapExact("Send for review", "提交审核", "送出審核");
        for (
          let index = 0;
          index < 20 &&
          !findNode("Edit", "编辑", "編輯") &&
          !findNode("Could not reach the server", "无法连接服务器", "無法連接伺服器");
          index += 1
        ) {
          sleep(400);
        }
        if (findNode("Could not reach the server", "无法连接服务器", "無法連接伺服器")) {
          tapExact("Send for review", "提交审核", "送出審核");
        }
        waitFor("profile after template review submit", ["Edit", "编辑", "編輯"], 15_000);
        tapText("⋯");
        tapExact("Share as template", "共享为模板", "共享為範本");
        waitFor("pending template review", ["Waiting for an admin", "等待管理员", "等待管理員"]);
        shot("share-review-pending-light");
        fixture("/__botControl", { templateBotId: "bot-1", templateStatus: "approved" });
        fixture("/__signal", { type: "botTemplates" });
        waitFor("listed template status", [
          "Listed in Bot templates",
          "已列入 Bot 模板",
          "已列入機器人範本",
        ]);
        waitFor("stop sharing action", ["Stop sharing", "停止共享", "停止共享"]);
        shot("share-review-listed-light");
        tapExact("Stop sharing", "停止共享");
        waitFor("profile after stop sharing", ["Edit", "编辑", "編輯"], 15_000);
        sh('hdc shell "uitest uiInput keyEvent Back"');
        waitFor("chat after template sharing", ["thread-send"]);
        sh('hdc shell "uitest uiInput keyEvent Back"');
        waitFor("inbox after template sharing", ["Alpha", "Beta"]);
      });
    },

    archive() {
      step("cross-Space archive, delete confirmation and read-only chat", () => {
        sh('hdc shell "uitest uiInput keyEvent Back"');
        waitFor("inbox before archive", ["Alpha", "Beta"]);
        tapText("Alpha copy");
        waitFor("chat before active bot deletion", ["thread-send"]);
        tapText("Alpha copy");
        waitFor("profile before active bot deletion", ["Edit", "编辑", "編輯"]);
        tapText("⋯");
        tapExact("Delete", "删除", "刪除");
        waitFor("active bot delete confirmation", ["Keep memories", "保留记忆", "保留記憶"]);
        fixture("/__botControl", { holdRemove: true });
        tapExact("Keep memories", "保留记忆", "保留記憶");
        sh('hdc shell "uitest uiInput keyEvent Back"');
        sh('hdc shell "uitest uiInput keyEvent Back"');
        waitFor("inbox during active bot deletion", ["Alpha", "Beta"]);
        tapExact("Archived", "已归档", "已歸檔");
        waitFor("cross-Space archive", ["Second Archive"]);
        waitFor("default Space archive", ["Gamma"]);
        shot("archive-cross-space-light");
        const archiveState = () => JSON.parse(fixture("/__archiveState"));
        const restoresBefore = archiveState().writes.filter(
          (row) => row.path === "/rpc/bots/restore",
        ).length;
        longPressText("Gamma");
        waitFor("blocked archive restore menu", ["Restore", "恢复", "復原"]);
        shot("archive-restore-blocked-light");
        tapExact("Restore", "恢复", "復原");
        const restoresAfter = archiveState().writes.filter(
          (row) => row.path === "/rpc/bots/restore",
        ).length;
        if (restoresAfter !== restoresBefore) {
          throw new Error("blocked Restore emitted bots/restore during active bot deletion");
        }
        sh('hdc shell "uitest uiInput keyEvent Back"');
        fixture("/__botControl", { releaseRemove: true });
        sleep(900);
        fixture("/__archiveControl", { failSpace: "space-second" });
        fixture("/__signal", { type: "roster" });
        waitFor("partial archive failure", [
          "Could not load chats",
          "无法加载聊天列表",
          "無法載入聊天清單",
        ]);
        waitFor("successful archive rows retained", ["Gamma", "Second Archive"]);
        shot("archive-partial-failure-light");
        fixture("/__archiveControl", { failSpace: "" });
        tapExact("Retry", "重试", "重試");
        sleep(900);
        longPressText("Second Archive");
        waitFor("archive row menu", ["Restore", "恢复", "復原"]);
        waitFor("archive delete action", ["Delete", "删除", "刪除"]);
        shot("archive-actions-light");
        tapExact("Delete", "删除", "刪除");
        waitFor("permanent delete confirmation", [
          "Its conversation, files, and routines",
          "它的对话、文件和例行任务",
          "它的對話、檔案和例行任務",
        ]);
        shot("archive-delete-confirmation-light");
        tapExact("Cancel", "取消");
        fixture("/__threadEvent", {
          botId: "bot-3",
          type: "thread.message.created",
          runId: "archived-read-only-run",
          payload: {
            messageId: "archived-read-only-ask",
            role: "bot",
            blocks: [
              {
                kind: "ask",
                text: "Allow archived write?",
                status: "pending",
                actions: [{ id: "allow", label: "Allow" }],
              },
              { kind: "computer", state: "Needs you", text: "Archived computer request" },
            ],
          },
        });
        tapText("Gamma");
        waitFor("archived read-only chat", ["Gamma"]);
        waitFor("archived pending ask", ["Allow archived write?"]);
        waitFor("archived computer card", ["Archived computer request"]);
        if (dumpNodes().some((entry) => entry.text === "Allow" || entry.text === "允许")) {
          throw new Error("archived read-only ask still has an answer button");
        }
        if (findNode("Skip", "跳过", "跳過") || findNode("I’m done", "我已完成", "我做完了")) {
          throw new Error("archived computer card still has release actions");
        }
        if (findNode("computer-card-open", "computer-card-open-single", "computer-card-preview")) {
          throw new Error("archived computer card still opens or fetches its preview");
        }
        sleep(1000);
        if (findNode("thread-send"))
          throw new Error("archived chat still has an editable composer");
        shot("archive-read-only-light");
        sh('hdc shell "uitest uiInput keyEvent Back"');
        waitFor("inbox after archived chat", ["Alpha", "Beta"]);
        tapText("Alpha");
        waitFor("composer after archived chat", ["thread-send"]);
      });
    },

    templates() {
      step("bot templates entry, detail disclosures and version refresh", () => {
        tapText("Integrations", "集成", "整合");
        waitFor("integrations for templates", ["Add custom", "添加自定义", "新增自訂項目"]);
        for (let index = 0; index < 5 && !findNode("Templates", "模板", "範本"); index += 1) {
          sh("hdc shell uitest uiInput swipe 540 1450 540 750 350");
          sleep(400);
        }
        tapExact("Templates", "模板", "範本");
        waitFor("bot template list", ["Morning briefing", "晨间简报", "晨間簡報"]);
        shot("templates-light");
        tapText("Morning briefing", "晨间简报", "晨間簡報");
        waitFor("template create action", ["Create bot", "创建 Bot", "建立機器人"]);
        shot("template-detail-light");
        fixture("/__botControl", { bumpTemplate: "morning-briefing" });
        tapExact("Create bot", "创建 Bot", "建立機器人");
        waitFor("changed template notice", [
          "This template was just updated",
          "此模板刚刚更新",
          "此範本剛剛更新",
        ]);
        shot("template-version-alert-light");
        tapExact("OK", "确定", "確定");
        tapText("Instructions", "指令", "指令");
        for (
          let index = 0;
          index < 4 && !findNode("You write the user's morning briefing");
          index += 1
        ) {
          sh("hdc shell uitest uiInput swipe 540 1500 540 800 350");
          sleep(400);
        }
        waitFor("expanded template instructions", ["You write the user's morning briefing"]);
        shot("template-adds-light");
        tapText("Instructions", "指令");
        for (let index = 0; index < 6 && !findNode("Gmail"); index += 1) {
          sh("hdc shell uitest uiInput swipe 540 1500 540 650 350");
          sleep(400);
        }
        waitFor("template Works with", ["Works with", "配合使用的应用", "搭配使用的應用程式"]);
        waitFor("template connector row", ["Gmail"]);
        shot("template-works-with-light");
        sh('hdc shell "uitest uiInput keyEvent Back"');
        waitFor("templates after detail", ["Morning briefing", "晨间简报", "晨間簡報"]);
        sh('hdc shell "uitest uiInput keyEvent Back"');
        waitFor("integrations after templates", ["Add custom", "添加自定义", "新增自訂項目"]);
        sh('hdc shell "uitest uiInput keyEvent Back"');
        waitFor("settings after templates", ["Settings", "设置"]);
      });
    },

    skills() {
      step("skills navigation and directory search", () => {
        tapText("Skills", "技能");
        waitFor("your skills", ["Your skills", "你的技能"]);
        tapText("Meeting notes");
        waitFor("skill editor", ["List decisions and actions."]);
        waitFor("skill save", ["Save", "保存", "儲存"]);
        sh('hdc shell "uitest uiInput keyEvent Back"');
        waitFor("skills after editor", ["Your skills", "你的技能"]);
        tapText("New skill", "新建技能", "新增技能");
        waitFor("new skill organization choice", [
          "Share with organization",
          "与组织共享",
          "與組織共用",
        ]);
        sh('hdc shell "uitest uiInput keyEvent Back"');
        waitFor("skills after new editor", ["Your skills", "你的技能"]);
        const search = dumpNodes().find((entry) => entry.input);
        if (!search) throw new Error("skill search field missing");
        typeAt(...center(search.bounds), "gmail");
        sh('hdc shell "uitest uiInput keyEvent 2054"');
        if (dumpNodes().find((entry) => entry.input)?.text !== "gmail") {
          throw new Error("skill search did not retain the exact query");
        }
        for (let index = 0; index < 4 && !findNode("Gmail Helper"); index += 1) {
          sh("hdc shell uitest uiInput swipe 540 1500 540 750 350");
          sleep(400);
        }
        waitFor("skills.sh directory result", ["Gmail Helper"]);
        waitForIntegration("skill directory RPC", (state) =>
          state.writes.some(
            (row) =>
              row.procedure === "/rpc/marketplace/skillDirectorySearch" &&
              row.input?.query === "gmail",
          ),
        );
        for (let index = 0; index < 2 && !findNode("Settings", "设置", "設定"); index += 1) {
          sh('hdc shell "uitest uiInput keyEvent Back"');
          sleep(700);
        }
        waitFor("settings after skills", ["Settings", "设置"]);
      });
    },

    skillsTemplates() {
      step("skills opens the same bot templates destination", () => {
        tapText("Skills", "技能");
        waitFor("skills for templates", ["Your skills", "你的技能"]);
        for (
          let index = 0;
          index < 4 && !findNode("Bot templates", "Bot 模板", "機器人範本");
          index += 1
        ) {
          sh("hdc shell uitest uiInput swipe 540 1500 540 800 350");
          sleep(400);
        }
        tapExact("Bot templates", "Bot 模板", "機器人範本");
        waitFor("templates from skills", ["Morning briefing", "晨间简报", "晨間簡報"]);
        sh('hdc shell "uitest uiInput keyEvent Back"');
        waitFor("skills after templates", ["Your skills", "你的技能"]);
        sh('hdc shell "uitest uiInput keyEvent Back"');
        waitFor("settings after skills templates", ["Settings", "设置"]);
      });
    },
  };
}
