// B15 routing through the REAL fixture server: the same `scripts/spike-sse-server.mjs` the device
// smoke runs, imported in-process on an ephemeral port. Every B15 procedure is reached over HTTP
// exactly as the app reaches it, so a handler shadowed by another fixture's catch-all fails here
// even when its own direct unit test passes.
import type { AddressInfo } from "node:net";
import { appContract } from "@rakazo/contracts/app-contract";
import {
  AGENT_IMPORT_ARCHIVE_LIMITS,
  AGENT_IMPORT_NOT_FOUND,
  GROK_BOT_REPLY_MAX_LENGTH,
  readGrokBotExportJson,
} from "@rakazo/core";
import { afterAll, beforeAll, beforeEach, describe, expect, it } from "vitest";
import type { z } from "zod";
import { spikeServer } from "../scripts/spike-sse-server.mjs";
import { board, engine } from "./tasks-port-loader";

let port = 0;
beforeAll(async () => {
  await new Promise<void>((resolve) => spikeServer.listen(0, "127.0.0.1", resolve));
  port = (spikeServer.address() as AddressInfo).port;
});
afterAll(async () => {
  await new Promise<void>((resolve) => spikeServer.close(() => resolve()));
});
beforeEach(async () => {
  await call("/__reset", {});
});

async function call(path: string, input?: unknown, token = "fake-token") {
  const response = await fetch(`http://127.0.0.1:${port}${path}`, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      ...(token ? { authorization: `Bearer ${token}` } : {}),
      "x-rakazo-space-id": "space-fake",
    },
    body: input === undefined ? "" : JSON.stringify({ json: input }),
  });
  const body = (await response.json()) as Record<string, unknown>;
  return { status: response.status, body, json: body.json as Record<string, unknown> };
}

function outputSchema(proc: string) {
  const value = proc
    .split(".")
    .reduce<unknown>((node, key) => (node as Record<string, unknown>)[key], appContract);
  return (value as { "~orpc": { outputSchema: z.ZodType } })["~orpc"].outputSchema;
}

const GROK_EXPORT = JSON.stringify({
  format: "grok-bot-export",
  version: 1,
  bots: [
    {
      export_id: "grok-routing",
      name: "Routing Bot",
      instructions: "Be helpful.",
      memories: ["Remember Falcon"],
      skills: [],
      routines: [],
      apps: [],
    },
  ],
  groups: [],
});

const IMPORT_PREVIEW = {
  files: [{ path: "grok-bot-export.json", content: GROK_EXPORT }],
  includeSecrets: false,
  skillFiles: {},
};

const IMPORT_CREATE = {
  importKey: "b15-routing-key-0001",
  ...IMPORT_PREVIEW,
  name: "Routing Bot",
  description: "Imported from Grok",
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
};

