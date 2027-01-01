import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import {
  MemoryDocumentSchema,
  isEmptyBotMemory as upstreamIsEmptyBotMemory,
} from "@rakazo/contracts";
import { appContract } from "@rakazo/contracts/app-contract";
import {
  botLookState as upstreamBotLookState,
  botLookWithColor as upstreamBotLookWithColor,
  botLookWithShape as upstreamBotLookWithShape,
  newBotLookInput as upstreamNewBotLookInput,
  organicAvatarFamily as upstreamOrganicAvatarFamily,
  organicAvatarSampleIdentity as upstreamOrganicAvatarSampleIdentity,
  shownOpenWork as upstreamShownOpenWork,
} from "@rakazo/core";
import { wardrobeChoices as upstreamWardrobeChoices } from "@rakazo/core/illustrated-avatar";
import { afterAll, describe, expect, it } from "vitest";
import type * as decoderPort from "../entry/src/main/ets/contract/decode-bots.ets";
import type * as lookPort from "../entry/src/main/ets/features/bots/bot-look-rules.ets";
import type * as settingsPort from "../entry/src/main/ets/features/bots/bot-settings-rules.ets";
import type * as groupPort from "../entry/src/main/ets/features/groups/group-rules.ets";
import type * as rosterPort from "../entry/src/main/ets/stores/roster-projection.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-bot-management-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));
async function loadPort<T>(name: string, ...imports: string[]): Promise<T> {
  for (const each of [name, ...imports]) {
    const file = path.join(outDir, `${each}.ts`);
    mkdirSync(path.dirname(file), { recursive: true });
    writeFileSync(
      file,
      readFileSync(path.join(appRoot, `entry/src/main/ets/${each}.ets`), "utf8").replace(
        /from '(\.[^']*?)'/g,
        "from '$1.ts'",
      ),
    );
  }
  return (await import(pathToFileURL(path.join(outDir, `${name}.ts`)).href)) as T;
}
const look = await loadPort<typeof lookPort>("features/bots/bot-look-rules");
const settings = await loadPort<typeof settingsPort>(
  "features/bots/bot-settings-rules",
  "features/bots/bot-look-rules",
);
const groups = await loadPort<typeof groupPort>("features/groups/group-rules");
const roster = await loadPort<typeof rosterPort>("stores/roster-projection");
const decoder = await loadPort<typeof decoderPort>("contract/decode-bots", "contract/decode");

function schema(pathname: string) {
  const value = pathname
    .split(".")
    .reduce<Record<string, unknown>>(
      (current, key) => current[key] as Record<string, unknown>,
      appContract as unknown as Record<string, unknown>,
    );
  return (
    value["~orpc"] as { inputSchema: { safeParse: (input: unknown) => { success: boolean } } }
  ).inputSchema;
}

const clean = (value: unknown) => JSON.parse(JSON.stringify(value));
const rawBot = (over: Record<string, unknown> = {}) => ({
  id: "bot-1",
  spaceId: "space-fake",
  name: "Alpha",
  color: "#A97EFE",
  avatarSet: "organic",
  description: "Helps with research",
  instructions: "Be useful",
  pinned: false,
  unread: false,
  preview: "",
  status: "idle",
  updatedAt: "2026-11-21T10:00:00.000Z",
  snoozedUntil: null,
  autoSpeak: false,
  notifyOnFinish: true,
  ...over,
});
const view = (raw: Record<string, unknown>) => {
  const decoded = decoder.decodeBotDetails(raw as never);
  if (!decoded) throw new Error("test bot does not decode");
  return decoded;
};

