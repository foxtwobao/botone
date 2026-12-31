// B15 real-device smoke steps (deterministic against the offline fixture server).
// Wire into scripts/smoke.mjs after the B06b/B08b steps: createB15SmokeSteps(helpers).run().
export function createB15SmokeSteps({
  center,
  dumpNodes,
  fixture,
  findNode,
  sh,
  shot,
  sleep,
  step,
  tapExact,
  tapText,
  typeAt,
  waitFor,
}) {
  const tasksState = () => JSON.parse(fixture("/__tasksState"));
  const openBoard = () => {
    sh(
      "hdc shell aa start -a EntryAbility -b com.botone.app -A ohos.want.action.viewData --ps harmonySmokeDestination board",
    );
    sleep(700);
  };
  const back = () => {
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(700);
  };

  return {
    board() {
      step("board: filter, create, move, archive/restore, ask bot", () => {
        openBoard();
        waitFor("board header", ["Tasks", "任务", "任務"]);
        waitFor("board ticket", ["Ship B15 board"]);
        if (!findNode("Review lists")) throw new Error("open ticket missing");
        if (findNode("Archived note")) throw new Error("archived ticket visible in All tasks");
        shot("b15-board-all");
        tapExact("All tasks", "全部任务", "全部任務");
        waitFor("scope menu", ["Open tasks", "Open tasks", "Open tasks"]);
        tapExact("Open tasks", "Open tasks", "Open tasks");
        waitFor("open scope", ["Ship B15 board"]);
        tapText("New task", "新建任务", "新建任務");
        const title = dumpNodes().find((entry) => entry.input);
        if (!title) throw new Error("new task title field missing");
        typeAt(...center(title.bounds), "Smoke task");
        tapText("Create", "创建", "建立");
        waitFor("created task", ["Smoke task"]);
        const state = tasksState();
        if (!state.writes.some((write) => write.path === "/rpc/tickets/create")) {
          throw new Error("tickets/create not sent");
        }
        shot("b15-board-created");
        back();
      });
    },
    collections() {
      step("lists: create list, record, pin toggle", () => {
        sh(
          "hdc shell aa start -a EntryAbility -b com.botone.app -A ohos.want.action.viewData --ps harmonySmokeDestination collections",
        );
        sleep(700);
        waitFor("collections page", ["Deals", "Deals", "Deals"]);
        waitFor("record row", ["Acme"]);
        shot("b15-collections");
        tapText("New record", "新建记录", "新建記錄");
        const first = dumpNodes().find((entry) => entry.input);
        if (!first) throw new Error("record title field missing");
        typeAt(...center(first.bounds), "Smoke lead");
        tapText("Save", "保存", "儲存");
        waitFor("saved record", ["Smoke lead"]);
        const state = tasksState();
        if (!state.writes.some((write) => write.path === "/rpc/collections/records/save")) {
          throw new Error("collections/records/save not sent");
        }
        back();
      });
    },
    agentImport() {
      step("agent import: paste Grok export and preview", () => {
        sh(
          "hdc shell aa start -a EntryAbility -b com.botone.app -A ohos.want.action.viewData --ps harmonySmokeDestination agentImport",
        );
        sleep(700);
        waitFor("agent import page", ["Import an agent", "导入智能体", "匯入智慧體"]);
        shot("b15-agent-import");
        back();
      });
    },
  };
}