describe("B15 RPCs through the real fixture server", () => {
  it("routes bots/importPreview to the import handler, not the bots catch-all", async () => {
    const preview = await call("/rpc/bots/importPreview", IMPORT_PREVIEW);
    expect(preview.status).toBe(200);
    const plan = appContract.bots.importPreview["~orpc"].outputSchema.parse(preview.json);
    expect(plan.suggestedName).toBe("Routing Bot");
  });

  it("answers every B15 procedure over HTTP with schema-valid output", async () => {
    const cases: Array<[string, unknown, string]> = [
      ["/rpc/collections/list", {}, "collections.list"],
      [
        "/rpc/collections/create",
        { name: "Routed list", fields: [{ id: "title", name: "Title", type: "text" }] },
        "collections.create",
      ],
      [
        "/rpc/collections/archive",
        { collectionId: "collection-3", archived: true },
        "collections.archive",
      ],
      [
        "/rpc/collections/records/list",
        { collectionId: "collection-1" },
        "collections.records.list",
      ],
      [
        "/rpc/collections/records/save",
        { collectionId: "collection-1", values: { title: "Routed record" } },
        "collections.records.save",
      ],
      [
        "/rpc/collections/records/archive",
        { collectionId: "collection-1", recordId: "record-1", archived: true },
        "collections.records.archive",
      ],
      ["/rpc/pins/pin", { collectionId: "collection-1" }, "pins.pin"],
      ["/rpc/pins/unpin", { collectionId: "collection-1" }, "pins.unpin"],
      [
        "/rpc/bots/importMany",
        {
          agents: [
            {
              importKey: "b15-routing-many-0001",
              files: [{ path: "grok-bot-export.json", content: GROK_EXPORT }],
            },
          ],
        },
        "bots.importMany",
      ],
      [
        "/rpc/bots/importGroups",
        { groups: [{ name: "Routing team", botIds: ["bot-1", "bot-2"] }] },
        "bots.importGroups",
      ],
    ];
    for (const [path, input, proc] of cases) {
      const result = await call(path, input);
      expect(result.status, path).toBe(200);
      expect(() => outputSchema(proc).parse(result.json), path).not.toThrow();
    }
  });

  it("refuses malformed input with the real schema boundary and the client's error envelope", async () => {
    const cases: Array<[string, unknown]> = [
      ["/rpc/collections/create", { name: "" }],
      ["/rpc/collections/list", "not an object"],
      ["/rpc/collections/archive", { archived: true }],
      ["/rpc/collections/records/list", { collectionId: "collection-1", limit: 0 }],
      ["/rpc/collections/records/save", { collectionId: "collection-1", values: "title" }],
      [
        "/rpc/collections/records/archive",
        { collectionId: "collection-1", recordId: "record-1", archived: "maybe" },
      ],
      ["/rpc/pins/pin", {}],
      ["/rpc/pins/unpin", { pageId: "page-1", collectionId: "collection-1" }],
      ["/rpc/bots/importPreview", { files: [] }],
      ["/rpc/bots/importCreate", { ...IMPORT_CREATE, importKey: "short" }],
      ["/rpc/bots/importMany", { agents: [] }],
      ["/rpc/bots/importGroups", { groups: [{ name: "", botIds: [] }] }],
    ];
    for (const [path, input] of cases) {
      const result = await call(path, input);
      expect(result.status, path).toBe(400);
      expect(result.json.code, path).toBe("BAD_REQUEST");
      expect(result.json.status, path).toBe(400);
      expect(typeof result.json.message, path).toBe("string");
    }
  });

  it("refuses malformed JSON before writes and rejects a mismatched selection", async () => {
    const invalid = await fetch(`http://127.0.0.1:${port}/rpc/bots/importPreview`, {
      method: "POST",
      headers: { authorization: "Bearer fake-token" },
      body: "{",
    });
    expect(invalid.status).toBe(400);
    const mismatch = await call("/rpc/bots/importCreate", {
      ...IMPORT_CREATE,
      selection: { ...IMPORT_CREATE.selection, skills: ["missing"] },
    });
    expect(mismatch.status).toBe(400);
    expect(mismatch.json).toMatchObject({
      code: "BAD_REQUEST",
      data: { reason: "selection_mismatch" },
    });
  });

  it("requires the session on every B15 route", async () => {
    for (const path of [
      "/rpc/collections/list",
      "/rpc/pins/pin",
      "/rpc/bots/importPreview",
      "/rpc/bots/importCreate",
      "/rpc/bots/importMany",
      "/rpc/bots/importGroups",
    ]) {
      const result = await call(path, {}, "");
      expect(result.status, path).toBe(401);
    }
  });

  it("is idempotent per import key and refuses a key reused for another request", async () => {
    const first = await call("/rpc/bots/importCreate", IMPORT_CREATE);
    expect(first.status).toBe(200);
    const created = appContract.bots.importCreate["~orpc"].outputSchema.parse(first.json);
    // The same key with the same request returns the first bot; no second bot is created.
    const again = await call("/rpc/bots/importCreate", IMPORT_CREATE);
    expect(again.status).toBe(200);
    expect(appContract.bots.importCreate["~orpc"].outputSchema.parse(again.json).id).toBe(
      created.id,
    );
    // The same key with different files or choices is refused with the import_reused reason.
    const conflict = await call("/rpc/bots/importCreate", {
      ...IMPORT_CREATE,
      importKey: "b15-routing-key-0002",
    });
    expect(conflict.status).toBe(409);
    expect(conflict.json).toMatchObject({ code: "CONFLICT", data: { reason: "name_just_taken" } });
    const reused = await call("/rpc/bots/importCreate", { ...IMPORT_CREATE, name: "Another name" });
    expect(reused.status).toBe(412);
    expect(reused.json.code).toBe("PRECONDITION_FAILED");
    expect(reused.json.message).toBe(
      "This import was already used with different files or choices.",
    );
    expect((reused.json.data as Record<string, unknown>).reason).toBe("import_reused");
  });

  it("reports per-agent and per-group refusals the way production does", async () => {
    const nameless = JSON.stringify({
      format: "grok-bot-export",
      version: 1,
      bots: [{ export_id: "grok-nameless", instructions: "No name here" }],
    });
    const many = await call("/rpc/bots/importMany", {
      agents: [
        {
          importKey: "b15-routing-many-0002",
          files: [{ path: "grok-bot-export.json", content: GROK_EXPORT }],
        },
        {
          importKey: "b15-routing-many-0003",
          files: [{ path: "grok-bot-export.json", content: nameless }],
        },
      ],
    });
    const results = outputSchema("bots.importMany").parse(many.json) as Array<
      Record<string, unknown>
    >;
    expect(many.status).toBe(200);
    expect(results.length).toBe(2);
    expect("bot" in results[0]!).toBe(true);
    expect(results[1]!.error).toBe(AGENT_IMPORT_NOT_FOUND);
    const few = await call("/rpc/bots/importGroups", {
      groups: [{ name: "Lonely", botIds: ["bot-1"] }],
    });
    const groups = outputSchema("bots.importGroups").parse(few.json) as Array<
      Record<string, unknown>
    >;
    expect(few.status).toBe(200);
    expect(groups[0]!.error).toBe("A group needs at least 2 imported bots.");
    expect((groups[0]!.data as Record<string, unknown>).reason).toBe("group_too_few_members");
  });

  it("says so when the files hold no Grok export", async () => {
    const notExport = await call("/rpc/bots/importPreview", {
      files: [{ path: "grok-bot-export.json", content: "just some notes" }],
      includeSecrets: false,
      skillFiles: {},
    });
    expect(notExport.status).toBe(400);
    expect(notExport.json.message).toBe("No OpenClaw, Hermes or agent document found.");
  });

  it("still 404s an unknown bot route, so the fix is scoped to the import routes", async () => {
    const unknown = await call("/rpc/bots/doesNotExist", {});
    expect(unknown.status).toBe(404);
  });

  it("moves, archives, restores and resets a migrated task through the records API", async () => {
    const collectionId = "board-list";
    const recordId = "ticket-1";
    const move = board.taskSave(collectionId, { kind: "move", id: recordId, status: "blocked" });
    const moved = await call("/rpc/collections/records/save", move);
    expect(moved.json.values).toMatchObject({
      comments: "Keep me",
      status: "blocked",
      ticket_id: "T-1",
    });
    const read = async () =>
      appContract.collections.records.list["~orpc"].outputSchema.parse(
        (await call("/rpc/collections/records/list", { collectionId })).json,
      );
    await call("/rpc/collections/records/archive", { collectionId, recordId, archived: true });
    expect(await read()).toHaveLength(1);
    await call("/rpc/collections/records/archive", { collectionId, recordId, archived: false });
    expect(await read()).toHaveLength(2);
    await call("/__reset", {});
    expect((await read())[0]?.values.status).toBe("todo");
  });

  it("reads a Grok export with the shared parser limits", () => {
    // Guards the contract the fixture and the app both lean on: one export file per preview.
    const bots = readGrokBotExportJson(GROK_EXPORT);
    expect(bots.map((bot) => bot.name)).toEqual(["Routing Bot"]);
    expect(GROK_BOT_REPLY_MAX_LENGTH).toBeLessThan(AGENT_IMPORT_ARCHIVE_LIMITS.archiveBytes);
  });
  it("resumes an interrupted group via HTTP without recreating successful bots or repeating a group", async () => {
    const bundle = engine.parseReply(
      JSON.stringify({
        format: "grok-bot-export",
        version: 1,
        bots: [
          { name: "One", instructions: "One" },
          { name: "Two", instructions: "Two" },
        ],
        groups: [{ name: "Pair", members: ["One", "Two"] }],
      }),
    );
    const batch = new engine.ImportBatch(bundle);
    let keys = 0;
    const key = () => `routing-retry-${++keys}`;
    const firstKey = batch.keyFor(bundle.rows[0]!.id, key);
    let interrupted = true;
    const calls: string[] = [];
    const send = async (proc: string, input: Record<string, unknown>) => {
      calls.push(proc);
      const result = await call(`/rpc/${proc}`, input);
      expect(result.status).toBe(200);
      if (proc === "bots/importMany")
        return appContract.bots.importMany["~orpc"].outputSchema.parse(result.json);
      const groups = appContract.bots.importGroups["~orpc"].outputSchema.parse(result.json);
      if (interrupted) throw new Error("response interrupted");
      return groups;
    };
    const first = await batch.run(batch.picked(), key, send);
    expect(first.kind).toBe("interrupted");
    expect(batch.picked()).toEqual([]);
    expect(batch.bots.size).toBe(2);
    expect(batch.keyFor(bundle.rows[0]!.id, key)).toBe(firstKey);
    expect(keys).toBe(2);
    interrupted = false;
    const retry = await batch.run(batch.picked(), key, send);
    expect(retry.kind).toBe("finished");
    expect(batch.restored.size).toBe(1);
    expect(batch.pickedGroups()).toEqual([]);
    await batch.run(batch.picked(), key, send);
    expect(calls).toEqual(["bots/importMany", "bots/importGroups", "bots/importGroups"]);
    const logs = (await call("/__requests", {})).body.requests as Array<{
      path: string;
      body: string;
    }>;
    const imports = logs.filter((entry) => entry.path.startsWith("/rpc/bots/import"));
    expect(imports).toHaveLength(3);
    expect(imports.every((entry) => !entry.body)).toBe(true);
  });
});
