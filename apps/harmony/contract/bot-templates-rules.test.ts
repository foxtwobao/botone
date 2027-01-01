import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { BotTemplateSharingSchema } from "@rakazo/contracts";
import { appContract } from "@rakazo/contracts/app-contract";
import { BOT_TEMPLATES } from "@rakazo/core";
import { afterAll, describe, expect, it } from "vitest";
import type * as decoderPort from "../entry/src/main/ets/contract/decode-bot-templates.ets";
import type * as rulesPort from "../entry/src/main/ets/features/bots/templates/bot-template-rules.ets";
import { seededBot } from "../scripts/bots/fixture.mjs";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-bot-templates-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));
function copy(name: string): void {
  const file = path.join(outDir, `${name}.ts`);
  mkdirSync(path.dirname(file), { recursive: true });
  let source: string;
  if (name === "i18n/i18n") {
    source = `export function t(id: string, values?: Record<string, string>): string {
      return id.replace(/\\{([a-zA-Z]+)\\}/g, (match, key: string) => values?.[key] ?? match);
    }`;
  } else {
    source = readFileSync(path.join(appRoot, `entry/src/main/ets/${name}.ets`), "utf8")
      .replace(/from '(\.[^']*?)'/g, "from '$1.ts'")
      .replace(/Record<string, Object>/g, "Record<string, object>")
      .replace(/Object \| null/g, "object | null")
      .replace(/Object \| undefined/g, "object | undefined");
  }
  writeFileSync(file, source);
}
for (const name of [
  "contract/decode",
  "contract/decode-bots",
  "contract/decode-bot-templates",
  "features/bots/templates/bot-template-rules",
  "i18n/i18n",
])
  copy(name);
const decoder = (await import(
  pathToFileURL(path.join(outDir, "contract/decode-bot-templates.ts")).href
)) as typeof decoderPort;
const rules = (await import(
  pathToFileURL(path.join(outDir, "features/bots/templates/bot-template-rules.ts")).href
)) as typeof rulesPort;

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
const clean = (value: unknown) => JSON.parse(JSON.stringify(value));
const catalog = [
  {
    connectorId: "c1",
    slug: "gmail",
    name: "Gmail",
    description: "",
    logo: null,
    connected: false,
    noAuth: false,
    chatApp: false,
  },
  {
    connectorId: "c2",
    slug: "gmail",
    name: "Gmail work",
    description: "",
    logo: null,
    connected: true,
    noAuth: false,
    chatApp: false,
  },
  {
    connectorId: "c3",
    slug: "google-calendar",
    name: "Calendar",
    description: "",
    logo: "https://example.com/calendar.png",
    connected: true,
    noAuth: false,
    chatApp: false,
  },
];

