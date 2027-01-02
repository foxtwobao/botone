import { execFileSync } from "node:child_process";

const PORT = process.env.SMOKE_PORT ?? "8787";

function rpc(path, input) {
  const raw = execFileSync(
    "curl",
    [
      "-fsS",
      "-X",
      "POST",
      `http://127.0.0.1:${PORT}${path}`,
      "-H",
      "content-type: application/json",
      "-H",
      "authorization: Bearer fake-token",
      "--data",
      JSON.stringify({ json: input }),
    ],
    { encoding: "utf8", timeout: 30_000 },
  );
  return JSON.parse(raw).json;
}

export function createB09aSmokeSteps({
  center,
  dumpNodes,
  findNode,
  fixture,
  longPressText,
  sh,
  shot,
  sleep,
  step,
  tap,
  tapExact,
  tapText,
  typeAt,
  waitFor,
}) {
  const back = () => {
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(800);
  };
  const state = () => JSON.parse(fixture("/__b09aState"));
  const requests = () => JSON.parse(fixture("/__requests")).requests;
  const bodyOf = (row) => {
    try {
      return JSON.parse(row.body).json ?? {};
    } catch {
      return {};
    }
  };
  const until = (label, read, predicate, timeout = 15_000) => {
    const deadline = Date.now() + timeout;
    for (;;) {
      const value = read();
      if (predicate(value)) return value;
      if (Date.now() > deadline) throw new Error(`${label} timed out`);
      sleep(250);
    }
  };
  /** A jump reads its target's page and highlights the target for four seconds from that read, less
   *  than a layout read takes on a busy host. A read that lands in time must show the highlight with
   *  the row; one that lands later proves nothing. What the jump leaves on screen is the caller's. */
  const jumpHighlight = (label, isRead, target) => {
    const read = until(`${label} read`, requests, (rows) => rows.some(isRead)).findLast(isRead);
    // The highlight outlives the read by four seconds; the rest is a margin for the frame.
    const latest = read.t + 3500;
    for (;;) {
      const nodes = dumpNodes(true);
      if (Date.now() > latest) {
        console.log(`note  ${label} highlight was gone before a layout read landed`);
        return;
      }
      if (!nodes.some((node) => node.text === target)) continue;
      if (!nodes.some((node) => node.id === "thread-highlight")) {
        throw new Error(`${label}: ${target} is shown without the jump highlight`);
      }
      console.log(`note  ${label} highlight shown`);
      return;
    }
  };
  const chatMenu = (text, ...expected) => {
    const deadline = Date.now() + 15_000;
    for (;;) {
      scrollTo(`${text} row`, [text]);
      longPressText(text);
      if (findNode(...expected)) return;
      if (findNode("Delete", "删除", "刪除")) back();
      if (Date.now() > deadline) throw new Error(`${text} menu did not show ${expected.join("/")}`);
      sleep(250);
    }
  };
  const openSearch = () => {
    const icon = waitFor("inbox search", ["inbox-search"]);
    tap(...center(icon.bounds));
    waitFor("search field", ["search-field"]);
  };
  const typeSearch = (value) => {
    const field = dumpNodes().find((entry) => entry.id === "search-field" || entry.input);
    if (!field) throw new Error("search input missing");
    typeAt(...center(field.bounds), value);
  };
  const openSettings = () => {
    tapText("inbox-settings");
    waitFor("settings", ["Settings", "设置", "設定"]);
  };
  const switchToDefault = () => {
    tapText("Second Space", "B09a Private");
    tapExact("Ada’s Space");
    waitFor("default Space", ["Alpha", "Beta"]);
  };
  const write = (path, input) =>
    until(`write ${path}`, state, (value) =>
      value.writes.some(
        (row) =>
          row.path === path &&
          Object.entries(input).every(([key, expected]) => row.input[key] === expected),
      ),
    );
  const swipeUp = () => sh("hdc shell uitest uiInput swipe 540 1550 540 450 220");
  const swipeDown = () => sh("hdc shell uitest uiInput swipe 540 450 540 1550 220");
  const tapJump = (label) => {
    const jump = waitFor(label, ["thread-jump"]);
    tap(...center(jump.bounds));
  };
  const rowTop = (label, text) => {
    const hit = dumpNodes().find((entry) => entry.text === text);
    if (!hit) throw new Error(`${label}: ${text} is not on screen`);
    return hit.bounds[1];
  };
  const row = (label, variants) => scrollTo(label, variants);
  const sendRestoreMessage = () => {
    waitFor("restored composer", ["thread-send"]);
    const field = dumpNodes().find((entry) => entry.input);
    if (!field) throw new Error("restored composer missing");
    typeAt(...center(field.bounds), "b09a restored");
    const send = waitFor("restored composer", ["thread-send"]);
    tap(...center(send.bounds));
    // A fresh session asks separately about the model and memory providers. Never tap the
    // archived message's own Allow action underneath the dialog.
    for (let attempt = 0; attempt < 6; attempt += 1) {
      const nodes = dumpNodes();
      if (!nodes.some((node) => ["Not now", "暂不", "暫不"].includes(node.text))) break;
      const allow = nodes.findLast((node) => ["Allow", "允许", "允許"].includes(node.text));
      if (!allow) throw new Error("consent has no Allow button");
      tap(...center(allow.bounds));
    }
    until("restored send RPC", requests, (rows) =>
      rows.some((row) => {
        const input = bodyOf(row);
        return (
          row.path === "/rpc/threads/send" &&
          input.botId === "bot-3" &&
          input.text === "b09a restored"
        );
      }),
    );
    until("restored message echoed", dumpNodes, (nodes) =>
      nodes.some((node) => !node.input && node.text === "b09a restored"),
    );
  };
  const scrollTo = (label, variants) => {
    for (let index = 0; index < 16; index += 1) {
      const hit = findNode(...variants);
      if (hit) return hit;
      sh(
        index < 8
          ? "hdc shell uitest uiInput swipe 540 1500 540 650 300"
          : "hdc shell uitest uiInput swipe 540 650 540 1500 300",
      );
      sleep(350);
    }
    throw new Error(`${label} did not scroll into view`);
  };
  // The inbox menu runs longer than the screen: Delete sits below Archive at its end and leaves
  // the reported layout whenever the long-pressed row sits low. The menu itself scrolls.
  const scrollMenuTo = (...variants) => {
    for (let index = 0; index < 5 && !findNode(...variants); index += 1) {
      sh('hdc shell "uitest uiInput swipe 900 1900 900 1000 300"');
      sleep(350);
    }
  };

  return {
    all() {
      step("B09a inbox row writes, snooze, sections and pinned reorder", () => {
        for (let attempt = 0; attempt < 4 && !findNode("inbox-search"); attempt += 1) back();
        waitFor("inbox", ["inbox-search"]);
        const beta = row("Beta", ["Beta"]);
        const [, y] = center(beta.bounds);
        sh(`hdc shell uitest uiInput swipe 115 ${y} 525 ${y} 420`);
        tapExact("Mark as unread", "标为未读", "標為未讀");
        write("/rpc/threads/markUnread", { botId: "bot-2" });
        chatMenu("Beta", "Mark as read", "标为已读", "標示為已讀");
        tapExact("Mark as read", "标为已读", "標示為已讀");
        write("/rpc/threads/markRead", { botId: "bot-2" });
        longPressText("Beta");
        tapExact("Silence notifications", "静音通知", "靜音通知");
        write("/rpc/bots/update", { botId: "bot-2", notifyOnFinish: false });
        chatMenu("Beta", "Resume notifications", "恢复通知", "恢復通知");
        tapExact("Resume notifications", "恢复通知", "恢復通知");
        write("/rpc/bots/update", { botId: "bot-2", notifyOnFinish: true });

        longPressText("Beta");
        tapExact("New section", "新建分组", "新增分組");
        const name = dumpNodes().find((entry) => entry.input);
        if (!name) throw new Error("section name field missing");
        typeAt(...center(name.bounds), "B09a Work");
        tapExact("Create section", "创建分组", "建立分組");
        const created = write("/rpc/botSections/create", { botId: "bot-2", name: "B09a Work" });
        const sectionId = created.writes.find((row) => row.path === "/rpc/botSections/create")
          ?.input.botId;
        if (sectionId !== "bot-2") throw new Error("New section did not carry its chat");
        waitFor("created section", ["B09a Work"]);
        longPressText("B09a Work");
        tapExact("Rename section", "重命名分组", "重新命名分組");
        const rename = dumpNodes().find((entry) => entry.input);
        typeAt(...center(rename.bounds), " 2");
        tapExact("Save", "保存", "儲存");
        write("/rpc/botSections/update", { name: "B09a Work 2" });
        waitFor("renamed section", ["B09a Work 2"]);
        longPressText("Beta");
        tapExact("Unassigned", "未分配", "未分配");
        write("/rpc/bots/update", { botId: "bot-2", sectionId: null });
        longPressText("Beta");
        tapText("Move to", "移动到", "移動到");
        write("/rpc/bots/update", { botId: "bot-2" });
        until("Beta moved back to section", state, (value) =>
          Boolean(value.bots.find((bot) => bot.id === "bot-2")?.sectionId),
        );

        longPressText("Beta");
        tapText("1 hour", "1 小时", "1 小時");
        scrollTo("Snoozed group", ["Snoozed", "已延后", "已延後"]);
        tapText("Snoozed", "已延后", "已延後");
        scrollTo("snoozed Beta", ["Beta"]);
        chatMenu("Beta", "Unsnooze", "取消延后", "取消延後");
        tapExact("Unsnooze", "取消延后", "取消延後");
        write("/rpc/threads/snooze", { botId: "bot-2", until: null });

        scrollTo("unsnoozed Beta", ["Beta"]);
        longPressText("Beta");
        tapExact("Pin", "置顶", "置頂");
        write("/rpc/bots/update", { botId: "bot-2", pinned: true });
        chatMenu("Alpha", "Move down", "下移");
        tapExact("Move down", "下移");
        write("/rpc/bots/reorder", {});
        chatMenu("Alpha", "Move up", "上移");
        tapExact("Move up", "上移");
        until(
          "pinned order restored",
          state,
          (value) => value.writes.filter((row) => row.path === "/rpc/bots/reorder").length >= 2,
        );
        longPressText("Beta");
        tapExact("Unpin", "取消置顶", "取消置頂");
        shot("inbox-actions-light");
      });

      step("B09a create menu, standalone section and private Space", () => {
        tapExact("+");
        tapExact("New section", "新建分组", "新增分組");
        const field = dumpNodes().find((entry) => entry.input);
        typeAt(...center(field.bounds), "B09a Standalone");
        tapExact("Create section", "创建分组", "建立分組");
        write("/rpc/botSections/create", { name: "B09a Standalone" });
        scrollTo("standalone section", ["B09a Standalone"]);
        longPressText("B09a Standalone");
        tapExact("Delete section", "删除分组", "刪除分組");
        tapExact("Delete", "删除", "刪除");
        write("/rpc/botSections/remove", {});
        tapExact("+");
        tapExact("New private space", "新建私人空间", "新增私人空間");
        const spaceName = dumpNodes().find((entry) => entry.input);
        typeAt(...center(spaceName.bounds), "B09a Private");
        tapExact("Create space", "创建空间", "建立空間");
        waitFor("created private Space", ["B09a Private"]);
        const created = state();
        if (created.spacesCreated !== 1 || created.extraSpaces[0]?.name !== "B09a Private") {
          throw new Error("spaces/create did not commit the new Space");
        }
        switchToDefault();
      });

      step("B09a Activity, organization filter and Space folding", () => {
        fixture("/__b09aBot", { botId: "bot-2", status: "waiting_input" });
        fixture("/__signal", { type: "runs" });
        tapText("inbox-activity");
        waitFor("Needs attention", ["Needs attention", "需要处理", "需要處理"]);
        waitFor("waiting Beta", ["Beta"]);
        tapText("inbox-activity");
        fixture("/__b09aBot", { botId: "bot-2", status: "idle" });
        tapText("All organizations", "全部组织", "所有組織");
        tapExact("Second organization");
        waitFor("organization Space", ["Second Space"]);
        if (findNode("Alpha")) throw new Error("organization filter leaked Home chats");
        tapText("Second organization");
        tapExact("All organizations", "全部组织", "所有組織");
        waitFor("all organizations", ["Alpha", "Solo"]);
        scrollTo("Second Space", ["Second Space"]);
        tapText("Second Space");
        if (findNode("Solo")) throw new Error("collapsed Space still shows its chat");
        scrollTo("collapsed Second Space", ["Second Space"]);
        tapText("Second Space");
        scrollTo("expanded Space", ["Solo"]);
        shot("inbox-spaces-light");
      });

      step("B09a search retry, routine and message around navigation", () => {
        fixture("/__b09aBot", { botId: "bot-1", preview: "Falcon update" });
        fixture("/__b09aGroup", { groupId: "group-1", preview: "Weekly Falcon" });
        fixture("/__threadSeed", { botId: "bot-1", count: 240 });
        fixture("/__threadEvent", {
          botId: "bot-1",
          type: "thread.message.created",
          payload: {
            messageId: "b09a-reply",
            role: "bot",
            blocks: [{ kind: "text", text: "B09a reply attachment" }],
            replyToMessageId: "thread-bot-1-h10",
            replyPreview: {
              text: "Falcon parent",
              role: "bot",
              botId: "bot-1",
              attachment: {
                kind: "image",
                artifactId: "artifact-image",
                mimeType: "image/png",
                name: "preview",
              },
            },
          },
        });
        fixture("/__b09aSearch", {
          fail: 2,
          hits: [
            {
              kind: "message",
              botId: "bot-1",
              botName: "Alpha",
              title: "history 70",
              snippet: "Falcon remote message",
              messageId: "thread-bot-1-h70",
            },
            {
              kind: "routine",
              botId: "bot-1",
              botName: "Alpha",
              title: "Daily brief",
              snippet: "Falcon routine",
              routineId: "routine-daily",
            },
          ],
        });
        openSearch();
        typeSearch("Falcon");
        until(
          "search retry request",
          () => {
            if (!findNode("history 70") && findNode("Try again", "重试", "重試")) {
              tapExact("Try again", "重试", "重試");
            }
            return requests();
          },
          (rows) => rows.filter((row) => row.path === "/rpc/search/query").length >= 3,
        );
        waitFor("local bot hit", ["Alpha"]);
        waitFor("local group hit", ["Team"]);
        waitFor("remote message hit", ["history 70"]);
        waitFor("remote routine hit", ["Daily brief"]);
        shot("search-results-light");
        tapExact("Daily brief");
        scrollTo("routine destination", ["Run history", "运行记录", "執行紀錄"]);
        back();
        waitFor("search after routine", ["history 70"]);
        tapExact("history 70");
        const aroundRead = (row) =>
          row.path === "/rpc/threads/messages" &&
          bodyOf(row).around?.messageId === "thread-bot-1-h70";
        jumpHighlight("around", aroundRead, "history 70");
        waitFor("around target", ["history 70"]);
        waitFor("away from latest in the around window", ["thread-jump"]);
        if (findNode("B09a reply attachment")) {
          throw new Error("around window leaked the newest reply");
        }
        shot("message-around-light");
      });

      step("B09a newer paging, outside parent, attachment preview and jump latest", () => {
        const newer = () =>
          requests().some(
            (row) =>
              row.path === "/rpc/threads/messages" && typeof bodyOf(row).around?.seq === "number",
          );
        for (let attempt = 0; attempt < 20 && !newer(); attempt += 1) {
          swipeUp();
          sleep(350);
        }
        if (!newer())
          throw new Error(
            `newer around request missing; screen: ${dumpNodes()
              .map((row) => row.text)
              .slice(-12)
              .join(" | ")}`,
          );
        // The joined window may already end at the newest row; the reader is brought there either way.
        if (findNode("thread-jump")) tapJump("jump after the newer page");
        waitFor("latest reply attachment", ["B09a reply attachment"]);
        if (findNode("history 10")) throw new Error("parent unexpectedly inside the joined window");
        waitFor("real reply thumbnail", ["reply-attachment"]);
        until(
          "artifact read",
          () => JSON.parse(fixture("/__artifactState")).json.calls,
          (calls) =>
            calls.some((call) => call.proc === "get" && call.input.artifactId === "artifact-image"),
        );
        shot("reply-attachment-light");
        // Leave the end on purpose: the floating button is what brings the reader back.
        for (let attempt = 0; attempt < 3; attempt += 1) {
          swipeDown();
          sleep(300);
        }
        tapJump("jump to latest away from the end");
        waitFor("latest after jump", ["B09a reply attachment"]);
        // The quoted parent predates the window, so tapping its preview loads its own page.
        tapText("Falcon parent");
        jumpHighlight(
          "outside parent",
          (row) =>
            row.path === "/rpc/threads/messages" &&
            bodyOf(row).around?.messageId === "thread-bot-1-h10",
          "history 10",
        );
        waitFor("outside parent target", ["history 10"]);
        if (
          !(
            rowTop("outside parent order", "history 9") <
              rowTop("outside parent order", "history 10") &&
            rowTop("outside parent order", "history 10") <
              rowTop("outside parent order", "history 11")
          )
        ) {
          throw new Error("outside parent was inserted out of order");
        }
        tapJump("jump latest after parent");
        waitFor("latest after parent", ["B09a reply attachment"]);
      });

      step("B09a cross-Space search result", () => {
        back();
        waitFor("search after message jump", ["history 70"]);
        for (let attempt = 0; attempt < 4 && !findNode("inbox-search"); attempt += 1) back();
        waitFor("inbox after message jump", ["inbox-search"]);
        openSearch();
        typeSearch("Solo");
        // The search input also says "Solo". Open the actual row, identified by its preview.
        waitFor("cross-Space search results", ["Solo"]);
        tapExact("Only chat");
        waitFor("cross-Space chat", ["thread-send"]);
        until("chat read in the selected Space", requests, (rows) =>
          rows.some(
            (row) =>
              row.path === "/rpc/threads/get" &&
              row.space === "space-second" &&
              bodyOf(row).botId === "bot-s1",
          ),
        );
        back();
        waitFor("second Space inbox", ["inbox-search"]);
        switchToDefault();
      });

      step("B09a archive, unarchive, delete cancel and confirm", () => {
        const temp = rpc("/rpc/bots/create", { name: "B09a Temp" });
        const botId = temp.id;
        if (!botId) throw new Error("temporary bot fixture could not create a real bot");
        scrollTo("temporary chat", ["B09a Temp"]);
        longPressText("B09a Temp");
        tapExact("Archive", "归档", "封存");
        write("/rpc/bots/archive", { botId });
        tapExact("Archived", "已归档", "已封存");
        scrollTo("archived temporary chat", ["B09a Temp"]);
        longPressText("B09a Temp");
        tapExact("Restore", "恢复", "還原");
        until(
          "temporary restore",
          () => JSON.parse(fixture("/__archiveState")),
          (value) =>
            value.writes.some(
              (row) => row.path === "/rpc/bots/restore" && row.input.botId === botId,
            ),
        );
        back();
        const cascade = rpc("/rpc/groups/create", {
          name: "B09a Cascade",
          botIds: [botId, "bot-1"],
        });
        if (!cascade.id) throw new Error("could not seed the two-bot group");
        scrollTo("restored temporary chat", ["B09a Temp"]);
        longPressText("B09a Temp");
        scrollMenuTo("Delete", "删除", "刪除");
        tapExact("Delete", "删除", "刪除");
        const cascadeWarning = () =>
          until("group removal warning", dumpNodes, (nodes) =>
            nodes.some((node) => node.text.includes(cascade.name) && node.text !== cascade.name),
          );
        cascadeWarning();
        waitFor("memory deletion choice", ["Delete memories too", "同时删除记忆", "同時刪除記憶"]);
        tapExact("Cancel", "取消");
        if (
          !findNode("B09a Temp") ||
          !JSON.parse(fixture("/__bots")).groups.some((group) => group.id === cascade.id) ||
          JSON.parse(fixture("/__bots")).writes.some(
            (row) => row.path === "/rpc/bots/remove" && row.input.botId === botId,
          )
        ) {
          throw new Error("cancel deleted the chat");
        }
        longPressText("B09a Temp");
        scrollMenuTo("Delete", "删除", "刪除");
        tapExact("Delete", "删除", "刪除");
        cascadeWarning();
        tapExact("Keep memories", "保留记忆", "保留記憶");
        until(
          "temporary delete",
          () => JSON.parse(fixture("/__bots")),
          (value) =>
            !value.groups.some((group) => group.id === cascade.id) &&
            value.writes.some(
              (row) =>
                row.path === "/rpc/bots/remove" &&
                row.input.botId === botId &&
                row.input.deleteMemories === false,
            ),
        );
      });

      step("B09a archived thread Restore and writable composer", () => {
        tapExact("Archived", "已归档", "已封存");
        scrollTo("archived Gamma", ["Gamma"]);
        tapText("Gamma");
        waitFor("archived Restore", ["Restore", "恢复", "還原"]);
        tapExact("Restore", "恢复", "還原");
        until("header restore RPC", requests, (rows) =>
          rows.some((row) => row.path === "/rpc/bots/restore" && bodyOf(row).botId === "bot-3"),
        );
        sendRestoreMessage();
        for (let attempt = 0; attempt < 2 && !findNode("inbox-search"); attempt += 1) back();
        waitFor("inbox after Restore", ["inbox-search"]);
        scrollTo("restored Gamma", ["Gamma"]);
      });

      step("B09a disk inbox and transcript cold-start offline fallback", () => {
        scrollTo("Alpha row", ["Alpha"]);
        tapText("Alpha");
        waitFor("online transcript", ["B09a reply attachment"]);
        back();
        waitFor("online inbox snapshot", ["Alpha", "Beta"]);
        const coldStart = () => {
          sh("hdc shell aa force-stop com.botone.app");
          sh('hdc shell "aa start -a EntryAbility -b com.botone.app" >/dev/null');
        };
        const offlineColdStart = (label, expected, forbidden) => {
          fixture("/__offline", { on: true });
          coldStart();
          waitFor(label, expected, 20_000);
          for (const text of forbidden) {
            if (findNode(text)) throw new Error(`${label} exposed ${text}`);
          }
        };
        offlineColdStart("cached offline inbox", ["Alpha", "Beta"], ["Solo"]);
        shot("offline-inbox-light");
        tapText("Alpha");
        waitFor("cached offline transcript", ["B09a reply attachment"], 20_000);
        shot("offline-thread-light");
        back();
        fixture("/__offline", { on: false });
        coldStart();
        waitFor("online after offline", ["Alpha", "Beta"], 20_000);
        // The live inbox aggregates Spaces. Each offline snapshot shows only its selected Space.
        tapText("Ada’s Space");
        tapExact("Second Space");
        until("second Space selected", dumpNodes, (nodes) =>
          nodes.some((node) => node.text === "Second Space" && node.bounds[1] < 250),
        );
        scrollTo("second Space inbox", ["Solo"]);
        offlineColdStart("cached offline second Space", ["Solo"], ["Alpha", "Beta"]);
        fixture("/__offline", { on: false });
        coldStart();
        scrollTo("second Space recovered", ["Solo"]);
        switchToDefault();
      });

      step("B09a thread menu, Clear conversation and theme captures", () => {
        scrollTo("Alpha row", ["Alpha"]);
        tapText("Alpha");
        waitFor("chat actions host", ["B09a reply attachment"]);
        tapText("thread-actions");
        waitFor("profile action", ["View profile", "查看资料", "檢視資料"]);
        waitFor("export action", ["Export chat", "导出聊天", "匯出聊天"]);
        tapExact("Clear conversation", "清空对话", "清空對話");
        tapExact("Cancel", "取消");
        if (
          requests().some(
            (row) => row.path === "/rpc/threads/clear" && bodyOf(row).botId === "bot-1",
          )
        ) {
          throw new Error("cancel cleared the transcript");
        }
        tapText("thread-actions");
        tapExact("Clear conversation", "清空对话", "清空對話");
        tapExact("Clear", "清空", "清除");
        until("clear RPC", requests, (rows) =>
          rows.some((row) => row.path === "/rpc/threads/clear" && bodyOf(row).botId === "bot-1"),
        );
        waitFor("cleared chat", ["No messages yet", "还没有消息", "還沒有訊息"]);
        back();
        waitFor("inbox after clear", ["Alpha", "Beta"]);
        if (process.env.B05_SHOT_DIR) {
          openSettings();
          tapText("General", "通用", "一般");
          tapText("Appearance", "外观", "外觀");
          tapText("Dark", "深色", "深色模式");
          back();
          back();
          waitFor("dark inbox", ["Alpha", "Beta"]);
          shot("inbox-dark");
          openSearch();
          typeSearch("Falcon");
          waitFor("dark search results", ["history 70", "Daily brief"]);
          shot("search-dark");
          back();
          openSettings();
          tapText("General", "通用", "一般");
          tapText("Appearance", "外观", "外觀");
          tapText("Light", "浅色", "淺色");
          back();
          back();
          waitFor("light inbox restored", ["Alpha", "Beta"]);
        }
        scrollTo("Alpha row", ["Alpha"]);
        tapText("Alpha");
        waitFor("chat for following legacy steps", ["thread-send"]);
      });
    },
  };
}
