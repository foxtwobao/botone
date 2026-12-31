import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import { appContract } from "@rakazo/contracts";
import * as core from "@rakazo/core";
import { expect, it } from "vitest";
import { readCatalog } from "../scripts/po.ts";
import { decodePort, organizationPort, savedPort } from "./b09a-port-loader.ts";

// Mobile files also import RN/Expo IO. Load their real, self-contained functions, not the
// native module graph; this follows the ArkTS port loader without mocking network modules.
const requireMobile = createRequire(new URL("../../mobile/package.json", import.meta.url));
const ts: typeof import("typescript") = requireMobile("typescript");
function mobileFunctions(file: string, names: string[], bindings: Record<string, unknown>) {
  const source = ts.createSourceFile(
    file,
    readFileSync(new URL(`../../mobile/lib/${file}`, import.meta.url), "utf8"),
    ts.ScriptTarget.Latest,
    true,
  );
  const selected = source.statements.filter(
    (node) => ts.isFunctionDeclaration(node) && node.name && names.includes(node.name.text),
  );
  expect(selected).toHaveLength(names.length);
  const code = ts.transpile(
    selected
      .map((node) => node.getText(source))
      .join("\n")
      .replace(/\bexport\s+/g, ""),
    { target: ts.ScriptTarget.ESNext },
  );
  const t = (parts: TemplateStringsArray) => parts.join("");
  const load = new Function(
    "t",
    ...Object.keys(bindings),
    `${code}\nreturn { ${names.join(", ")} };`,
  );
  return load(t, ...Object.values(bindings));
}

it("keeps the Space fold, snooze and section target shared with Expo", async () => {
  const { spaceInboxItems } = mobileFunctions(
    "inbox/inbox-spaces.ts",
    [
      "spaceInboxItems",
      "spaceRows",
      "splitRows",
      "snoozedHeadingKey",
      "spaceHeadingKey",
      "rowChat",
    ],
    { chatSnoozed: core.chatSnoozed, groupBotsForSidebar: core.groupBotsForSidebar },
  );
  const { findOrganizeTarget } = mobileFunctions(
    "inbox/sections/organize-target.ts",
    ["findOrganizeTarget"],
    {},
  );
  const bot = (
    id: string,
    spaceId: string,
    sectionId: string | null = null,
    snoozedUntil: string | null = null,
  ) => ({
    id,
    name: id,
    title: id,
    notifyOnFinish: true,
    parentBotId: null,
    color: "#000000",
    spaceId,
    sectionId,
    snoozedUntil,
    pinned: false,
    unread: false,
    preview: "",
    status: "idle",
    updatedAt: "2026-01-01T00:00:00.000Z",
  });
  const a = bot("a", "home");
  const b = bot("b", "work", "section-work");
  const c = bot("c", "work", null, "2026-01-01T01:00:00.000Z");
  const sections = [
    {
      id: "section-work",
      name: "Work",
      position: 0,
      createdAt: a.updatedAt,
      updatedAt: a.updatedAt,
    },
  ];
  const space = (
    id: string,
    bots: ReturnType<typeof bot>[],
    botSections = sections.slice(0, 0),
  ) => ({
    id,
    name: id,
    bots,
    groups: [],
    botSections,
    isDefault: id === "home",
    hasContent: true,
    externalConversations: [],
    inboxOrganizationId: "org",
    inboxOrganization: { id: "org", name: "Org" },
  });
  const spaces = [space("home", [a]), space("work", [b, c], sections)];
  const wire = appContract.spaces.list["~orpc"].outputSchema.parse({
    current: {
      id: "home",
      name: "home",
      groups: [],
      bots: [],
      botSections: [],
      externalConversations: [],
    },
    spaces,
  });
  const local = decodePort.decodeInboxSpaces(wire)!;
  // current carries the full rows; this test's first Space represents an empty current roster.
  const now = Date.parse(a.updatedAt);
  for (const collapsed of [new Set<string>(), new Set(["space:work"]), new Set(["work:snoozed"])]) {
    const rows = organizationPort.buildInboxRows(local, collapsed, "home", now, null);
    const upstream = spaceInboxItems(
      wire.spaces.map((space) => (space.id === "home" ? { ...space, bots: [] } : space)),
      collapsed,
      "home",
      now,
    ) as { type: string; bot?: { id: string }; collapsed?: boolean }[];
    expect(rows.filter((row) => row.bot).map((row) => row.bot?.id)).toEqual(
      upstream.filter((row) => row.bot).map((row) => row.bot?.id),
    );
    expect(rows.filter((row) => row.kind === "space").map((row) => row.collapsed)).toEqual(
      upstream
        .filter((row) => row.type === "heading")
        .slice(0, 2)
        .map((row) => row.collapsed ?? false),
    );
  }
  const row = organizationPort
    .buildInboxRows(local, new Set(), "home", now, null)
    .find((row) => row.bot?.id === b.id)!;
  const target = await findOrganizeTarget(
    "bot",
    b,
    { currentSpaceId: "home", current: wire.current, spaces: wire.spaces },
    () => true,
  );
  expect(organizationPort.organizeSpace(local, row)?.botSections).toEqual(
    target.sections.map(({ id, name }: { id: string; name: string }) => ({ id, name })),
  );
  expect(organizationPort.organizeSpace(local.slice(0, 1), row)).toBeUndefined();
});

