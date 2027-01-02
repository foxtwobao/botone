import { createHash } from "node:crypto";
import { GroupSchema } from "@rakazo/contracts";
import { appContract } from "@rakazo/contracts/app-contract";
import {
  activitySections,
  appendNewerThreadPage,
  activityAttention as coreActivityAttention,
  forwardProbeAfterPage,
  groupBotsForSidebar,
  openThreadWindow,
  searchHitRowPreview,
  snoozePresetTime,
  threadWindowMessages,
} from "@rakazo/core";
import { applyBotReorder, buildReorderEntries } from "@rakazo/mobile/lib/inbox/bot-reorder";
import { searchSheetRows } from "@rakazo/mobile/lib/search/search-sheet";
import { describe, expect, it } from "vitest";
import type { GroupView } from "../entry/src/main/ets/contract/decode.ets";
import { b09aProcedures } from "../scripts/inbox/fixture-contract.mjs";
import {
  activityPort,
  contractPort,
  decodePort,
  navigationPort,
  organizationPort,
  pagingPort,
  reorderPort,
  savedPort,
  searchPort,
  shaPort,
} from "./b09a-port-loader.ts";

function bot(id: string, over: Record<string, unknown> = {}) {
  return {
    id,
    name: id,
    color: "#000000",
    pinned: false,
    unread: false,
    preview: "",
    status: "idle",
    updatedAt: "2026-01-01T00:00:00.000Z",
    snoozedUntil: null,
    autoSpeak: false,
    spaceId: "space-fake",
    sectionId: null,
    notifyOnFinish: true,
    threadId: `thread-${id}`,
    ...over,
  };
}
function group(id: string, over: Record<string, unknown> = {}) {
  return {
    id,
    name: id,
    pinned: false,
    unread: false,
    preview: "",
    updatedAt: "2026-01-01T00:00:00.000Z",
    snoozedUntil: null,
    spaceId: "space-fake",
    sectionId: null,
    members: [],
    ...over,
  };
}
function space(bots = [bot("a"), bot("b")], sections = []) {
  return {
    id: "space-fake",
    name: "Personal",
    isDefault: true,
    hasContent: true,
    hasGuests: false,
    canDelete: false,
    botCount: bots.length,
    inboxOrganizationName: "",
    bots,
    groups: [],
    botSections: sections,
  };
}
function snapshot(messages: Array<Record<string, unknown>>, olderCursor: number | null = null) {
  return { threadId: "thread-a", cursor: 100, olderCursor, messages, run: null, activeRuns: [] };
}
function message(seq: number, id = `m${seq}`) {
  return {
    id,
    threadId: "thread-a",
    seq,
    role: "bot",
    blocks: [{ kind: "text", text: id }],
    createdAt: "2026-01-01T00:00:00.000Z",
  };
}

