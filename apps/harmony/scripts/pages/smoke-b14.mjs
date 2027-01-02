// Called from Settings before sign-out. Each assertion checks the rendered UI or the state
// changed by the real sandbox bridge, never a write issued by this script on the UI's behalf.
import { chatSwipeRange } from "../computers/smoke-b08a.mjs";

export function createB14SmokeSteps({
  dumpNodes,
  findNode,
  fixture,
  sh,
  shot,
  sleep,
  step,
  tapExact,
  tapText,
  waitFor,
}) {
  const back = () => {
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(700);
  };
  const scrollUntil = (label, variants, swipes = 6) => {
    for (let index = 0; index < swipes && !findNode(...variants); index += 1) {
      sh("hdc shell uitest uiInput swipe 540 1450 540 650 350");
      sleep(400);
    }
    waitFor(label, variants);
  };
  // Starts above the composer, so it scrolls the chat itself even while the keyboard is up.
  const swipeChatUp = () => {
    const [startY, endY] = chatSwipeRange(dumpNodes());
    sh(`hdc shell "uitest uiInput swipe 540 ${startY} 540 ${endY} 350"`);
  };
  // Archived moved from the header to the end of the inbox list, so the spot beside it is no
  // longer the settings control; the gear keeps its own id in either layout.
  const openSettings = () => {
    tapText("inbox-settings");
    waitFor("settings before B14 pages", ["Settings", "设置", "設定"]);
  };
  const PAGE = "Weekly dashboard";
  const waitState = (label, accept) => {
    const deadline = Date.now() + 12_000;
    while (!accept(JSON.parse(fixture("/__pagesState")))) {
      if (Date.now() >= deadline) throw new Error(`Missing Pages transition: ${label}`);
      sleep(250);
    }
  };

  return {
    /** One pass from Settings, back on Settings for the sign-out that follows. */
    pagesFlows() {
      this.settingsEntries();
      this.botProfilePages();
      this.chatPageCard();
    },

    /** Settings → Pages shared with you, and Settings → Pages → one page; back on Settings. */
    settingsEntries() {
      step("b14 settings pages entries", () => {
        fixture("/__pagesReset");
        scrollUntil("pages shared entry", [
          "Pages shared with you",
          "与你共享的页面",
          "與你分享的頁面",
        ]);
        tapText("Pages shared with you", "与你共享的页面", "與你分享的頁面");
        waitFor("shared pages list", [PAGE]);
        shot("pages-shared");
        tapExact(PAGE);
        waitFor("shared review", ["Comments", "评论", "留言"]);
        back();
        waitFor("shared list after review", [PAGE]);
        back();
        waitFor("settings after shared pages", ["Settings", "设置", "設定"]);
        scrollUntil("pages entry", ["Pages", "页面", "頁面"]);
        tapExact("Pages", "页面", "頁面");
        waitFor("pages list", [PAGE, "Group board"]);
        shot("pages-list");
        tapText(PAGE);
        waitFor("page detail", ["Review page", "审阅页面", "審閱頁面"]);
        waitState("live source read", (state) => state.reads > 0);
        waitFor("source answer in the page", ["Live rows: 3"]);
        tapText("Check report");
        waitState("reader state saved", (state) => state.checked);
        shot("page-detail");
        tapExact("Share", "共享", "分享");
        tapExact("Specific people", "特定人员", "特定人員");
        waitState("people", (state) => state.visibility === "people");
        waitFor("account picker", ["Account email", "账户邮箱", "帳號電子郵件"]);
        tapExact("Anyone with the link", "任何拥有链接的人", "任何擁有連結的人");
        waitFor("public link actions", ["Copy link", "复制链接", "複製連結"]);
        shot("page-share");
        tapExact("Only you", "仅自己", "僅限自己");
        waitState("private", (state) => state.visibility === "private");
        back();
        waitFor("saved state on re-open", ["Checked"]);
        tapExact("Comments", "评论", "留言");
        waitFor("review comment", ["Check totals"]);
        tapExact("Ask bot to revise", "让 Bot 修改", "請機器人修改");
        if (findNode("Not now", "暂不", "暫不")) tapExact("Allow", "允许", "允許");
        tapExact("Preview draft", "预览草稿", "預覽草稿");
        waitFor("the new revision", ["Revised totals"]);
        shot("page-draft");
        tapExact("Publish revision", "发布修订版", "發布修訂版");
        waitState("published", (state) => state.published);
        waitFor("review after publish", [
          "Published in revision 3",
          "已在第 3 版发布",
          "已於第 3 版發布",
        ]);
        shot("page-published");
        back();
        waitFor("published document", ["Revised totals"]);
        back();
        waitFor("pages list after detail", [PAGE, "Group board"]);
        back();
        waitFor("settings after pages", ["Settings", "设置", "設定"]);
      });
    },

    /** The bot profile's Pages row opens the list filtered to that bot; back on the inbox. */
    botProfilePages() {
      step("b14 bot profile pages row", () => {
        back();
        waitFor("inbox before bot pages", ["Alpha", "Beta"]);
        tapExact("Alpha");
        waitFor("thread before bot pages", ["thread-send"]);
        // The thread title opens the bot's profile, as the profile step above does.
        tapExact("Alpha");
        waitFor("profile before bot pages", ["Edit", "编辑", "編輯"]);
        scrollUntil("profile pages row", ["Pages", "页面", "頁面"]);
        tapExact("Pages", "页面", "頁面");
        waitFor("bot pages list", [PAGE]);
        shot("bot-pages-list");
        back();
        waitFor("profile after pages", ["Edit", "编辑", "編輯"]);
        back();
        waitFor("thread after bot pages", ["thread-send"]);
        back();
        waitFor("inbox after bot pages", ["Alpha", "Beta"]);
      });
    },

    /** A page block in the chat renders its card; the card opens the page; back on Settings. */
    chatPageCard() {
      step("b14 chat page card", () => {
        tapExact("Alpha");
        waitFor("chat before page card", ["thread-send"]);
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "run.started",
          runId: "smoke-page-run",
          payload: { userId: "user-fake" },
        });
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "thread.message.created",
          runId: "smoke-page-run",
          payload: {
            messageId: "smoke-page-card",
            role: "bot",
            blocks: [{ kind: "page", pageId: "page-1", version: 2, title: "Smoke page card" }],
          },
        });
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "run.completed",
          runId: "smoke-page-run",
        });
        for (
          let index = 0;
          index < 5 && !findNode("Open page", "打开页面", "開啟頁面");
          index += 1
        ) {
          swipeChatUp();
          sleep(400);
        }
        waitFor("page card", ["Smoke page card"]);
        waitFor("page card action", ["Open page", "打开页面", "開啟頁面"]);
        shot("chat-page-card");
        tapText("Open page", "打开页面", "開啟頁面");
        waitFor("page from card", ["Review page", "审阅页面", "審閱頁面"]);
        shot("page-from-card");
        back();
        waitFor("chat after page card", ["thread-send"]);
        back();
        waitFor("inbox after page card", ["Alpha", "Beta"]);
        openSettings();
      });
    },
  };
}
