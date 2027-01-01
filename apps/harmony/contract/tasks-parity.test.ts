import { createRequire } from "node:module";
import type { CollectionField } from "@rakazo/contracts";
import { AgentImportPlanSchema } from "@rakazo/contracts";
import { appContract } from "@rakazo/contracts/app-contract";
import {
  AGENT_IMPORT_ARCHIVE_LIMITS,
  agentImportSelection,
  agentImportUncheckedByDefault,
  formatFieldValue,
  GROK_BOT_REPLY_MAX_LENGTH,
  grokBotExportJson,
  importedInstructions,
  localDayOfIso,
  parseGrokBotBundle,
  readGrokBotArchive,
  resolveGrokBotGroups,
} from "@rakazo/core";
import {
  buildRecordSubmitValues,
  createRecordDraft,
  isRecordDraftValid,
  updateRecordDraft,
} from "@rakazo/mobile/lib/collections/record-draft";
import { describe, expect, it } from "vitest";
import {
  engine,
  parser,
  recordDraft,
  recordFormat,
  selection,
  workspace,
} from "./tasks-port-loader";

const requireCore = createRequire(new URL("../../../packages/core/package.json", import.meta.url));
const { zipSync } = requireCore("fflate") as {
  zipSync: (files: Record<string, Uint8Array>) => Uint8Array;
};
const document = (data: Record<string, unknown>) =>
  JSON.stringify({ format: "grok-bot-export", version: 1, ...data });
const bot = {
  export_id: "delta",
  name: "Delta",
  instructions: "Summarize notes.",
  user_facts: ["Likes tea"],
};

describe("Harmony workspace selection", () => {
  it("keeps private and archived conversations out of a shared Ask and requires an account", () => {
    const shared = { id: "s", name: "Team" };
    const personal = { id: "p", name: "Personal", conversationMode: "private" };
    const bots = [
      shared,
      personal,
      { ...shared, id: "old", archivedAt: "2026-11-01" },
      { ...shared, id: "" },
    ];
    expect(workspace.askTargets(bots, "account", false)).toEqual([shared]);
    expect(workspace.askTargets(bots, "account", true)).toEqual([personal]);
    expect(workspace.askTargets(bots, "", false)).toEqual([]);
    const ticket = {
      id: "internal",
      ref: "T-5",
      title: "Handoff",
      description: "Read the notes",
      status: "doing",
    };
    const text = workspace.ticketPrompt(ticket, "任务", "进行中");
    for (const part of [ticket.ref, ticket.title, ticket.description, "进行中"])
      expect(text).toContain(part);
    expect(text).not.toContain(ticket.id);
  });

  it("keeps server order within pin sections and falls back after a requested list disappears", () => {
    const lists = [
      { id: "Z", pinned: false },
      { id: "C", pinned: true },
      { id: "A", pinned: false },
      { id: "B", pinned: true },
    ].sort(workspace.pinOrder);
    expect(lists.map((list) => list.id)).toEqual(["C", "B", "Z", "A"]);
    expect(workspace.selectedList(lists, "A")).toBe("A");
    expect(workspace.selectedList(lists, "missing")).toBe("C");
    expect(workspace.selectedList([], "A")).toBe("");
  });

  it("does not publish the old A or B result after A → B → A", async () => {
    const read = new workspace.LatestRead();
    const published: string[] = [];
    async function display(reply: Promise<string>) {
      const revision = read.begin();
      const result = await reply;
      if (read.current(revision)) published.push(result);
    }
    const first = Promise.withResolvers<string>();
    const second = Promise.withResolvers<string>();
    const stale = [display(first.promise), display(second.promise)];
    await display(Promise.resolve("A current"));
    second.resolve("B");
    first.resolve("A old");
    await Promise.all(stale);
    expect(published).toEqual(["A current"]);
  });
});