it("keeps only the safe, bounded transcript fields kept by the Expo projection", () => {
  const { savedThreadSnapshot } = mobileFunctions("inbox/saved-chats.ts", ["savedThreadSnapshot"], {
    identitySource: (value: unknown) => value,
    SAVED_CHAT_MESSAGES: savedPort.SAVED_CHAT_MESSAGES,
  });
  const source = {
    threadId: "thread-a",
    botId: "bot-a",
    cursor: 130,
    olderCursor: 10,
    run: {},
    activeRuns: [{}],
    messages: Array.from({ length: 130 }, (_, seq) => ({
      id: String(seq),
      threadId: "thread-a",
      seq,
      role: "bot",
      createdAt: "2026-01-01T00:00:00.000Z",
      blocks: [
        {
          kind: "ask",
          input: "secret",
          text: "Test",
          credential: "fake",
          answer: "fake",
          detail: "fake",
        },
      ],
    })),
  };
  const mobile = savedThreadSnapshot(source);
  const harmony = savedPort.savedThreadSnapshot(source);
  expect({ ...harmony, activeRuns: undefined }).toEqual(mobile);
});

it("ships actual B09a call-site translation keys in all three catalogs", () => {
  const app = new URL("../", import.meta.url);
  const sources = [
    "bots/confirm-delete-bot.ets",
    "inbox/InboxPage.ets",
    "inbox/NewSectionPage.ets",
    "inbox/inbox-actions.ets",
    "inbox/inbox-organization.ets",
    "search/SearchPage.ets",
    "search/search-rules.ets",
    "chat/ThreadHeaderActions.ets",
    "chat/thread-header.ets",
    "spaces/NewSpacePage.ets",
  ];
  const keys = new Set(
    sources.flatMap((file) =>
      [
        ...readFileSync(new URL(`entry/src/main/ets/features/${file}`, app), "utf8").matchAll(
          /\bt\(\s*'([^']+)'/g,
        ),
      ].map((match) => match[1]),
    ),
  );
  expect(keys.size).toBeGreaterThan(35);
  const missing: string[] = [];
  const extra = JSON.parse(readFileSync(new URL("i18n/messages.json", app), "utf8"));
  for (const locale of ["en", "zh-CN", "zh-TW"]) {
    const po = readCatalog(fileURLToPath(new URL("../../packages/i18n/locales", app)), locale);
    const raw = JSON.parse(
      readFileSync(new URL(`entry/src/main/resources/rawfile/i18n/${locale}.json`, app), "utf8"),
    );
    for (const key of keys) {
      const expected = extra[locale][key] ?? po[key];
      if (!expected || raw[key] !== expected) missing.push(`${locale}: ${key}`);
    }
  }
  expect(missing).toEqual([]);
});
