import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { appContract } from "@rakazo/contracts/app-contract";
import { afterAll, describe, expect, it } from "vitest";
import type * as decoderPort from "../entry/src/main/ets/contract/decode.ets";
import type * as groupDecoderPort from "../entry/src/main/ets/contract/decode-groups.ets";
import type * as rulesPort from "../entry/src/main/ets/features/archived/archived-rules.ets";
import { seededBot } from "../scripts/bots/fixture.mjs";
import { resetGroups } from "../scripts/group-fixture.mjs";
import { navigation, resetSpaces } from "../scripts/space-fixture.mjs";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-archived-spaces-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));
for (const name of [
  "contract/decode",
  "contract/decode-groups",
  "features/archived/archived-rules",
]) {
  const file = path.join(outDir, `${name}.ts`);
  mkdirSync(path.dirname(file), { recursive: true });
  writeFileSync(
    file,
    readFileSync(path.join(appRoot, `entry/src/main/ets/${name}.ets`), "utf8")
      .replace(/from '(\.[^']*?)'/g, "from '$1.ts'")
      .replace(/Record<string, Object>/g, "Record<string, object>")
      .replace(/Object \| null/g, "object | null")
      .replace(/Object \| undefined/g, "object | undefined"),
  );
}
const decoder = (await import(
  pathToFileURL(path.join(outDir, "contract/decode.ts")).href
)) as typeof decoderPort;
const groups = (await import(
  pathToFileURL(path.join(outDir, "contract/decode-groups.ts")).href
)) as typeof groupDecoderPort;
const rules = (await import(
  pathToFileURL(path.join(outDir, "features/archived/archived-rules.ts")).href
)) as typeof rulesPort;
const clean = (value: unknown) => JSON.parse(JSON.stringify(value));
function schema(pathname: string, kind: "input" | "output" = "input") {
  const value = pathname
    .split(".")
    .reduce<Record<string, unknown>>(
      (current, key) => current[key] as Record<string, unknown>,
      appContract as unknown as Record<string, unknown>,
    );
  return (value["~orpc"] as Record<string, unknown>)[`${kind}Schema`] as {
    safeParse: (value: unknown) => { success: boolean };
    parse: (value: unknown) => unknown;
  };
}
function row(
  id: string,
  spaceId: string,
  kind: "bot" | "group" = "bot",
  memberBotIds: string[] = [],
) {
  return {
    kind,
    id,
    name: id,
    preview: "",
    updatedAt: "2026-11-21T10:00:00.000Z",
    color: "",
    spaceId,
    spaceName: spaceId,
    memberBotIds,
  };
}