describe("Harmony CRM edits", () => {
  const date: CollectionField = { id: "date", name: "Date", type: "date" };
  it("shows the same local day and validates leap days like mobile", () => {
    for (const value of [
      "2024-02-29",
      "2025-02-29",
      "2026-11-20T23:59:00Z",
      "2026-11-20T02:30+12",
      "2026-10-31T18:00-0700",
      "2026-02-30",
      "2026-09-31",
      "2026-13-01",
      "2026-01-01T24:01",
      "invalid",
    ]) {
      const actual = recordDraft.createRecordDraft([date], { date: value });
      const mobile = createRecordDraft([date], { date: value });
      expect(recordFormat.localDayOfIso(value), value).toBe(localDayOfIso(value));
      expect(actual.values).toEqual(mobile.values);
      expect(recordDraft.isRecordDraftValid([date], actual), value).toBe(
        isRecordDraftValid([date], mobile),
      );
      expect(recordFormat.formatFieldValue(date, value, "yes", "no"), value).toBe(
        formatFieldValue(date, value, "yes", "no"),
      );
    }
  });

  it("submits only edited CRM fields and retains false, cleared numbers and decimal commas", () => {
    const fields: CollectionField[] = [
      { id: "amount", name: "Amount", type: "number" },
      { id: "confirmed", name: "Confirmed", type: "boolean", required: true },
      { id: "phone", name: "Phone", type: "phone" },
      { id: "email", name: "Email", type: "email" },
      { id: "url", name: "URL", type: "url" },
      { id: "startsAt", name: "Start", type: "date" },
      { id: "link", name: "Related", type: "relation" },
    ];
    for (const amount of ["12,5", "", "2,3.4"]) {
      const initial = {
        confirmed: false,
        amount: 100,
        phone: "555",
        startsAt: "invalid",
        link: "other",
      };
      const edit = recordDraft.updateRecordDraft(
        recordDraft.createRecordDraft(fields, initial),
        "amount",
        amount,
      );
      const mobile = updateRecordDraft(createRecordDraft(fields, initial), "amount", amount);
      expect(edit.values).toEqual(mobile.values);
      expect(recordDraft.isRecordDraftValid(fields, edit)).toBe(isRecordDraftValid(fields, mobile));
      expect(recordDraft.buildRecordSubmitValues(fields, edit, true)).toEqual(
        buildRecordSubmitValues(fields, mobile, true),
      );
    }
  });
});

