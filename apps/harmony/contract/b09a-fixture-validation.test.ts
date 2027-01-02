import { appContract } from "@rakazo/contracts/app-contract";
import { beforeEach, expect, it } from "vitest";
import { seededBot } from "../scripts/bots/fixture.mjs";
import { activeGroups, handleGroupsRpc, resetGroups } from "../scripts/group-fixture.mjs";
import { handleInboxRpc } from "../scripts/inbox/fixture.mjs";
import { handleSpaceRoute, resetSpaces } from "../scripts/space-fixture.mjs";
import { decodePort } from "./b09a-port-loader.ts";

beforeEach(() => {
  const bots = [
    seededBot("bot-1", "Alpha", { status: "waiting_input" }),
    seededBot("bot-2", "Beta"),
  ];
  resetGroups(bots);
  resetSpaces(bots);
});

function request(path: string, input: Record<string, unknown>, status = 200) {
  const req = { url: `/rpc/${path}`, headers: { authorization: "Bearer fake-token" } };
  let actual = 0;
  let response: unknown;
  const res = {
    writeHead(code: number) {
      actual = code;
    },
    end(body: string) {
      response = JSON.parse(body).json;
    },
    get writableEnded() {
      return actual !== 0;
    },
  };
  const body = JSON.stringify({ json: input });
  const signal = () => undefined;
  handleInboxRpc(req, res, body, signal);
  if (!res.writableEnded && !handleSpaceRoute(req, res, body, signal)) {
    handleGroupsRpc(req, res, body, signal);
  }
  expect(actual, path).toBe(status);
  return response;
}

it("rejects invalid writes and exposes a section's group assignment and release through spaces/list", () => {
  const roster = () =>
    decodePort.decodeInboxSpaces(
      appContract.spaces.list["~orpc"].outputSchema.parse(request("spaces/list", {})),
    )!;
  request("botSections/create", { name: "  " }, 400);
  expect(roster()[0].botSections).toHaveLength(0);
  const section = appContract.botSections.create["~orpc"].outputSchema.parse(
    request("botSections/create", { name: "Work", groupId: "group-1" }),
  );
  expect(roster()[0].groups[0].sectionId).toBe(section.id);
  request("botSections/update", { sectionId: section.id, name: "Focus" });
  expect(roster()[0].botSections[0].name).toBe("Focus");
  request("botSections/remove", { sectionId: section.id });
  expect(roster()[0].groups[0].sectionId).toBeNull();
  request("groups/remove", { groupId: "group-1" });
  expect(activeGroups()).toHaveLength(0);
  expect(roster()[0].groups).toHaveLength(0);
});

it("requires two distinct active bots when seeding the group for the deletion warning", () => {
  request("groups/create", { name: "Pair", botIds: ["bot-1", "bot-1"] }, 400);
  const group = appContract.groups.create["~orpc"].outputSchema.parse(
    request("groups/create", { name: "Pair", botIds: ["bot-1", "bot-2"] }),
  );
  expect(
    activeGroups()
      .filter((row) => row.name === "Pair")
      .map((row) => row.id),
  ).toEqual([group.id]);
});

it("decodes real Activity and new Space responses and refuses malformed search requests", () => {
  request("search/query", { q: "x".repeat(201) }, 400);
  const runs = appContract.runs.list["~orpc"].outputSchema.parse(
    request("runs/list", { filter: "active" }),
  );
  expect(decodePort.decodeActivityRuns(runs)?.map((run) => run.botName)).toEqual(["Alpha"]);
  const created = appContract.spaces.create["~orpc"].outputSchema.parse(
    request("spaces/create", { name: "New space" }),
  );
  const id = decodePort.decodeCreatedSpaceId(created);
  const nav = appContract.spaces.list["~orpc"].outputSchema.parse(request("spaces/list", {}));
  expect(nav.spaces.find((space) => space.id === id)?.name).toBe("New space");
});
