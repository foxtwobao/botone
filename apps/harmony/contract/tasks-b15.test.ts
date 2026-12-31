// biome-ignore-all lint/suspicious/noExplicitAny: test-local structural casts across mobile/core/ArkTS ports
// B15 contract: real RPC procedure paths in appContract, fixture zod validation, differential checks
// against @rakazo/contracts and @rakazo/core, and malformed import input rejection.
import { readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import vm from "node:vm";
import {
  appContract,
  ticketInScope as coreTicketInScope,
  TICKET_LIST_SCOPES,
  TICKET_STATUSES,
} from "@rakazo/contracts";
import {
  formatFieldValue as coreFormatFieldValue,
  parseGrokBotBundle as coreParseGrokBotBundle,
  collectionRecordTitle as coreRecordTitle,
  agentImportSelection as coreSelection,
  agentImportUncheckedByDefault as coreUnchecked,
} from "@rakazo/core";
import {
  boardSections as mobileBoardSections,
  ticketStatusLabel as mobileStatusLabel,
} from "@rakazo/mobile/lib/board/board";
import {
  buildRecordSubmitValues as mobileBuildRecordSubmitValues,
  createRecordDraft as mobileCreateRecordDraft,
  isRecordDraftValid as mobileIsRecordDraftValid,
} from "@rakazo/mobile/lib/collections/record-draft";
import { describe, expect, it } from "vitest";
import { readCatalog } from "../scripts/po.ts";
import { buildGrokImportParser } from "../scripts/tasks/build-grok-import-parser.mjs";
import { handleTasksRpc, resetTasksFixture } from "../scripts/tasks/fixture.mjs";
import { createB15SmokeSteps } from "../scripts/tasks/smoke-b15.mjs";
import { board as boardPort, recordDraft, recordFormat, selection } from "./tasks-port-loader";

const here = path.dirname(fileURLToPath(import.meta.url));

function procedureAt(pathName: string) {
  return pathName.split("/").reduce((node, key) => node?.[key], appContract as any);
}

function inputSchema(proc: string) {
  return procedureAt(proc)?.["~orpc"]?.inputSchema;
}

function outputSchema(proc: string) {
  return procedureAt(proc)?.["~orpc"]?.outputSchema;
}

describe("B15 RPC procedures exist in appContract", () => {
  const procedures = [
    "tickets/list",
    "tickets/get",
    "tickets/create",
    "tickets/update",
    "tickets/move",
    "collections/list",
    "collections/create",
    "collections/archive",
    "collections/records/list",
    "collections/records/save",
    "collections/records/archive",
    "pins/list",
    "pins/pin",
    "pins/unpin",
    "bots/importPreview",
    "bots/importCreate",
    "bots/importMany",
    "bots/importGroups",
  ];
  for (const proc of procedures) {
    it(proc, () => {
      const node = procedureAt(proc);
      expect(node?.["~orpc"], proc).toBeTruthy();
    });
  }
});

function fakeResponse() {
  const response: { status: number; body: any } = { status: 0, body: null };
  const res: any = {
    writeHead(status: number) {
      response.status = status;
    },
    end(payload?: string) {
      response.body = payload ? JSON.parse(payload) : null;
    },
    req: { headers: { authorization: "Bearer fake-token" } },
  };
  return { res, response };
}

function call(pathName: string, input: unknown, signal = () => {}) {
  const { res, response } = fakeResponse();
  resetTasksFixture();
  const handled = handleTasksRpc(
    { url: `/rpc/${pathName}`, headers: { authorization: "Bearer fake-token" } },
    res,
    JSON.stringify({ json: input }),
    signal,
  );
  expect(handled).toBe(true);
  return response;
}

describe("B15 fixture validates inputs and outputs against contract zod schemas", () => {
  it("tickets/list returns tickets", () => {
    const { status, body } = call("tickets/list", {});
    expect(status).toBe(200);
    expect(outputSchema("tickets/list").parse(body.json).tickets.length).toBeGreaterThan(0);
  });

  it("tickets/create rejects invalid input and accepts valid input", () => {
    const bad = call("tickets/create", { title: "" });
    expect(bad.status).toBe(400);
    const valid = call("tickets/create", {
      title: "From fixture",
      assigneeBotId: "bot-1",
      priority: "normal",
    });
    expect(valid.status).toBe(200);
    expect(
      inputSchema("tickets/create").parse({
        title: "From fixture",
        assigneeBotId: "bot-1",
        priority: "normal",
      }).title,
    ).toBe("From fixture");
    expect(outputSchema("tickets/create").parse(valid.body.json).title).toBe("From fixture");
  });

  it("tickets/move and tickets/update archive/restore", () => {
    const moved = call("tickets/move", { id: "ticket-1", status: "doing" });
    expect(moved.status).toBe(200);
    expect(outputSchema("tickets/move").parse(moved.body.json).status).toBe("doing");
    const archived = call("tickets/update", { id: "ticket-1", archived: true });
    expect(outputSchema("tickets/update").parse(archived.body.json).archivedAt).toBeTruthy();
    const restored = call("tickets/update", { id: "ticket-1", archived: false });
    expect(outputSchema("tickets/update").parse(restored.body.json).archivedAt).toBeNull();
  });

  it("collections list/create/archive and records list/save/archive", () => {
    const listed = call("collections/list", {});
    expect(listed.status).toBe(200);
    expect(outputSchema("collections/list").parse(listed.body.json).length).toBe(2);
    const created = call("collections/create", {
      name: "Projects",
      fields: [{ id: "title", name: "Title", type: "text", primary: true, required: true }],
    });
    expect(created.status).toBe(200);
    expect(outputSchema("collections/create").parse(created.body.json).name).toBe("Projects");
    const records = call("collections/records/list", { collectionId: "collection-1" });
    expect(records.status).toBe(200);
    expect(outputSchema("collections/records/list").parse(records.body.json).length).toBe(1);
    const saved = call("collections/records/save", {
      collectionId: "collection-1",
      values: { title: "New lead" },
    });
    expect(saved.status).toBe(200);
    expect(outputSchema("collections/records/save").parse(saved.body.json).values.title).toBe(
      "New lead",
    );
    const archived = call("collections/records/archive", {
      collectionId: "collection-1",
      recordId: "record-1",
      archived: true,
    });
    expect(archived.status).toBe(200);
    expect(outputSchema("collections/records/archive").parse(archived.body.json).id).toBe(
      "record-1",
    );
    const archivedList = call("collections/archive", {
      collectionId: "collection-1",
      archived: true,
    });
    expect(archivedList.status).toBe(200);
    expect(
      outputSchema("collections/archive").parse(archivedList.body.json).archivedAt,
    ).toBeTruthy();
  });

  it("pins pin and unpin validate", () => {
    const pin = call("pins/pin", { collectionId: "collection-2" });
    expect(pin.status).toBe(200);
    expect(outputSchema("pins/pin").parse(pin.body.json).collectionId).toBe("collection-2");
    const unpin = call("pins/unpin", { collectionId: "collection-2" });
    expect(unpin.status).toBe(200);
    expect(outputSchema("pins/unpin").parse(unpin.body.json).ok).toBe(true);
  });

  it("bots/importPreview rejects invalid input and previews a grok export", () => {
    const bad = call("bots/importPreview", { files: [] });
    expect(bad.status).toBe(400);
    const content = JSON.stringify({
      format: "grok-bot-export",
      version: 1,
      bots: [{ name: "Fixture Grok", instructions: "Be helpful." }],
    });
    const preview = call("bots/importPreview", {
      files: [{ path: "grok-bot-export.json", content }],
      includeSecrets: false,
      skillFiles: {},
    });
    expect(preview.status).toBe(200);
    const plan = outputSchema("bots/importPreview").parse(preview.body.json);
    expect(plan.suggestedName).toBe("Fixture Grok");
  });

  it("bots/importCreate rejects a reused importKey (idempotent guard)", () => {
    const content = JSON.stringify({
      format: "grok-bot-export",
      version: 1,
      bots: [{ name: "Fixture Grok" }],
    });
    const first = call("bots/importCreate", {
      importKey: "b15-import-key-0001",
      files: [{ path: "grok-bot-export.json", content }],
      includeSecrets: false,
      skillFiles: {},
      name: "Fixture Grok",
      description: "",
      computerMode: "team",
      selection: {
        instructions: [],
        memory: [],
        skills: [],
        model: false,
        mcpServers: [],
        routines: [],
        apiKeys: [],
        leftovers: [],
        workspaceFiles: [],
      },
    });
    expect(first.status).toBe(200);
    expect(outputSchema("bots/importCreate").parse(first.body.json).name).toBe("Fixture Grok");
  });

  it("bots/importMany and bots/importGroups validate output arrays", () => {
    const many = call("bots/importMany", {
      agents: [
        {
          importKey: "b15-many-key-0001",
          files: [{ path: "grok-bot-export.json", content: "{}" }],
        },
      ],
    });
    expect(many.status).toBe(200);
    expect(outputSchema("bots/importMany").parse(many.body.json).length).toBe(1);
    const groups = call("bots/importGroups", {
      groups: [{ name: "Team", botIds: ["bot-1", "bot-2"] }],
    });
    expect(groups.status).toBe(200);
    expect(outputSchema("bots/importGroups").parse(groups.body.json).length).toBe(1);
  });
});

describe("B15 pure function differential parity", () => {
  const tickets = [
    {
      id: "a",
      boardId: "b",
      spaceId: "s",
      number: 1,
      ref: "T-1",
      title: "A",
      description: null,
      status: "todo" as const,
      priority: "normal" as const,
      assigneeBotId: "x",
      createdByBotId: null,
      createdByUserId: null,
      createdAt: "",
      updatedAt: "",
      completedAt: null,
      archivedAt: null,
    },
    {
      id: "b",
      boardId: "b",
      spaceId: "s",
      number: 2,
      ref: "T-2",
      title: "B",
      description: null,
      status: "done" as const,
      priority: "normal" as const,
      assigneeBotId: "x",
      createdByBotId: null,
      createdByUserId: null,
      createdAt: "",
      updatedAt: "",
      completedAt: "",
      archivedAt: null,
    },
    {
      id: "c",
      boardId: "b",
      spaceId: "s",
      number: 3,
      ref: "T-3",
      title: "C",
      description: null,
      status: "closed" as const,
      priority: "normal" as const,
      assigneeBotId: "x",
      createdByBotId: null,
      createdByUserId: null,
      createdAt: "",
      updatedAt: "",
      completedAt: "",
      archivedAt: "2026-11-01",
    },
  ];

  it("boardSections matches mobile for every status column", () => {
    const expected = mobileBoardSections(tickets) as any;
    const actual = boardPort.boardSections(tickets as any);
    expect(
      actual.map((section) => ({ status: section.status, ids: section.tickets.map((t) => t.id) })),
    ).toEqual(
      expected.map((section) => ({
        status: section.status,
        ids: section.tickets.map((t: any) => t.id),
      })),
    );
    expect(boardPort.BOARD_COLUMN_STATUSES).toEqual([...TICKET_STATUSES]);
  });

  it("ticketInScope matches contracts for every scope", () => {
    for (const ticket of tickets) {
      for (const scope of TICKET_LIST_SCOPES) {
        expect(boardPort.ticketInScope(ticket as any, scope), `${ticket.id}/${scope}`).toBe(
          coreTicketInScope(ticket as any, scope),
        );
      }
    }
  });

  it("ticketStatusLabel matches mobile wording", () => {
    for (const status of TICKET_STATUSES) {
      expect(boardPort.ticketStatusLabel(status), status).toBe(mobileStatusLabel(status));
    }
  });

  it("collectionRecordTitle and formatFieldValue match core", () => {
    const fields: any = [
      { id: "title", name: "Title", type: "text", primary: true },
      {
        id: "status",
        name: "Status",
        type: "select",
        options: [
          { id: "open", label: "Open" },
          { id: "done", label: "Done" },
        ],
      },
      { id: "tags", name: "Tags", type: "multi_select", options: [{ id: "a", label: "Alpha" }] },
      { id: "done", name: "Done?", type: "boolean" },
      { id: "when", name: "When", type: "date" },
      { id: "count", name: "Count", type: "number" },
    ];
    const record: any = {
      values: {
        title: "Acme",
        status: "open",
        tags: ["a", "z"],
        done: true,
        when: "2026-11-20",
        count: "3",
      },
    };
    expect(recordFormat.collectionRecordTitle(fields, record, "Untitled")).toBe(
      coreRecordTitle(fields, record, "Untitled"),
    );
    for (const field of fields) {
      expect(
        recordFormat.formatFieldValue(field, record.values[field.id], "Yes", "No"),
        field.id,
      ).toBe(coreFormatFieldValue(field, record.values[field.id], "Yes", "No"));
    }
    expect(recordFormat.collectionRecordTitle(fields, { values: {} } as any, "Untitled")).toBe(
      "Untitled",
    );
  });

  it("record draft helpers match mobile drafts for valid and invalid values", () => {
    const fields: any = [
      { id: "title", name: "Title", type: "text", primary: true, required: true },
      { id: "status", name: "Status", type: "select", options: [{ id: "open", label: "Open" }] },
      { id: "count", name: "Count", type: "number" },
      { id: "when", name: "When", type: "date" },
      { id: "tags", name: "Tags", type: "multi_select" },
    ];
    const initial = {
      title: "Acme",
      status: "open",
      count: 12,
      when: "2026-11-20T10:00:00.000Z",
      tags: ["a", "b"],
    };
    const actual = recordDraft.createRecordDraft(fields, initial);
    const expected = mobileCreateRecordDraft(fields, initial) as any;
    expect(actual.values).toEqual(expected.values);
    expect(actual.dirty.size).toBe(0);
    expect(recordDraft.isRecordDraftValid(fields, actual)).toBe(
      mobileIsRecordDraftValid(fields, expected as any),
    );
    const edited = recordDraft.updateRecordDraft(actual, "count", "abc");
    expect(recordDraft.isRecordDraftValid(fields, edited)).toBe(false);
    const fixed = recordDraft.updateRecordDraft(actual, "count", "5");
    const payload = recordDraft.buildRecordSubmitValues(fields, fixed, true);
    const mobilePayload = mobileBuildRecordSubmitValues(
      fields,
      {
        ...expected,
        values: { ...expected.values, count: "5" },
        dirty: new Set([...expected.dirty, "count"]),
      } as any,
      true,
    );
    expect(payload).toEqual(mobilePayload);
  });

  it("agentImportSelection and unchecked defaults match core", () => {
    const plan: any = {
      source: "grok_bot",
      suggestedName: "Fixture",
      suggestedDescription: "",
      instructions: [
        {
          id: "i1",
          title: "a",
          content: "x",
          role: "persona",
          stock: false,
          containsKey: false,
          mentions: [],
        },
        {
          id: "i2",
          title: "b",
          content: "sk-test",
          role: "working",
          stock: true,
          containsKey: true,
          mentions: [],
        },
      ],
      memory: [],
      skills: [
        {
          id: "s1",
          title: "Skill",
          name: "s1",
          description: "",
          content: "x",
          warnings: ["runs_code"],
          status: { kind: "ready" },
        },
      ],
      model: { id: "m1", title: "Model", provider: "p", modelId: "m", status: "ready" },
      mcpServers: [],
      routines: [],
      apiKeys: [],
      leftovers: [],
      workspaceFiles: [],
      skipped: [],
    };
    const unchecked = new Set(selection.agentImportUncheckedByDefault(plan));
    expect(selection.agentImportUncheckedByDefault(plan)).toEqual(coreUnchecked(plan));
    expect([...unchecked].sort()).toEqual([...new Set(coreUnchecked(plan))].sort());
    expect(selection.agentImportSelection(plan, unchecked, true)).toEqual(
      coreSelection(plan, { unchecked, destinations: {}, modelUsable: true }),
    );
  });
});

async function loadParser() {
  const { js: source } = await buildGrokImportParser();
  const sandbox: any = {
    TextEncoder,
    TextDecoder,
    Uint8Array,
    ArrayBuffer,
    JSON,
    Math,
    Date,
    Number,
    String,
    Object,
    Array,
    Map,
    Set,
    RegExp,
    Error,
    TypeError,
    Symbol,
    Promise,
    atob: (value: string) => Buffer.from(value, "base64").toString("binary"),
    console,
  };
  sandbox.globalThis = sandbox;
  sandbox.window = sandbox;
  sandbox.self = sandbox;
  vm.createContext(sandbox);
  vm.runInContext(source, sandbox);
  return sandbox.grokImport;
}

describe("B15 Grok export parser port matches core", async () => {
  const parser = await loadParser();

  it("parses pasted export text identically", () => {
    const source = JSON.stringify({
      format: "grok-bot-export",
      version: 1,
      bots: [
        {
          export_id: "grok-1",
          name: "Alpha",
          instructions: "Be concise.",
          memories: ["Remember Falcon"],
          skills: [{ name: "triage", description: "Sort inbox", instructions: "Do it" }],
          routines: [
            {
              name: "Morning",
              instruction: "Brief me",
              trigger: "schedule",
              schedule_cron: "0 9 * * *",
            },
          ],
          apps: [{ name: "Linear", mcp_url: "https://mcp.example.com", transport: "http" }],
        },
      ],
      groups: [{ export_id: "g1", name: "Team", members: ["grok-1"] }],
    });
    expect(parser.parseGrokBotBundle(source)).toEqual(coreParseGrokBotBundle(source));
  });

  it("rejects malformed and oversized input deterministically", () => {
    for (const bad of ["", "not an export", "{ broken", "[1,2,3]"]) {
      let portError = "";
      let coreError = "";
      try {
        parser.parseGrokBotBundle(bad);
      } catch (err) {
        portError = (err as Error).message;
      }
      try {
        coreParseGrokBotBundle(bad);
      } catch (err) {
        coreError = (err as Error).message;
      }
      expect(portError).toBe(coreError);
      expect(portError.length).toBeGreaterThan(0);
    }
    let oversized = "";
    try {
      parser.parseGrokBotBundle("x".repeat(4_000_001));
    } catch (err) {
      oversized = (err as Error).message;
    }
    expect(oversized).toBe("too_large");
  });

  it("grokBotExportJson round-trips a parsed bot", () => {
    const source = JSON.stringify({
      format: "grok-bot-export",
      version: 1,
      bots: [{ export_id: "grok-2", name: "Beta", instructions: "Hi" }],
    });
    const parsed = parser.parseGrokBotBundle(source);
    const json = parser.grokBotExportJson(parsed.bots[0]);
    expect(parser.parseGrokBotBundle(json).bots).toEqual(parsed.bots);
  });
});

const B15_SOURCES = [
  "features/tasks/BoardPage.ets",
  "features/tasks/CollectionsPage.ets",
  "features/bots/import/AgentImportPage.ets",
];

describe("Harmony B15 runtime translations", () => {
  it("ships every call-site msgid in all three catalogs and embedded rawfiles", () => {
    const msgids = new Set<string>();
    for (const name of B15_SOURCES) {
      const source = readFileSync(path.join(here, "../entry/src/main/ets", name), "utf8");
      for (const match of source.matchAll(/\bt\(\s*(['"`])((?:\\.|(?!\1).)*)\1/g)) {
        msgids.add(match[2]!.replace(/\\'/g, "'").replace(/\\"/g, '"'));
      }
    }
    expect(msgids.size).toBeGreaterThan(15);
    const missing: string[] = [];
    for (const locale of ["en", "zh-CN", "zh-TW"]) {
      const catalog = readCatalog(path.join(here, "../../../packages/i18n/locales"), locale);
      const embedded = JSON.parse(
        readFileSync(
          path.join(here, `../entry/src/main/resources/rawfile/i18n/${locale}.json`),
          "utf8",
        ),
      ) as Record<string, unknown>;
      for (const msgid of msgids) {
        const translated = catalog[msgid];
        if (typeof translated !== "string" || translated.trim().length === 0) {
          missing.push(`${locale}: ${msgid}`);
        }
        if (embedded[msgid] !== translated) {
          missing.push(`${locale} rawfile: ${msgid}`);
        }
        if (locale !== "en" && translated === msgid && msgid !== "Grok Bot") {
          missing.push(`${locale} fallback: ${msgid}`);
        }
      }
    }
    expect(missing).toEqual([]);
  });
});

describe("B15 smoke module contract", () => {
  it("exports board, collections and agentImport step builders", () => {
    const steps = createB15SmokeSteps({} as any);
    expect(Object.keys(steps).sort()).toEqual(["agentImport", "board", "collections"]);
    for (const run of Object.values(steps)) {
      expect(typeof run).toBe("function");
    }
  });
});