describe("B06a RPC procedures exist and writes satisfy the real zod contracts", () => {
  it("has every procedure referenced by the new bot and group surfaces", () => {
    const files = [
      ...readdirSync(path.join(appRoot, "entry/src/main/ets/features/bots"))
        .filter((file) => file.endsWith(".ets"))
        .map((file) => `features/bots/${file}`),
      "features/groups/NewGroupPage.ets",
      "features/groups/GroupSettingsPage.ets",
      "thread/focus-prompt.ets",
    ];
    const used = new Set<string>();
    for (const file of files) {
      const source = readFileSync(path.join(appRoot, `entry/src/main/ets/${file}`), "utf8");
      for (const match of source.matchAll(/(?:\bsend|\brpc)\('([a-z][\w-]*(?:\/[\w-]+)?)'/g)) {
        used.add(match[1]);
      }
    }
    const required = [
      "bots/get",
      "bots/list",
      "bots/create",
      "bots/update",
      "bots/duplicate",
      "bots/archive",
      "bots/removePreview",
      "bots/remove",
      "bots/emailAddress",
      "bots/claimEmailAddress",
      "bots/setEmailRecipient",
      "bots/getAccess",
      "bots/setAccess",
      "bots/distribute",
      "bots/restoreInstructions",
      "routines/list",
      "threads/clear",
      "threads/exportMarkdown",
      "export/bot",
      "scratchpad/list",
      "scratchpad/create",
      "scratchpad/update",
      "memory/list",
      "memory/suggestions",
      "memory/reviewSuggestion",
      "memory/update",
      "memory/remove",
      "spacePolicy/get",
      "spaceSettings/overrides",
      "me",
      "onboarding/start",
      "onboarding/promptFocus",
      "groups/create",
      "groups/update",
      "groups/remove",
    ];
    for (const procedure of required) expect(used.has(procedure), procedure).toBe(true);
    for (const procedure of used) {
      expect(() => schema(procedure.replace("/", "."))).not.toThrow();
    }
    expect(used.size).toBeGreaterThanOrEqual(required.length);
  });

  it("accepts every bot create/update field this batch can write", () => {
    expect(
      schema("bots.create").safeParse({
        id: `c${"a".repeat(24)}`,
        name: "Research helper",
        color: "#A97EFE::shape_3",
        avatarFamily: 4,
        notifyOnFinish: true,
      }).success,
    ).toBe(true);
    const updates = [
      { name: "Renamed" },
      { description: "For other bots" },
      { instructions: "New instructions", expectedInstructions: "Old instructions" },
      { color: "#FF781C::wear_mail.headphones.pilot", avatarSet: "graphic" },
      { notifyOnFinish: false },
      { autoSpeak: true },
      { speakInInternalMeetings: true },
      { speakInExternalMeetings: true },
      { crossSpaceCommunication: false },
      { dailyCheckIns: false },
      { fleetManagement: false },
      { replyMode: "messages" },
      { conversationMode: "private" },
      {
        modelProvider: "fake-provider",
        modelId: "fake-model",
        modelCredentialId: "credential-1",
        thinkingLevel: "high",
      },
      { modelProvider: null, modelId: null, modelCredentialId: null, thinkingLevel: null },
    ];
    for (const update of updates) {
      expect(schema("bots.update").safeParse({ botId: "bot-1", ...update }).success).toBe(true);
    }
    expect(schema("bots.update").safeParse({ botId: "bot-1", modelId: null }).success).toBe(false);
    expect(schema("bots.update").safeParse({ botId: "bot-1", name: " " }).success).toBe(false);
  });

  it("accepts lifecycle, email, access, memory, work, group and export writes", () => {
    const bodies: [string, unknown][] = [
      ["bots.duplicate", { botId: "bot-1" }],
      ["bots.archive", { botId: "bot-1" }],
      ["bots.removePreview", { botId: "bot-1" }],
      ["bots.remove", { botId: "bot-1", deleteMemories: false }],
      [
        "bots.restoreInstructions",
        { botId: "bot-1", versionId: "version-1", expectedInstructions: "Old" },
      ],
      ["bots.claimEmailAddress", { botId: "bot-1", name: "research-helper" }],
      ["bots.setEmailRecipient", { botId: "bot-1", address: "Person@Example.COM", allow: true }],
      [
        "bots.setAccess",
        {
          botId: "bot-1",
          access: "selected",
          members: [{ userId: "user-ben", role: "editor" }],
          expectedUpdatedAt: "2026-11-21T10:00:00.000Z",
        },
      ],
      [
        "bots.distribute",
        { botId: "bot-1", userId: "user-cara", expectedUpdatedAt: "2026-11-21T10:00:00.000Z" },
      ],
      ["memory.update", { documentId: "memory-1", content: "Remember this", expectedRevision: 2 }],
      ["memory.remove", { documentId: "memory-1" }],
      [
        "memory.reviewSuggestion",
        { suggestionId: "suggestion-1", decision: "approve", content: "Edited learning" },
      ],
      ["scratchpad.create", { botId: "bot-1", title: "Open task", conversationMode: "shared" }],
      ["scratchpad.update", { itemId: "work-1", status: "parked" }],
      ["groups.create", { name: "Team", botIds: ["bot-1", "bot-2"] }],
      [
        "groups.update",
        {
          groupId: "group-1",
          name: "Renamed",
          botIds: ["bot-1", "bot-2"],
          expectedBotIds: ["bot-2"],
        },
      ],
      ["groups.remove", { groupId: "group-1" }],
      ["threads.clear", { botId: "bot-1" }],
      ["threads.exportMarkdown", { groupId: "group-1" }],
      ["export.bot", { botId: "bot-1" }],
      ["onboarding.start", { botId: "bot-1" }],
      ["onboarding.promptFocus", { botId: "bot-1" }],
    ];
    for (const [procedure, body] of bodies) {
      expect(schema(procedure).safeParse(body).success, procedure).toBe(true);
    }
  });
});

describe("bot look and form ports match upstream", () => {
  it("matches avatar state, shape, color, wardrobe and creation input", () => {
    const values = [
      "#FFFFFF",
      "#8B5CF6",
      "#FF781C::shape_11",
      "#1CC3B0::wear_mail.headphones.pilot",
      "data:image/png;base64,AAAA",
      "/api/v1/bot-avatars/space-fake/bot-1/0123456789abcdef0123456789abcdef",
    ];
    for (const value of values) {
      expect(clean(look.botLookState(value))).toEqual(clean(upstreamBotLookState(value)));
      expect(look.botLookWithColor(value, "#00C972")).toBe(
        upstreamBotLookWithColor(value, "#00C972"),
      );
    }
    const avatarPath = "/api/v1/bot-avatars/space-fake/bot-1/0123456789abcdef0123456789abcdef";
    expect(look.botAvatarImageUrl(avatarPath, "https://example.com/")).toBe(
      `https://example.com${avatarPath}`,
    );
    expect(look.botAvatarImageUrl(`https://example.com${avatarPath}`, "https://example.com")).toBe(
      `https://example.com${avatarPath}`,
    );
    expect(look.botAvatarImageUrl("data:image/png;base64,AAAA", "https://example.com")).toBe(
      "data:image/png;base64,AAAA",
    );
    expect(look.botLookWithShape("#A97EFE", 3)).toBe(upstreamBotLookWithShape("#A97EFE", 3));
    for (const identity of ["bot-1", "look-4-0", "c012345678901234567890123"]) {
      expect(look.organicAvatarFamily(identity)).toBe(upstreamOrganicAvatarFamily(identity));
    }
    for (const family of [0, 1, 2, 3, 4, 5, 7, 9]) {
      expect(look.organicAvatarSampleIdentity(family)).toBe(
        upstreamOrganicAvatarSampleIdentity(family),
      );
    }
    const botLook = { id: `c${"a".repeat(24)}`, color: "#A97EFE", identity: "look-4-0" };
    for (const set of ["organic", "graphic", "matte", "birds", "rakazo"]) {
      expect(clean(look.newBotLookInput(set, botLook))).toEqual(
        clean(upstreamNewBotLookInput(set, botLook)),
      );
    }
    const choices = look.wardrobeChoices("graphic", "#A97EFE", "bot-1");
    const expected = upstreamWardrobeChoices("graphic", "#A97EFE", "bot-1").map((group) => ({
      key: group.key,
      items: group.items.map((item) => ({
        item: item.item,
        value: item.value,
        selected: item.selected,
      })),
    }));
    expect(clean(choices)).toEqual(clean(expected));
  });

  it("builds only dirty bot fields and keeps the instruction baseline", () => {
    const bot = view(rawBot());
    const unchanged = settings.botSettingsDraft(bot);
    expect(settings.botSettingsDirty(bot, unchanged)).toBe(false);
    expect(settings.draftUpdateBody(settings.botSettingsUpdate(bot, unchanged))).toEqual({
      botId: "bot-1",
    });
    const draft = {
      ...unchanged,
      description: "  New description  ",
      instructions: "New instructions",
      color: "#FF781C",
      avatarSet: "graphic",
      autoSpeak: true,
    };
    expect(settings.botSettingsDirty(bot, draft)).toBe(true);
    const body = settings.draftUpdateBody(settings.botSettingsUpdate(bot, draft));
    expect(body).toEqual({
      botId: "bot-1",
      description: "New description",
      instructions: "New instructions",
      expectedInstructions: "Be useful",
      color: "#FF781C",
      avatarSet: "graphic",
      autoSpeak: true,
    });
    expect(schema("bots.update").safeParse(body).success).toBe(true);
  });

  it("builds model and Thinking edits only into the explicit Save payload", () => {
    const bot = view(rawBot());
    const original = settings.botSettingsDraft(bot);
    const picked = settings.applyModelToDraft(original, "fake-provider", "fake-model", null);
    expect(picked.thinkingLevel).toBeNull();
    expect(settings.botSettingsUpdate(bot, original)).toEqual({ botId: "bot-1" });
    expect(bot.modelProvider ?? null).toBeNull();
    const draft = { ...picked, thinkingLevel: "high" };
    expect(settings.botSettingsDirty(bot, draft)).toBe(true);
    const body = settings.draftUpdateBody(settings.botSettingsUpdate(bot, draft));
    expect(body).toEqual({
      botId: "bot-1",
      modelProvider: "fake-provider",
      modelId: "fake-model",
      modelCredentialId: null,
      thinkingLevel: "high",
    });
    expect(schema("bots.update").safeParse(body).success).toBe(true);

    const overridden = view(rawBot({ modelProvider: "p", modelId: "m", modelCredentialId: "c" }));
    const cleared = settings.applyModelToDraft(
      settings.botSettingsDraft(overridden),
      null,
      null,
      null,
    );
    const clearBody = settings.draftUpdateBody(settings.botSettingsUpdate(overridden, cleared));
    expect(clearBody).toMatchObject({
      modelProvider: null,
      modelId: null,
      modelCredentialId: null,
      thinkingLevel: null,
    });
    expect(schema("bots.update").safeParse(clearBody).success).toBe(true);
  });

  it("decodes schema-valid bot, user and member memory list/update responses", () => {
    for (const scope of ["bot", "user", "member"] as const) {
      const document = MemoryDocumentSchema.parse({
        id: `memory-${scope}`,
        scope,
        botId: scope === "user" ? null : "bot-1",
        path: "MEMORY.md",
        content: scope === "member" ? "" : `Remember ${scope}`,
        revision: 1,
        updatedAt: "2026-11-21T10:00:00.000Z",
      });
      const decoded = decoder.decodeMemoryDocument(document as never);
      expect(decoded).toMatchObject({ id: document.id, scope, revision: 1 });
      expect(decoder.decodeMemoryList([document] as never)).toEqual([decoded]);
    }
  });

  it("matches open-work and memory visibility and access membership edits", () => {
    const work = [
      { id: "open", title: "Open", status: "open", notes: "" },
      { id: "parked", title: "Parked", status: "parked", notes: "" },
    ];
    expect(clean(settings.shownOpenWork(work, false))).toEqual(
      clean(upstreamShownOpenWork(work, false)),
    );
    expect(clean(settings.shownOpenWork(work, true))).toEqual(
      clean(upstreamShownOpenWork(work, true)),
    );
    for (const [path, content] of [
      ["MEMORY.md", "# Alpha\n\n"],
      ["MEMORY.md", "# Alpha\n\nRemember"],
      ["NOTES.md", ""],
      ["NOTES.md", "Keep"],
    ]) {
      expect(settings.isEmptyBotMemory(path, content)).toBe(
        upstreamIsEmptyBotMemory({ path, content }),
      );
    }
    const emptyMember = decoder.decodeMemoryDocument({
      id: "member-index",
      scope: "member",
      botId: "bot-1",
      path: "MEMORY.md",
      content: "",
      revision: 1,
      updatedAt: "2026-11-21T10:00:00.000Z",
    } as never)!;
    expect(settings.visibleMemoryDocuments([emptyMember], true)).toEqual([emptyMember]);
    expect(settings.visibleMemoryDocuments([emptyMember], false)).toEqual([]);
    expect(settings.memoryConflictStatus(false, undefined)).toBe("failed");
    expect(settings.memoryConflictStatus(true, undefined)).toBe("gone");
    expect(settings.memoryConflictStatus(true, emptyMember)).toBe("changed");
    const access = decoder.decodeBotAccess({
      access: "selected",
      spaceRole: "user",
      members: [
        { userId: "user-ben", name: "Ben", email: "ben@example.com", role: "user" },
        { userId: "user-ben", name: "Ben", email: "ben@example.com", role: "editor" },
      ],
      spaceMembers: [],
      canRestrictReason: null,
      updatedAt: "2026-11-21T10:00:00.000Z",
    });
    expect(access).not.toBeNull();
    expect(settings.accessMemberInputs(access!.members)).toEqual([
      { userId: "user-ben", role: "user" },
    ]);
    expect(settings.changeAccessMember(access!.members, "user-ben", "editor")).toEqual([
      { userId: "user-ben", role: "editor" },
    ]);
    expect(settings.addAccessMember(access!.members, "user-cara")).toEqual([
      { userId: "user-ben", role: "user" },
      { userId: "user-cara", role: "user" },
    ]);
    expect(settings.botProfileActionIds(true, true)).toEqual([
      "duplicate",
      "export",
      "archive",
      "clear",
      "delete",
    ]);
    expect(settings.botProfileActionIds(false, false)).toEqual(["duplicate", "export"]);
  });
});

describe("group creation preview and title refresh", () => {
  it("keeps pick order and limits the composite avatar to three real members", () => {
    const bots = ["bot-1", "bot-2", "bot-3", "bot-4"].map((id) =>
      view(rawBot({ id, name: id.toUpperCase() })),
    );
    expect(groups.groupAvatarMembers(bots, ["bot-3", "bot-1", "bot-4", "bot-2"])).toEqual([
      { botId: "bot-3", name: "BOT-3", color: "#A97EFE" },
      { botId: "bot-1", name: "BOT-1", color: "#A97EFE" },
      { botId: "bot-4", name: "BOT-4", color: "#A97EFE" },
    ]);
  });

  it("reads a renamed group from the refreshed roster instead of the route's old title", () => {
    const row = {
      kind: "group",
      id: "group-1",
      name: "Renamed Team",
      preview: "",
      updatedAt: "now",
      unread: false,
      pinned: false,
      color: "",
      working: false,
      autoSpeak: false,
    };
    expect(roster.rosterChatTitle([row], "", "group-1", "Team")).toBe("Renamed Team");
    expect(roster.rosterChatTitle([], "", "group-1", "Team")).toBe("Team");
    expect(
      roster.rosterChatTitle(
        [{ ...row, kind: "bot", id: "bot-1", name: "Renamed Bot" }],
        "bot-1",
        "",
        "Alpha",
      ),
    ).toBe("Renamed Bot");
  });
});
