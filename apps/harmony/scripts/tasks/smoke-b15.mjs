// B15_SMOKE=1 adds these steps after sign-in, before other cases change the fixture roster.
import { readFileSync } from "node:fs";

const catalogs = ["en", "zh-CN", "zh-TW"].map((locale) =>
  JSON.parse(
    readFileSync(
      new URL(`../../entry/src/main/resources/rawfile/i18n/${locale}.json`, import.meta.url),
      "utf8",
    ),
  ),
);
const labels = (id) => catalogs.map((catalog) => catalog[id]);

export function createB15SmokeSteps({
  center,
  dumpNodes,
  fixture,
  findNode,
  sh,
  shot,
  step,
  tap,
  tapExact,
  tapText,
  typeAt,
  waitFor,
}) {
  const choose = (label) => tapExact(...labels(label));
  const visible = (label) => waitFor(label, labels(label));
  const back = () => sh('hdc shell "uitest uiInput keyEvent Back"');
  const input = (text) => {
    const field = dumpNodes().find((node) => node.input);
    if (!field) throw new Error("Expected an editable field");
    typeAt(...center(field.bounds), text);
  };
  const wrote = (path, match) => {
    const { writes } = JSON.parse(fixture("/__tasksState"));
    if (!writes.some((write) => write.path === path && match(write.input))) {
      throw new Error(`Missing fixture write for ${path}`);
    }
  };
  const openApp = (name) => {
    tapText("workspace-apps");
    choose(name);
  };
  return {
    board() {
      step("board filter, move, archive, restore, ask and create", () => {
        openApp("Tasks");
        waitFor("ticket", ["Ship B15 board"]);
        if (!findNode("Review lists") || findNode("Archived note"))
          throw new Error("Wrong board scope");
        shot("b15-board-all");
        choose("All tasks");
        choose("Open tasks");
        tapText("Ship B15 board");
        choose("Blocked");
        visible("Blocked");
        wrote(
          "/rpc/collections/records/save",
          (body) => body.recordId === "ticket-1" && body.values.status === "blocked",
        );
        tapText("Ship B15 board");
        choose("Archive task");
        choose("Open tasks");
        choose("Archived");
        waitFor("archived", ["Archived note"]);
        tapText("Ship B15 board");
        choose("Restore task");
        wrote(
          "/rpc/collections/records/archive",
          (body) => body.recordId === "ticket-1" && body.archived === false,
        );
        choose("New task");
        visible("Title");
        input("Smoke task");
        choose("Create");
        visible("All tasks");
        waitFor("created task", ["Smoke task"]);
        wrote(
          "/rpc/collections/records/save",
          (body) => body.values.title === "Smoke task" && !!body.values.assignee,
        );
        shot("b15-board-created");
        tapText("Ship B15 board");
        // The picker is also reachable from the header. Choose the menu item in the overlay.
        const ask = dumpNodes()
          .filter((node) => labels("Ask a bot").includes(node.text))
          .at(-1);
        if (!ask) throw new Error("Task Ask action missing");
        tap(...center(ask.bounds));
        visible("Choose a bot");
        tapText("Beta");
        waitFor("chat", ["thread-send"]);
        if (!dumpNodes().some((node) => node.input && node.text.includes("Ship B15 board"))) {
          throw new Error("Missing task context in composer");
        }
        back();
        visible("Filter tasks");
        back();
        waitFor("inbox", ["workspace-apps"]);
      });
    },
    collections() {
      step("lists default records, pin and new record", () => {
        openApp("Lists");
        waitFor("default list records", ["Acme"]);
        shot("b15-collections");
        choose("List options");
        choose("Unpin from sidebar");
        wrote("/rpc/pins/unpin", (body) => body.collectionId === "collection-1");
        choose("List options");
        choose("Pin to sidebar");
        wrote("/rpc/pins/pin", (body) => body.collectionId === "collection-1");
        choose("New record");
        visible("Title");
        input("Smoke lead");
        choose("Save");
        waitFor("saved record", ["Smoke lead"]);
        wrote("/rpc/collections/records/save", (body) => body.values.title === "Smoke lead");
        choose("List options");
        choose("New list");
        visible("Include status field");
        input("Smoke projects");
        choose("Create");
        waitFor("selected new list", ["Smoke projects"]);
        wrote("/rpc/collections/create", (body) => body.name === "Smoke projects");
        choose("Ask a bot");
        visible("Choose a bot");
        back();
        visible("List options");
        back();
        waitFor("inbox", ["workspace-apps"]);
      });
    },
    agentImport() {
      step("agent import paste, canonical preview and instructions", () => {
        sh(
          "hdc shell aa start -a EntryAbility -b com.botone.app -A ohos.want.action.viewData --ps harmonySmokeDestination agentImport",
        );
        visible("Import an agent");
        choose("Paste reply");
        visible("Continue");
        // Fixed test data only. The shared input helper puts its argument inside a quoted shell command.
        input(
          String.raw`{\"format\":\"grok-bot-export\",\"version\":1,\"bots\":[{\"name\":\"PreviewBot\",\"instructions\":\"KeepItShort\"}]}`,
        );
        choose("Continue");
        visible("Instructions");
        choose("Preview");
        waitFor("parsed instructions", ["KeepItShort"]);
        const { requests } = JSON.parse(fixture("/__requests"));
        if (!requests.some((request) => request.path === "/rpc/bots/importPreview")) {
          throw new Error("Missing preview RPC");
        }
        shot("b15-agent-import");
        back();
        waitFor("inbox", ["workspace-apps"]);
      });
    },
  };
}