describe("B06b cross-Space archive contracts", () => {
  it("has restore, preview and permanent-delete procedures and validates both delete branches", () => {
    for (const procedure of [
      "bots.restore",
      "groups.restore",
      "bots.removePreview",
      "bots.remove",
      "spaces/list",
    ]) {
      expect(() => schema(procedure.replace("/", "."))).not.toThrow();
    }
    const bot = row("bot-1", "space-a");
    expect(schema("bots.restore").safeParse(clean(rules.restoreArchivedInput(bot))).success).toBe(
      true,
    );
    expect(
      schema("groups.restore").safeParse(
        clean(rules.restoreArchivedInput(row("group-1", "space-a", "group"))),
      ).success,
    ).toBe(true);
    for (const deleteMemories of [false, true]) {
      const input = clean(rules.removeArchivedBotInput("bot-1", deleteMemories));
      expect(schema("bots.remove").safeParse(input).success).toBe(true);
      expect(input.deleteMemories).toBe(deleteMemories);
    }
    expect(schema("bots.removePreview").safeParse({ botId: "bot-1" }).success).toBe(true);
  });

  it("decodes schema-parsed archived bot and group responses", () => {
    const bots = schema("bots.listArchived", "output").parse([
      seededBot("bot-archived", "Archived", { archivedAt: "2026-11-20T10:00:00.000Z" }),
    ]);
    expect(decoder.decodeBotList(clean(bots))?.[0].name).toBe("Archived");
    const rawGroup = {
      id: "group-archived",
      threadId: "thread-group-archived",
      spaceId: "space-a",
      name: "Old team",
      pinned: false,
      sectionId: null,
      members: [{ botId: "bot-archived", name: "Archived", color: "#3EC5A8" }],
      preview: "Old preview",
      unread: false,
      snoozedUntil: null,
      updatedAt: "2026-11-20T10:00:00.000Z",
      createdAt: "2026-11-01T10:00:00.000Z",
      archivedAt: "2026-11-20T10:00:00.000Z",
    };
    const archivedGroups = schema("groups.listArchived", "output").parse([rawGroup]);
    const decoded = decoder.decodeRows(clean(archivedGroups), groups.decodeGroupWithMembers);
    expect(decoded?.[0].members[0].botId).toBe("bot-archived");
  });

  it("parses both fixture spaces/list navigation responses with the real output schema", () => {
    resetGroups([]);
    resetSpaces([]);
    for (const spaceId of ["space-fake", "space-second"]) {
      const result = schema("spaces.list", "output").safeParse(clean(navigation(spaceId)));
      expect(result.success, spaceId).toBe(true);
    }
  });

  it("keeps failed Space rows while replacing successful lists independently", () => {
    const previous = [row("old-a", "a"), row("old-b", "b"), row("group-b", "b", "group")];
    const merged = rules.mergeArchivedRows(previous, [
      { spaceId: "a", bots: [row("new-a", "a")], groups: [] },
      { spaceId: "b", bots: null, groups: [row("new-group-b", "b", "group")] },
    ]);
    expect(merged.map((item) => `${item.spaceId}:${item.id}`)).toEqual([
      "a:new-a",
      "b:old-b",
      "b:new-group-b",
    ]);
    expect(rules.mergeArchivedRows([], [{ spaceId: "a", bots: null, groups: null }])).toEqual([]);
  });

  it("blocks restores related to pending deletion and incomplete Spaces", () => {
    const rows = [
      row("deleting", "a"),
      row("member", "a"),
      row("other", "b"),
      row("group-a", "a", "group", ["deleting", "member"]),
    ];
    const blocked = rules.blockedArchivedRestores(rows, new Set(["a", "b"]), [
      { botId: "deleting", spaceId: "a" },
    ]);
    expect([...blocked].sort()).toEqual(["a:bot:deleting", "a:bot:member", "a:group:group-a"]);
    const incomplete = rules.blockedArchivedRestores(rows, new Set(), [
      { botId: "deleting", spaceId: "a" },
    ]);
    expect(incomplete.has("b:bot:other")).toBe(false);
    expect(incomplete.has("a:bot:member")).toBe(true);
    expect(rules.spacesMayShareGroups("", "b")).toBe(true);
    expect(rules.spacesMayShareGroups("a", "b")).toBe(false);
  });

  it("pauses restores when an active bot deletion may affect an unlisted group", () => {
    const rows = [
      row("archived", "a"),
      row("group-a", "a", "group", ["other-member"]),
      row("other", "b"),
    ];
    const deleting = [{ botId: "active-bot", spaceId: "a" }];
    const blocked = rules.blockedArchivedRestores(rows, new Set(["a", "b"]), deleting);
    expect(blocked.has("a:bot:archived")).toBe(true);
    expect(blocked.has("a:group:group-a")).toBe(true);
    expect(blocked.has("b:bot:other")).toBe(false);
    expect(rules.blockedArchivedRestores(rows, new Set(["a", "b"]), []).size).toBe(0);
  });

  it("opens only a read-only chat pinned to the archived bot's Space", () => {
    const route = rules.archivedChatRoute(row("bot-s2", "space-second"));
    expect(route).toMatchObject({
      botId: "bot-s2",
      groupId: "",
      spaceId: "space-second",
      readOnly: true,
    });
  });
});