describe("B09a real contract boundary", () => {
  it("withholds Delete for a group the viewer may not delete, as Expo and web do", () => {
    // Each shape is a legal group on the real contract; an older server leaves the field out.
    const wireGroup = (canDelete?: boolean) =>
      GroupSchema.parse({
        id: "group-1",
        spaceId: "space-fake",
        name: "Pair",
        pinned: false,
        sectionId: null,
        archivedAt: null,
        members: [],
        threadId: "thread-group-1",
        preview: "",
        unread: false,
        updatedAt: "2026-01-01T00:00:00.000Z",
        createdAt: "2026-01-01T00:00:00.000Z",
        ...(canDelete === undefined ? {} : { canDelete }),
      });
    const rowOf = (group: GroupView) =>
      organizationPort
        .buildInboxRows([{ ...space(), groups: [group] }], new Set(), "space-fake", 0, null)
        .find((row) => row.group?.id === group.id)!;

    const allowed = contractPort.decodeGroup(wireGroup(true));
    const denied = contractPort.decodeGroup(wireGroup(false));
    const unstated = contractPort.decodeGroup(wireGroup());
    expect([allowed?.canDelete, denied?.canDelete, unstated?.canDelete]).toEqual([
      true,
      false,
      undefined,
    ]);
    // Expo: `group?.canDelete !== false`; web: `group.canDelete ?? true`.
    for (const group of [allowed, denied, unstated]) {
      expect(organizationPort.groupCanBeDeleted(group!)).toBe(group!.canDelete !== false);
      expect(organizationPort.groupCanBeDeleted(group!)).toBe(group!.canDelete ?? true);
    }
    expect(organizationPort.groupCanBeDeleted(denied!)).toBe(false);
    // Only an absent field is a permission the row can act on; a null or another type fails the row.
    for (const canDelete of ["no", null]) {
      expect(contractPort.decodeGroup({ ...wireGroup(), canDelete })).toBeNull();
    }

    // The inbox reads groups through spaces/list, from `current` for the selected Space.
    const nav = appContract.spaces.list["~orpc"].outputSchema.parse({
      current: {
        id: "space-fake",
        name: "Personal",
        bots: [],
        groups: [wireGroup(false)],
        botSections: [],
        externalConversations: [],
      },
      spaces: [{ ...space([], []), externalConversations: [] }],
    });
    const deniedRow = decodePort.decodeInboxSpaces(nav)?.[0]?.groups[0];
    expect(deniedRow?.canDelete).toBe(false);

    // The row's menu is captured when the row is built, so a change to the permission must change
    // the render key: otherwise the row keeps the menu it was built with, Delete item included.
    const rowKey = (group: GroupView) => organizationPort.inboxRowRenderKey(rowOf(group));
    expect(rowKey(deniedRow!)).toBe(rowKey(denied!));
    // Allowed -> denied, and unstated (older server) -> denied.
    expect(rowKey(allowed!)).not.toBe(rowKey(denied!));
    expect(rowKey(unstated!)).not.toBe(rowKey(denied!));
  });

  it("finds every procedure in the actual appContract tree and checks schemas", () => {
    for (const path of b09aProcedures) {
      const procedure = path
        .split(".")
        .reduce<unknown>(
          (current, key) =>
            current && typeof current === "object"
              ? (current as Record<string, unknown>)[key]
              : undefined,
          appContract,
        );
      expect(procedure, path).toHaveProperty("~orpc");
      expect(procedure).toHaveProperty("~orpc.inputSchema");
      expect(procedure).toHaveProperty("~orpc.outputSchema");
    }
    const messages = appContract.threads.messages["~orpc"].inputSchema;
    expect(messages.safeParse({ botId: "bot-1", around: { messageId: "target" } }).success).toBe(
      true,
    );
    expect(messages.safeParse({ botId: "bot-1", around: { seq: 5 } }).success).toBe(true);
    const section = appContract.botSections.create["~orpc"].inputSchema;
    expect(section.safeParse({ name: "  " }).success).toBe(false);
    expect(section.safeParse({ name: "Work", botId: "bot-1" }).success).toBe(true);
    const query = appContract.search.query["~orpc"].inputSchema;
    expect(query.safeParse({ q: "x".repeat(201) }).success).toBe(false);
    const reorder = appContract.bots.reorder["~orpc"].inputSchema;
    expect(reorder.safeParse({ botIds: ["a", "b"], expectedBotIds: ["b", "a"] }).success).toBe(
      true,
    );
  });

  it("matches Node SHA-256 across empty, Unicode and multi-block tokens", () => {
    const encoder = new TextEncoder();
    const tokens = [
      "fake-token",
      "token-✨-中文",
      ...[0, 1, 55, 56, 57, 63, 64, 65, 127, 128, 129, 4097].map((length) => "x".repeat(length)),
    ];
    for (const token of tokens) {
      expect(shaPort.sha256Hex(encoder.encode(token))).toBe(
        createHash("sha256").update(token).digest("hex"),
      );
    }
  });

  it("replays the real section grouping, including Snoozed and empty sections", () => {
    const sections = [{ id: "section-1", name: "Work" }];
    const rows = [
      bot("a", { pinned: true }),
      bot("b", { sectionId: "section-1" }),
      bot("c", { snoozedUntil: "2099-01-01T00:00:00.000Z" }),
    ];
    const upstream = groupBotsForSidebar(rows, sections, {
      includeEmptySections: true,
      labels: { pinned: "Pinned", unassigned: "Unassigned" },
    });
    const actual = organizationPort.buildInboxRows(
      [space(rows, sections)],
      new Set(),
      "space-fake",
      1000,
      null,
    );
    expect(upstream.map((entry) => [entry.key, entry.bots.map((bot) => bot.id)])).toEqual([
      ["pinned", ["a"]],
      ["section:section-1", ["b"]],
      ["unassigned", ["c"]],
    ]);
    expect(
      actual.filter((row) => row.kind === "bot").map((row) => [row.sectionId, row.bot?.id]),
    ).toEqual([
      [null, "a"],
      ["section-1", "b"],
    ]);
    const unreadRows = organizationPort.buildInboxRows(
      [
        space(
          rows.map((row) => (row.id === "b" ? { ...row, unread: true } : row)),
          sections,
        ),
      ],
      new Set(),
      "space-fake",
      1000,
      null,
    );
    const beforeB = actual.find((row) => row.bot?.id === "b")!;
    const afterB = unreadRows.find((row) => row.bot?.id === "b")!;
    expect(afterB.key).toBe(beforeB.key);
    expect(organizationPort.inboxRowRenderKey(afterB)).not.toBe(
      organizationPort.inboxRowRenderKey(beforeB),
    );
    expect(actual.at(-1)?.kind).toBe("snoozed");
    expect(actual.at(-1)?.count).toBe(1);
    expect(actual.at(-1)?.title).toBe("");
    const opened = organizationPort.buildInboxRows(
      [space(rows, sections)],
      organizationPort.toggleCollapsed(new Set(), actual.at(-1)!.key),
      "space-fake",
      1000,
      null,
    );
    expect(opened.filter((row) => row.kind === "bot").map((row) => row.bot?.id)).toEqual([
      "a",
      "b",
      "c",
    ]);
    expect(
      organizationPort.buildInboxRows([space([], [])], new Set(), "space-fake", 1000, null)[0]
        ?.kind,
    ).toBe("space");
  });

  it("matches mobile adjacent bot reorder, including hidden bot slots and section changes", () => {
    const bots = [
      bot("a", { pinned: true }),
      bot("b"),
      bot("c", { sectionId: "section-1" }),
      bot("d", { snoozedUntil: "2099-01-01T00:00:00.000Z" }),
    ];
    const model = space(bots, [{ id: "section-1", name: "Work" }]);
    const moved = reorderPort.moveBotWithinSpace(model, "b", -1, 1000);
    expect(moved).toEqual({
      botIds: ["a", "b", "c", "d"],
      expectedBotIds: ["a", "b", "c", "d"],
      sectionId: "section-1",
      sectionChanged: true,
    });
    const entries = buildReorderEntries([model], 1000);
    const from = entries.findIndex((entry) => entry.kind === "bot" && entry.bot.id === "b");
    const to = entries.findIndex((entry) => entry.kind === "bot" && entry.bot.id === "c");
    const upstream = applyBotReorder(entries, model.bots, from, to);
    expect(moved?.botIds).toEqual(upstream?.botIds);
    expect(moved?.sectionChanged).toEqual(upstream?.sectionChanged);
    expect(moved?.sectionId).toEqual(upstream?.nextSectionId);
    const pinnedModel = space([bot("a", { pinned: true }), bot("b", { pinned: true })], []);
    expect(reorderPort.moveBotWithinSpace(pinnedModel, "a", 1, 1000)?.botIds).toEqual(["b", "a"]);
    expect(reorderPort.moveBotWithinSpace(model, "a", 1, 1000)).toBeNull();
    expect(reorderPort.moveBotWithinSpace(model, "b", 1, 1000)).toBeNull();
    expect(reorderPort.moveBotWithinSpace(model, "c", 1, 1000)?.sectionId).toBeNull();
  });

  it("matches core thread around and newer-page window merging", () => {
    const latest = snapshot([message(90), message(91), message(96), message(97)]);
    const around = snapshot([message(89), message(90), message(91)], 80);
    const expected = openThreadWindow(latest, around);
    const actual = pagingPort.openThreadWindow(latest, around);
    expect(actual.newerCursor).toBe(expected.newerCursor);
    const refreshedLatest = { ...snapshot([message(96), message(97), message(98)]), cursor: 101 };
    const retained = pagingPort.threadWindowSnapshot(actual, refreshedLatest)!;
    expect(retained.messages.at(-1)?.id).toBe("m98");
    expect(retained.cursor).toBe(101);
    expect(
      pagingPort.threadWindowMessages(retained.messages, actual.newerCursor).map((row) => row.id),
    ).toEqual(["m89", "m90", "m91"]);
    expect(actual.snapshot.messages.map((row) => row.id)).toEqual(
      expected.snapshot.messages.map((row) => row.id),
    );
    expect(
      threadWindowMessages(actual.snapshot.messages, actual.newerCursor).map((row) => row.id),
    ).toEqual(
      pagingPort
        .threadWindowMessages(actual.snapshot.messages, actual.newerCursor)
        .map((row) => row.id),
    );
    const newer = snapshot([
      message(91),
      message(92),
      message(93),
      message(94),
      message(95),
      message(96),
    ]);
    const upstream = appendNewerThreadPage(expected.snapshot, expected.newerCursor!, newer);
    const next = pagingPort.appendNewerThreadPage(actual, newer);
    expect(next.newerCursor).toBe(upstream.newerCursor);
    expect(next.snapshot.messages.map((row) => row.id)).toEqual(
      upstream.snapshot.messages.map((row) => row.id),
    );
    expect(pagingPort.aroundBody("bot-1", "", "target")).toEqual({
      botId: "bot-1",
      around: { messageId: "target" },
    });
    expect(pagingPort.aroundBody("bot-1", "", "", 94)).toEqual({
      botId: "bot-1",
      around: { seq: 94 },
    });
    expect(
      forwardProbeAfterPage({
        probe: 91,
        newerCursor: 91,
        nextCursor: null,
        reportedCoverage: null,
      }),
    ).toEqual({ stalled: false });
  });

  it("keeps an evicted tail reachable across empty pages without dropping live rows", () => {
    const live = { ...message(1201, "progress:run"), seq: undefined };
    const capped = snapshot([...Array.from({ length: 1000 }, (_, i) => message(i + 1)), live]);
    const window = pagingPort.openThreadWindow(capped, capped);
    pagingPort.syncThreadWindow(window, capped, 1200);
    expect(window.newerCursor).toBe(1000);
    const empty = pagingPort.appendNewerThreadPage(window, snapshot([]), 1020, 1200);
    expect(empty.newerCursor).toBe(1000);
    expect(empty.probeSeq).toBe(1021);
    const stalled = pagingPort.appendNewerThreadPage(empty, snapshot([]), 1020, 1200);
    expect(stalled.stalled).toBe(true);
    const next = pagingPort.appendNewerThreadPage(empty, snapshot([message(1021)]), 1021, 1200);
    expect(next.newerCursor).toBe(1021);
    expect(next.snapshot.olderCursor).toBe(2);
    expect(next.snapshot.messages).toHaveLength(1001);
    expect(next.snapshot.messages.at(-1)?.id).toBe(live.id);
  });

  it("lands at latest only after the refreshed window is live", () => {
    let scrolls = 0;
    const scroll = () => {
      scrolls += 1;
    };
    expect(navigationPort.landThreadAtLatest(true, true, scroll)).toBe(true);
    expect(scrolls).toBe(0);
    expect(navigationPort.landThreadAtLatest(true, false, scroll)).toBe(false);
    expect(navigationPort.landThreadAtLatest(false, false, scroll)).toBe(false);
    expect(scrolls).toBe(1);
  });

  it("keeps search grouping and hit routing on the real contract shapes", () => {
    const groupModel = group("group-1", { name: "Team", preview: "Weekly falcon" });
    const model = {
      ...space([bot("bot-1", { name: "Alpha", preview: "Falcon update" })]),
      groups: [groupModel],
    };
    const hits = [
      {
        kind: "message",
        botId: "bot-1",
        botName: "Alpha",
        title: "Alpha",
        snippet: "Falcon launch",
        messageId: "m1",
      },
      {
        kind: "routine",
        botId: "bot-1",
        botName: "Alpha",
        title: "Daily",
        snippet: "Falcon",
        routineId: "routine-1",
      },
    ];
    const wire = appContract.search.query["~orpc"].outputSchema.parse({ hits });
    const decoded = decodePort.decodeSearchHits(wire);
    expect(decoded).toEqual(hits);
    const rows = searchPort.buildSearchResults([model], "Falcon", decoded ?? []);
    const upstream = searchSheetRows([model], "Falcon", wire.hits);
    expect(rows.map((row) => [row.key, row.title, row.preview, row.label, row.spaceId])).toEqual(
      upstream.map((row) => [row.key, row.title, row.preview, row.label, row.spaceId]),
    );
    expect(rows.map((row) => row.key)).toEqual([
      "bot-bot-1",
      "group-group-1",
      hits[0] && searchPort.searchHitListKey(hits[0]),
      searchPort.searchHitListKey(hits[1]),
    ]);
    expect(searchPort.searchResultDestination(rows[1])).toBe("chat");
    expect(rows[2].route.messageId).toBe("m1");
    expect(rows[3].route.routineId).toBe("routine-1");
    expect(searchPort.searchResultDestination(rows[3])).toBe("routine");
    expect(searchPort.buildSearchResults([model], "", []).map((row) => row.title)).toEqual([
      "Alpha",
      "Team",
    ]);
    expect(searchPort.normalizeSpaceSearchQuery(` ${"x".repeat(210)} `)).toHaveLength(200);
  });

  it("validates snapshots with account/Space keys and strips live/secret state", () => {
    const scope = {
      namespace: "session-1",
      apiBase: "http://localhost",
      userId: "user-1",
      spaceId: "space-1",
    };
    const key = savedPort.savedChatsScopeKey(scope, "inbox");
    const raw = {
      version: 2,
      key,
      inbox: {
        me: { userId: "user-1", spaceId: "space-1", name: "Ada" },
        bots: [],
        groups: [],
        botSections: [],
        spaces: [],
      },
    };
    expect(savedPort.parseSavedInbox(JSON.stringify(raw), scope)?.me.userId).toBe("user-1");
    expect(savedPort.parseSavedInbox("broken", scope)).toBeNull();
    expect(
      savedPort.parseSavedInbox(
        JSON.stringify({
          ...raw,
          key: savedPort.savedChatsScopeKey({ ...scope, userId: "other" }, "inbox"),
        }),
        scope,
      ),
    ).toBeNull();
    expect(savedPort.parseSavedInbox(JSON.stringify({ ...raw, version: 1 }), scope)).toBeNull();
    expect(savedPort.savedChatFile(scope, "bot:a/b")).not.toContain("bot:a/b");
    const thread = snapshot([
      ...Array.from({ length: 110 }, (_, index) => message(index + 1)),
      {
        ...message(111),
        blocks: [
          {
            kind: "ask",
            input: "secret",
            credential: "hidden",
            answer: "hidden",
            detail: "hidden",
            text: "Question",
          },
        ],
      },
    ]);
    const saved = savedPort.savedThreadSnapshot(thread);
    expect(saved.messages).toHaveLength(100);
    expect(saved.messages[0].id).toBe("m12");
    expect(saved.run).toBeNull();
    expect(saved.activeRuns).toEqual([]);
    expect(saved.olderCursor).toBeNull();
    expect(saved.messages.at(-1)?.blocks[0]).not.toHaveProperty("credential");
    expect(saved.messages.at(-1)?.blocks[0]).not.toHaveProperty("answer");
    const envelope = {
      version: 2,
      key: savedPort.savedChatsScopeKey(scope, "bot:bot-1"),
      snapshot: { ...thread, botId: "bot-1" },
    };
    expect(
      savedPort.parseSavedThread(JSON.stringify(envelope), scope, "bot:bot-1")?.messages,
    ).toHaveLength(100);
    expect(savedPort.parseSavedThread(JSON.stringify(envelope), scope, "bot:other")).toBeNull();
    for (const other of [
      { ...scope, userId: "other-user" },
      { ...scope, spaceId: "other-space" },
      { ...scope, apiBase: "https://example.test" },
      { ...scope, namespace: "other-session" },
    ]) {
      expect(savedPort.parseSavedThread(JSON.stringify(envelope), other, "bot:bot-1")).toBeNull();
    }
    expect(
      savedPort.parseSavedThread(JSON.stringify(envelope), scope, "bot:bot-1", "different-thread"),
    ).toBeNull();
    const brokenThread = {
      ...envelope,
      snapshot: { ...envelope.snapshot, messages: [{ ...message(1), blocks: [null] }] },
    };
    expect(savedPort.parseSavedThread(JSON.stringify(brokenThread), scope, "bot:bot-1")).toBeNull();
  });

  it("rejects corrupt snapshot containers and checks UTF-8 bytes before parsing", () => {
    const scope = {
      namespace: "session",
      apiBase: "https://example.test",
      userId: "me",
      spaceId: "home",
    };
    const member = { botId: "bot-1", name: "Alpha", color: "#000000" };
    const valid = { ...snapshot([message(1)]), groupId: "g", members: [member] };
    const read = (row: Record<string, unknown>) =>
      savedPort.parseSavedThread(
        JSON.stringify({
          key: savedPort.savedChatsScopeKey(scope, "group:g"),
          version: 2,
          snapshot: row,
        }),
        scope,
        "group:g",
      );
    expect(read(valid)?.members).toEqual([member]);
    for (const broken of [
      { members: "corrupt" },
      { members: [null] },
      { members: [{ ...member, name: [] }] },
      { activeRuns: {} },
      { run: [] },
      { messages: [{}] },
      ...[
        { author: [] },
        { replyPreview: "corrupt" },
        { replyPreview: { role: "bot", text: "ok", attachment: [] } },
        { blocks: {} },
        { blocks: [null] },
        { blocks: [{ kind: "choice", options: "corrupt" }] },
        { blocks: [{ kind: "steps", steps: [null] }] },
        { blocks: [{ kind: "card", lines: {} }] },
        { blocks: [{ kind: "ask", actions: [42] }] },
      ].map((fields) => ({ messages: [{ ...message(1), ...fields }] })),
    ])
      expect(read({ ...valid, ...broken })).toBeNull();
    const limit = savedPort.SAVED_CHAT_MAX_BYTES;
    const padding = "你".repeat(Math.ceil(limit / 3));
    expect(savedPort.savedPayloadFits("a".repeat(limit))).toBe(true);
    expect(savedPort.savedPayloadFits("a".repeat(limit + 1))).toBe(false);
    expect(read({ ...valid, messages: [{ ...message(1), replyQuote: padding }] })).toBeNull();
    const inbox = {
      me: { ...scope, name: "Ada" },
      bots: [],
      groups: [],
      botSections: [],
      spaces: [],
    };
    const fromDisk = (over: Record<string, unknown>) =>
      savedPort.parseSavedInbox(
        JSON.stringify({
          version: 2,
          key: savedPort.savedChatsScopeKey(scope, "inbox"),
          inbox: { ...inbox, ...over },
        }),
        scope,
      );
    expect(fromDisk({ me: { ...inbox.me, name: padding } })).toBeNull();
    expect(fromDisk({ groups: [group("g", { members: "corrupt" })] })).toBeNull();
    expect(
      fromDisk({ spaces: [{ ...space(), groups: [group("g", { members: [[]] })] }] }),
    ).toBeNull();
  });

  it("matches core Activity attention, ordering, unread and snooze classification", () => {
    const now = Date.parse("2026-01-02T12:00:00.000Z");
    const model = space(
      [
        bot("a"),
        bot("b"),
        bot("c", { unread: true }),
        bot("d", {
          snoozedUntil: "2099-01-01T00:00:00.000Z",
        }),
      ],
      [],
    );
    const run = (
      runId: string,
      botId: string,
      status: string,
      updatedAt = "2026-01-02T11:00:00.000Z",
    ) => ({
      runId,
      botId,
      botName: botId,
      groupId: null,
      groupName: null,
      status,
      promptSnippet: runId,
      updatedAt,
    });
    const active = [
      run("run-a", "a", "waiting_input"),
      run("run-b", "b", "running"),
      run("run-d", "d", "waiting_input"),
    ];
    const recent = [run("run-c", "c", "failed"), run("run-old", "a", "completed")];
    const upstream = activitySections({ active, recent, bots: model.bots, groups: [], now });
    const rows = activityPort.buildActivityRows(
      model,
      active,
      recent,
      new Set(["activity:working"]),
      now,
    );
    expect(rows.filter((row) => row.kind === "run").map((row) => row.run?.runId)).toEqual(
      [...upstream.attention, ...upstream.working, ...upstream.recent].map((entry) => entry.runId),
    );
    expect(rows.filter((row) => row.kind === "chat").map((row) => row.chat?.bot?.id)).toEqual(
      upstream.unreadBots.map((entry) => entry.id),
    );
    expect(rows.some((row) => row.run?.runId === "run-d")).toBe(false);
    for (const status of [
      "queued",
      "leased",
      "running",
      "waiting_input",
      "waiting_takeover",
      "failed",
      "completed",
    ]) {
      for (const unread of [false, true]) {
        const value = run("probe", "a", status, "2026-01-01T00:00:00.000Z");
        expect(activityPort.activityAttention(value, unread, now)).toBe(
          coreActivityAttention(value, unread, now),
        );
      }
    }
  });

  it("matches core snooze presets and preview highlighting and sanitizing", () => {
    const now = new Date(2026, 10, 7, 16, 30);
    for (const preset of ["hour", "threeHours", "tomorrow", "nextWeek"] as const) {
      expect(organizationPort.snoozeTime(preset, now.getTime())).toBe(
        snoozePresetTime(preset, now).toISOString(),
      );
    }
    expect(searchPort.searchPreviewParts("One falcon, two Falcon", "falcon")).toEqual([
      { text: "One ", match: false },
      { text: "falcon", match: true },
      { text: ", two ", match: false },
      { text: "Falcon", match: true },
    ]);
    const hit = {
      kind: "message",
      botId: "bot-1",
      botName: "Alpha",
      title: "Found",
      snippet: "**Falcon** ![image](data:image/png;base64,abc)",
      messageId: "m1",
    };
    const wire = appContract.search.query["~orpc"].outputSchema.parse({ hits: [hit] });
    const model = space([], []);
    const actual = searchPort.buildSearchResults(
      [model],
      "Falcon",
      decodePort.decodeSearchHits(wire) ?? [],
    );
    const upstream = searchSheetRows([model], "Falcon", wire.hits);
    expect(actual[0]?.preview).toBe(searchHitRowPreview(wire.hits[0]));
    expect(actual[0]?.preview).toBe(upstream[0]?.preview);
  });

  it("enforces snapshot retention and rejects cross-Space or malformed pointers", () => {
    const entries = Array.from({ length: 10 }, (_, index) => ({
      key: `inbox-${index}`,
      bytes: 10,
      inbox: true,
    }));
    const retained = savedPort.retainSnapshotEntries(entries, {
      key: "inbox-new",
      bytes: 10,
      inbox: true,
    });
    expect(retained.drop).toEqual(["inbox-0"]);
    expect(retained.entries).toHaveLength(10);
    const scoped = { namespace: "ns", apiBase: "http://one", userId: "user", spaceId: "space-a" };
    expect(savedPort.savedChatsScopeKey(scoped, "inbox")).not.toBe(
      savedPort.savedChatsScopeKey({ ...scoped, spaceId: "space-b" }, "inbox"),
    );
    expect(savedPort.savedChatsScopePointer("ns", "http://one", "space-a")).not.toContain(
      "http://one",
    );
    expect(savedPort.parseSnapshotIndex("not-json")).toEqual([]);
    expect(
      savedPort.parseSnapshotIndex(JSON.stringify([{ key: "bad", bytes: -1, inbox: false }])),
    ).toEqual([]);
  });
});