describe("Grok native import adapter", () => {
  it("sends the core export, without normalized-only or unsafe fields, as an actual preview input", () => {
    const source = document({
      bots: [{ ...bot, workspace_files: [{ path: "../notes", content: "excluded" }] }],
    });
    const row = engine.parseReply(source).rows[0]!;
    const canonical = grokBotExportJson(parseGrokBotBundle(source).bots[0]!);
    expect(row.content).toBe(canonical);
    expect(row.content).not.toContain("excluded");
    expect(JSON.parse(row.content).bots[0]).toMatchObject({
      export_id: "delta",
      user_facts: bot.user_facts,
    });
    const input = appContract.bots.importPreview["~orpc"].inputSchema.parse(
      engine.previewBody(row),
    );
    expect(input).toMatchObject({
      files: [{ content: canonical }],
      includeSecrets: false,
      skillFiles: {},
    });
  });

  it("merges separate group files and ZIPs without exposing archive paths or ignored files", () => {
    const encode = (text: string) => new TextEncoder().encode(text);
    const packed = zipSync({
      "grok-bot-export-delta.json": encode(
        document({
          bots: [
            {
              ...bot,
              workspace_files: [{ path: "notes.md", archive_path: "workspace/delta/notes.md" }],
            },
          ],
        }),
      ),
      "workspace/delta/notes.md": encode("Meeting notes"),
      "workspace/delta/.env": encode("not for import"),
    });
    const files = new engine.ExportFiles();
    files.reserve(packed.length, true);
    const zip = parser.readGrokBotArchive(packed, undefined, { requireBots: false });
    expect(zip).toEqual(readGrokBotArchive(packed));
    files.append(zip);
    const peer = { name: "Echo", export_id: "echo", instructions: "Read notes" };
    for (const text of [
      document({ groups: [{ name: "Team", members: ["delta", "echo"] }] }),
      document({ bots: [peer] }),
    ]) {
      files.reserve(encode(text).length, false);
      files.append(parser.parseGrokBotBundle(text, { requireBots: false }));
    }
    const bundle = files.finish();
    expect(bundle.rows[0]!.content).toContain("Meeting notes");
    expect(bundle.rows[0]!.content).not.toContain("archive_path");
    expect(bundle.rows[0]!.content).not.toContain("not for import");
    const batch = new engine.ImportBatch(bundle);
    expect(batch.previewGroups()[0]?.status).toBe("ready");
    batch.unpicked.add(bundle.rows[1]!.id);
    expect(batch.previewGroups()[0]?.notImportedNames).toEqual([peer.name]);
    expect(batch.pickedGroups()).toEqual([]);
  });

  it("rejects malformed archives, unsupported versions and over-budget aggregate file reads", () => {
    expect(() => parser.readGrokBotArchive(new Uint8Array([1, 2, 3]))).toThrow();
    expect(() => engine.parseReply(document({ version: 99, bots: [bot] }))).toThrow(
      "newer_version",
    );
    expect(() => engine.parseReply("x".repeat(GROK_BOT_REPLY_MAX_LENGTH + 1))).toThrow("too_large");
    for (const size of [0, -1, Number.NaN, 3.5])
      expect(() => new engine.ExportFiles().reserve(size, false)).toThrow();
    for (const [size, zip] of [
      [AGENT_IMPORT_ARCHIVE_LIMITS.archiveBytes, true],
      [4 * GROK_BOT_REPLY_MAX_LENGTH, false],
    ] as const) {
      const files = new engine.ExportFiles();
      files.reserve(size, zip);
      expect(() => files.reserve(1, zip)).toThrow("too_large");
    }
  });

  it("retains distinct same-length rows and resolves duplicate references and ambiguous names with core", () => {
    const bundle = engine.parseReply(
      document({
        bots: [
          bot,
          { ...bot, export_id: "other", instructions: "Summarize calls." },
          { name: "Echo", instructions: "Draft" },
        ],
        groups: [{ name: "Team", members: ["Delta", "missing", "delta", "delta", "Echo"] }],
      }),
    );
    const batch = new engine.ImportBatch(bundle);
    const selected = new Map(bundle.rows.map((row) => [row.id, row]));
    expect(selected.size).toBe(3);
    expect(batch.previewGroups()).toEqual(
      resolveGrokBotGroups(bundle.groups, bundle.rows, selected),
    );
    expect(batch.previewGroups()[0]).toMatchObject({
      ambiguousMembers: ["Delta"],
      missingMembers: ["missing"],
      status: "ready",
    });
  });

  it("keeps selection defaults, unsupported choices, destinations and the combined instruction length in sync", () => {
    const skill = {
      id: "skill",
      title: "Skill",
      name: "skill",
      description: "",
      content: "Draft",
      warnings: ["bundled_files"],
    };
    const plan = AgentImportPlanSchema.parse({
      source: "grok_bot",
      suggestedName: "Delta",
      instructions: [
        {
          id: "a",
          title: "folder/SOUL.md",
          content: "\r\n# SOUL.md - About\r\nHello\n",
          role: "persona",
        },
        { id: "b", title: "Help", content: "Do this" },
      ],
      memory: [
        { id: "memo", title: "Facts", content: "Tea", path: "facts.md", spacePath: "facts-2.md" },
      ],
      skills: [skill, { ...skill, id: "disabled", warnings: ["unsupported_command"] }],
      model: {
        id: "model",
        title: "Connected",
        status: "ready",
        provider: "example",
        modelId: "a",
      },
      mcpServers: [],
      routines: [{ id: "daily", title: "Daily", content: "Report" }],
      apiKeys: [{ id: "key", title: "Connection", provider: "example" }],
      leftovers: [{ id: "manual", title: "Setup", content: "Connect" }],
      workspaceFiles: [{ id: "file", title: "Notes", path: "notes.md", size: 2, content: "Hi" }],
      skipped: [],
    });
    expect(selection.agentImportUncheckedByDefault(plan)).toEqual(
      agentImportUncheckedByDefault(plan),
    );
    const unchecked = new Set(selection.agentImportUncheckedByDefault(plan));
    expect(unchecked.has("file")).toBe(true);
    expect(selection.disabledItem(plan.skills[1]!)).toBe(true);
    expect(selection.disabledItem(plan.skills[0]!)).toBe(false);
    unchecked.delete("skill");
    unchecked.add("key");
    const destinations = { memo: "space" } as const;
    for (const ready of [true, false]) {
      expect(selection.agentImportSelection(plan, unchecked, ready, destinations)).toEqual(
        agentImportSelection(plan, { unchecked, destinations, modelUsable: ready }),
      );
    }
    for (const id of ["", "a", "b"]) {
      const skipped = new Set([id]);
      expect(selection.instructionLength(plan, skipped)).toBe(
        importedInstructions(
          plan.source,
          plan.instructions.filter((item) => !skipped.has(item.id)),
        ).length,
      );
    }
  });
});