describe("B06b bot-template contracts", () => {
  it("uses only procedures that exist in appContract", () => {
    const required = [
      "bots/templates",
      "bots/createFromTemplate",
      "bots/templateSharing",
      "bots/shareTemplate",
      "bots/unshareTemplate",
      "bots/get",
      "connections/catalog",
    ];
    const files = [
      ...readdirSync(path.join(appRoot, "entry/src/main/ets/features/bots/templates"))
        .filter((file) => file.endsWith(".ets"))
        .map((file) => `features/bots/templates/${file}`),
      "stores/bot-templates-store.ets",
      "stores/template-app-catalog-store.ets",
    ];
    const used = new Set<string>();
    for (const file of files) {
      const source = readFileSync(path.join(appRoot, `entry/src/main/ets/${file}`), "utf8");
      for (const match of source.matchAll(/(?:\bsend|\brpc)\('([a-z][\w-]*(?:\/[\w-]+)?)'/g))
        used.add(match[1]);
    }
    for (const procedure of required) {
      expect(used.has(procedure), procedure).toBe(true);
      expect(() => schema(procedure.replace("/", "."))).not.toThrow();
    }
    for (const procedure of used) expect(() => schema(procedure.replace("/", "."))).not.toThrow();
  });

  it("validates create, share and stop-sharing payloads with the real input schemas", () => {
    const created = clean(rules.createFromTemplateInput("morning-briefing", 2, "Morning briefing"));
    expect(schema("bots.createFromTemplate").safeParse(created).success).toBe(true);
    expect(
      schema("bots.createFromTemplate").safeParse({ ...created, version: undefined }).success,
    ).toBe(false);
    const shared = clean(rules.shareTemplateInput("bot-1", "fingerprint-1", "A useful bot"));
    expect(schema("bots.shareTemplate").safeParse(shared).success).toBe(true);
    expect(schema("bots.shareTemplate").safeParse({ ...shared, summary: " " }).success).toBe(false);
    expect(
      schema("bots.unshareTemplate").safeParse(clean(rules.unshareTemplateInput("bot-1"))).success,
    ).toBe(true);
  });

  it("decodes schema-parsed list, sharing and create responses", () => {
    const listing = schema("bots.templates", "output").parse([
      { ...BOT_TEMPLATES[0], botId: null },
      { ...BOT_TEMPLATES[1], botId: "bot-existing", community: true },
    ]);
    const decoded = decoder.decodeBotTemplateList(clean(listing));
    expect(decoded?.map((row) => row.id)).toEqual(["morning-briefing", "inbox-triage"]);
    expect(decoded?.[0].skills[0].body).toContain("Calendar:");
    expect(decoded?.[0].routines[0].prompt).toContain("today's briefing");

    const content = { ...BOT_TEMPLATES[0] };
    delete (content as Partial<typeof content>).id;
    delete (content as Partial<typeof content>).version;
    const sharing = BotTemplateSharingSchema.parse({
      fingerprint: "fingerprint-1",
      latest: {
        id: "share-1",
        status: "rejected",
        reason: "Needs detail",
        template: content,
        createdAt: "2026-11-21T10:00:00.000Z",
      },
      listed: false,
    });
    const decodedSharing = decoder.decodeBotTemplateSharing(clean(sharing));
    expect(decodedSharing?.latest?.status).toBe("rejected");
    expect(decodedSharing?.latest?.template.skills[0].body).toContain("Weather:");

    const created = schema("bots.createFromTemplate", "output").parse({
      bot: seededBot("bot-template", "Made"),
      created: true,
    });
    expect(decoder.decodeCreatedTemplateBot(clean(created))?.bot.id).toBe("bot-template");
  });

  it("groups built-in and shared templates without changing server order", () => {
    const decoded = decoder.decodeBotTemplateList(
      clean(
        schema("bots.templates", "output").parse(
          BOT_TEMPLATES.slice(0, 3).map((template, index) => ({
            ...template,
            botId: null,
            community: index === 1,
          })),
        ),
      ),
    );
    expect(decoded).not.toBeNull();
    const groups = rules.groupBotTemplates(decoded!);
    expect(groups.map((group) => group.key)).toEqual(["built-in", "shared"]);
    expect(groups[0].templates.map((row) => row.id)).toEqual(["morning-briefing", "pr-reviewer"]);
    expect(groups[1].templates.map((row) => row.id)).toEqual(["inbox-triage"]);
  });

  it("maps review state to the available status and recognizes a changed version", () => {
    const base = decoder.decodeBotTemplateSharing({
      fingerprint: "f",
      latest: null,
      listed: false,
    });
    expect(base).not.toBeNull();
    expect(rules.templateSharingStatus(base!)).toBe("none");
    expect(rules.templateSharingStatus({ ...base!, listed: true })).toBe("listed");
    for (const status of ["pending", "rejected"] as const) {
      const sharing = decoder.decodeBotTemplateSharing(
        clean(
          BotTemplateSharingSchema.parse({
            fingerprint: "f",
            latest: {
              id: "share-1",
              status,
              reason: status === "rejected" ? "No" : null,
              template: {
                name: "Bot",
                summary: "Summary",
                description: "",
                instructions: "Help",
                skills: [],
                routines: [],
                apps: [],
              },
              createdAt: "2026-11-21T10:00:00.000Z",
            },
            listed: false,
          }),
        ),
      );
      expect(rules.templateSharingStatus(sharing!)).toBe(status);
    }
    expect(rules.isBotTemplateChanged({ status: 412, reason: "template_changed" } as never)).toBe(
      true,
    );
    expect(rules.isBotTemplateChanged({ status: 409, reason: "other" } as never)).toBe(false);
  });

  it("keeps private bot data out of the share payload", () => {
    const bot = {
      ...seededBot("bot-private", "Private source"),
      chats: [{ text: "private-chat-probe" }],
      memory: "private-memory-probe",
      files: ["private-file-probe"],
      connections: [{ credential: "private-connection-probe" }],
    };
    const shared = clean(rules.shareTemplateInput(bot.id, "fingerprint-1", "A useful bot"));
    expect(Object.keys(shared).sort()).toEqual(["botId", "fingerprint", "summary"]);
    expect(schema("bots.shareTemplate").safeParse(shared).success).toBe(true);
    const serialized = JSON.stringify(shared);
    for (const secret of [
      "private-chat-probe",
      "private-memory-probe",
      "private-file-probe",
      "private-connection-probe",
    ]) {
      expect(serialized).not.toContain(secret);
    }
    expect(rules.templateInstructionsText(bot.description, bot.instructions)).toContain(
      "Be concise",
    );
  });

  it("computes Works with from connected catalog entries and preserves market unknowns", () => {
    const apps = rules.templateApps(["googlecalendar", "gmail", "unknown"], catalog, false);
    expect(apps.map((app) => [app.slug, app.connected])).toEqual([
      ["google-calendar", true],
      ["gmail", true],
    ]);
    const market = rules.templateApps(["unknown"], catalog, true);
    expect(market).toEqual([{ slug: "unknown", name: "unknown", logo: "", connected: false }]);
  });
});
