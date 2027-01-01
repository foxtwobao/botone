import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { CapabilityInstallSchema } from "@rakazo/contracts";
import { appContract } from "@rakazo/contracts/app-contract";
import {
  browsablePlugins as upstreamBrowse,
  skillDirectoryQuery as upstreamDirectoryQuery,
  filterPlugins as upstreamFilter,
  installedPluginParts as upstreamInstalledParts,
  pluginInstallInput as upstreamInstallInput,
  pluginSkillCount as upstreamSkillCount,
  skillPacks as upstreamSkillPacks,
  sortOwnSkills as upstreamSortOwnSkills,
} from "@rakazo/core";
import { afterAll, describe, expect, it } from "vitest";
import type * as integrationDecodePort from "../entry/src/main/ets/contract/decode-integrations.ets";
import type { PluginEntryView } from "../entry/src/main/ets/contract/decode-integrations.ets";
import type * as pluginDecodePort from "../entry/src/main/ets/contract/decode-plugins.ets";
import type * as skillDecodePort from "../entry/src/main/ets/contract/decode-skills.ets";
import type * as pluginPort from "../entry/src/main/ets/features/integrations/plugins/plugin-rules.ets";
import type * as skillPort from "../entry/src/main/ets/features/integrations/skills/skill-rules.ets";
import type * as controllersPort from "../entry/src/main/ets/features/integrations/skills/skills-controller.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-plugin-skills-"));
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
const decoderDependencies = [
  "contract/decode",
  "contract/decode-approvals",
  "contract/decode-plugins",
  "contract/decode-skills",
  "contract/decode-integrations",
  "features/integrations/catalog/catalog-rules",
  "features/integrations/mcp/mcp-rules",
  "features/integrations/plugins/plugin-rules",
  "features/integrations/skills/skill-rules",
];
const plugins = await loadPort<typeof pluginPort>(
  "features/integrations/plugins/plugin-rules",
  ...decoderDependencies,
);
const skills = await loadPort<typeof skillPort>(
  "features/integrations/skills/skill-rules",
  ...decoderDependencies,
);
const controllers = await loadPort<typeof controllersPort>(
  "features/integrations/skills/skills-controller",
  ...decoderDependencies,
);
const pluginDecoder = await loadPort<typeof pluginDecodePort>(
  "contract/decode-plugins",
  "contract/decode",
);
const integrationDecoder = await loadPort<typeof integrationDecodePort>(
  "contract/decode-integrations",
  "contract/decode",
  "contract/decode-approvals",
  "contract/decode-plugins",
);
const skillDecoder = await loadPort<typeof skillDecodePort>(
  "contract/decode-skills",
  "contract/decode",
  "contract/decode-integrations",
  "contract/decode-approvals",
  "contract/decode-plugins",
);

const schema = (group: string, method: string) => {
  const value = group
    .split(".")
    .reduce<Record<string, unknown>>(
      (current, key) => current[key] as Record<string, unknown>,
      appContract as unknown as Record<string, unknown>,
    );
  return (
    value[method] as {
      "~orpc": { inputSchema: { safeParse: (input: unknown) => { success: boolean } } };
    }
  )["~orpc"].inputSchema;
};

const entry = (id: string, over: Partial<PluginEntryView> = {}): PluginEntryView => ({
  id,
  name: id,
  displayName: id,
  description: `${id} description`,
  keywords: [id],
  category: "productivity",
  logo: "",
  homepage: "",
  domains: [],
  registry: "fixture",
  source: `https://example.com/${id}`,
  installedSource: `https://example.com/${id}`,
  hasConnector: true,
  skillCount: 1,
  featured: true,
  ...over,
});
const app = (slug: string) => ({
  connectorId: "connector-managed",
  slug,
  name: slug,
  description: "",
  logo: null,
  connected: false,
  noAuth: false,
  chatApp: false,
});
const preview = () => ({
  format: "agent-plugins",
  name: "Research Tools",
  version: "1.0.0",
  description: "Research",
  author: null,
  homepage: null,
  repository: "https://example.com/research",
  license: null,
  keywords: [],
  resolvedSha: "a".repeat(40),
  pinnedSource: `https://example.com/research@${"a".repeat(40)}`,
  installedSource: "https://example.com/research",
  digest: `sha256:${"b".repeat(64)}`,
  skills: [{ name: "research", description: "Search" }],
  mcpServers: [],
  skipped: [],
  builtinNames: [],
});
describe("Harmony plugin catalog and install rules", () => {
  it("matches core managed-brand browsing, categories and combined filtering", () => {
    const entries = [
      entry("gmail", { hasConnector: false, category: "communication", skillCount: 2 }),
      entry("research"),
      entry("other", { category: "" }),
    ];
    const catalog = [app("gmail")];
    const actual = plugins.browsablePlugins(entries, catalog);
    const coreEntries = entries.map((row) => ({
      ...row,
      category: row.category || null,
      logo: row.logo || null,
      homepage: row.homepage || null,
    }));
    const expected = upstreamBrowse(coreEntries as never, catalog as never);
    expect(actual.plugins.map((row) => row.id)).toEqual(expected.plugins.map((row) => row.id));
    expect([...actual.pluginForApp.keys()]).toEqual([...expected.pluginForApp.keys()]);
    expect(plugins.pluginCatalogCategories([...actual.plugins, ...entries.slice(0, 1)])).toEqual([
      "productivity",
      "communication",
    ]);
    for (const [query, category] of [
      ["res", ""],
      ["", "other"],
      ["", "productivity"],
    ]) {
      expect(
        plugins.filterPlugins(actual.plugins, query, category, (name) => name).map((row) => row.id),
      ).toEqual(
        upstreamFilter(expected.plugins, query, category || null, (name) => name).map(
          (row) => row.id,
        ),
      );
    }
  });

  it("builds exactly the core install payload and validates every write against appContract", () => {
    const body = plugins.pluginInstallInput(
      preview() as never,
      "https://example.com/research",
      true,
      ["connector", "skills"],
    );
    expect(body).toEqual(
      upstreamInstallInput(preview() as never, "https://example.com/research", true, [
        "connector",
        "skills",
      ]),
    );
    for (const [group, method, input] of [
      ["capabilities", "install", body],
      ["capabilities", "pluginParts", { id: "install-research", parts: [] }],
      ["capabilities", "pluginPreview", { source: "https://example.com/research" }],
      ["mcp.assignments", "approve", { botId: "bot-1", serverId: "server-1" }],
      ["mcp.assignments", "list", { botId: "bot-1" }],
      ["marketplace", "skillDirectorySearch", { query: "research" }],
      ["agentSkills", "get", { skillId: "skill-own" }],
      [
        "agentSkills",
        "create",
        { content: "---\nname: custom\n---\n\nDo it.", organization: true },
      ],
      ["agentSkills", "update", { skillId: "skill-own", content: "Updated instructions" }],
      ["agentSkills", "remove", { skillId: "skill-own" }],
    ] as const) {
      expect(schema(group, method), `${group}/${method} exists`).toBeDefined();
      expect(schema(group, method).safeParse(input).success, `${group}/${method} payload`).toBe(
        true,
      );
    }
    expect(
      schema("capabilities", "install").safeParse({ ...body, pluginParts: ["unknown"] }).success,
    ).toBe(false);
    expect(schema("agentSkills", "update").safeParse({ skillId: "skill-own" }).success).toBe(false);
  });

  it("decodes complete previews and rejects malformed install-critical fields", () => {
    expect(pluginDecoder.decodePluginPreview(preview())?.name).toBe("Research Tools");
    expect(pluginDecoder.decodePluginPreview({ ...preview(), digest: "bad" })).toBeNull();
    expect(pluginDecoder.decodePluginPreview({ ...preview(), resolvedSha: "bad" })).toBeNull();
    expect(
      pluginDecoder.decodeSkillDirectory({
        results: [
          {
            id: "directory-1",
            name: "Research Plus",
            source: "https://example.com/research-plus",
            repository: "fixture/research-plus",
            installs: 42,
          },
        ],
      }),
    ).toHaveLength(1);
    expect(pluginDecoder.decodeSkillDirectory({ results: [{ id: "missing-fields" }] })).toBeNull();
  });
});

describe("Harmony skills search and editor rules", () => {
  it("matches core pack filtering, own-skill ordering and directory eligibility", () => {
    const packs = [
      entry("featured", { hasConnector: false }),
      entry("hidden", { hasConnector: false, featured: false }),
      entry("connector", { hasConnector: true }),
    ];
    expect(skills.skillPacks(packs, "").map((row) => row.id)).toEqual(
      upstreamSkillPacks(packs as never, "").map((row) => row.id),
    );
    expect(skills.skillPacks(packs, "hidden").map((row) => row.id)).toEqual(["hidden"]);
    const own = [
      { id: "builtin", source: "builtin" },
      { id: "user", source: "user" },
      { id: "plugin", source: "plugin" },
    ];
    expect(skills.sortOwnSkills(own as never).map((row) => row.id)).toEqual(
      upstreamSortOwnSkills(own).map((row) => row.id),
    );
    for (const value of ["", "a", " research ", "x".repeat(101)]) {
      expect(skills.skillDirectoryQuery(value, "research")).toEqual(
        upstreamDirectoryQuery(value, "research"),
      );
    }
  });

  it("uses the injected 300ms scheduler and cancels stale directory requests", async () => {
    let callback = () => {};
    let delay = 0;
    let cancelled = -1;
    const scheduler: controllersPort.SkillScheduler = {
      schedule(next, milliseconds) {
        callback = next;
        delay = milliseconds;
        return 7;
      },
      cancel(id) {
        cancelled = id;
      },
    };
    const calls: string[] = [];
    const send = async (procedure: string, input: Record<string, object>): Promise<object> => {
      calls.push(procedure);
      if (procedure === "agentSkills/list") return [];
      if (procedure === "capabilities/list") return [];
      if (procedure === "marketplace/catalog") return { entries: [], unavailableRegistries: [] };
      if (procedure === "marketplace/skillDirectorySearch") {
        expect(schema("marketplace", "skillDirectorySearch").safeParse(input).success).toBe(true);
        return { results: [] };
      }
      throw new Error(`Unexpected procedure ${procedure}`);
    };
    const controller = new controllers.SkillsController(send as never, scheduler);
    expect(await controller.load()).toBe(true);
    controller.changeQuery("r");
    expect(delay).toBe(0);
    controller.changeQuery("research");
    expect(delay).toBe(300);
    controller.changeQuery("re");
    expect(cancelled).toBe(7);
    controller.changeQuery("research");
    callback();
    await Promise.resolve();
    await Promise.resolve();
    expect(controller.snapshot().directoryRequested).toBe("research");
    expect(calls).toContain("marketplace/skillDirectorySearch");
    controller.cancel();
  });

  it("persists skill create/update/remove through real schema-shaped RPCs", async () => {
    const writes: Array<{ procedure: string; input: Record<string, object> }> = [];
    let saved = {
      id: "skill-own",
      name: "Custom",
      description: "Custom skill",
      content: "Initial",
      source: "user",
      readOnly: false,
      createdAt: "2026-12-27T00:00:00.000Z",
      updatedAt: "2026-12-27T00:00:00.000Z",
    };
    const send = async (procedure: string, input: Record<string, object>): Promise<object> => {
      writes.push({ procedure, input });
      if (procedure === "agentSkills/get") return saved;
      if (procedure === "agentSkills/update") {
        saved = { ...saved, content: String(input.content) };
        return saved;
      }
      if (procedure === "agentSkills/remove") return { ok: true };
      throw new Error(`Unexpected procedure ${procedure}`);
    };
    const controller = new controllers.SkillController(send as never, "skill-own", "space-fake");
    expect(await controller.load()).toBe(true);
    expect(skillDecoder.decodeAgentSkill(controller.snapshot().skill)?.content).toBe("Initial");
    expect(skills.skillCanSave("skill-own", controller.snapshot().skill, "Initial")).toBe(false);
    expect(skills.skillCanSave("skill-own", controller.snapshot().skill, "Changed")).toBe(true);
    expect(await controller.save("Changed", false)).toEqual({ ok: true, created: false });
    expect(schema("agentSkills", "update").safeParse(writes.at(-1)?.input).success).toBe(true);
    expect(await controller.remove()).toBe(true);
    expect(schema("agentSkills", "remove").safeParse(writes.at(-1)?.input).success).toBe(true);
  });

  it("keeps read-only and unloaded skills from being overwritten", () => {
    const readOnly = {
      id: "skill-builtin",
      name: "Built in",
      description: "Built in",
      content: "Read only",
      source: "builtin",
      readOnly: true,
      createdAt: "2026-12-27T00:00:00.000Z",
      updatedAt: "2026-12-27T00:00:00.000Z",
    };
    expect(skills.skillCanSave("skill-builtin", readOnly as never, "Changed")).toBe(false);
    expect(skills.skillCanSave("missing", null, "New content")).toBe(false);
    expect(skills.skillDeleteAction(readOnly as never)).toBe("remove");
    expect(skills.skillDeleteAction({ ...readOnly, source: "plugin" } as never)).toBe("");
    expect(skillDecoder.decodeAgentSkill({ ...readOnly, content: 42 })).toBeNull();
  });
});

describe("partial and legacy plugin install decoding", () => {
  const baseRow = (config: Record<string, unknown>) => ({
    id: "install-partial",
    kind: "plugin",
    name: "Research Tools",
    source: "https://github.com/acme/research",
    version: "1.2.3",
    digest: null,
    secretConfigured: false,
    config,
    createdAt: "2026-12-27T00:00:00.000Z",
  });

  it("keeps schema-valid legacy configs with partial or missing parts", () => {
    const partial = baseRow({ parts: ["skills"] });
    expect(CapabilityInstallSchema.safeParse(partial).success).toBe(true);
    const rows = integrationDecoder.decodeCapabilityInstalls([partial]);
    expect(rows).not.toBeNull();
    expect(rows).toHaveLength(1);
    expect(rows![0].plugin).toBeNull();
    expect(rows![0].parts).toEqual(["skills"]);
    expect(plugins.installedPluginParts(rows![0])).toEqual(upstreamInstalledParts(partial.config));
    expect(plugins.pluginSkillCount(rows![0])).toBeNull();

    const connectorOnly = baseRow({ parts: ["connector"] });
    expect(CapabilityInstallSchema.safeParse(connectorOnly).success).toBe(true);
    const connectorRows = integrationDecoder.decodeCapabilityInstalls([connectorOnly])!;
    expect(plugins.installedPluginParts(connectorRows[0])).toEqual(
      upstreamInstalledParts(connectorOnly.config),
    );
    expect(plugins.pluginSkillCount(connectorRows[0])).toBe(0);

    const legacy = baseRow({});
    expect(CapabilityInstallSchema.safeParse(legacy).success).toBe(true);
    const legacyRows = integrationDecoder.decodeCapabilityInstalls([legacy])!;
    expect(legacyRows[0].plugin).toBeNull();
    expect(plugins.installedPluginParts(legacyRows[0])).toEqual(
      upstreamInstalledParts(legacy.config),
    );

    const oddParts = baseRow({ parts: ["unknown-part"] });
    expect(CapabilityInstallSchema.safeParse(oddParts).success).toBe(true);
    const oddRows = integrationDecoder.decodeCapabilityInstalls([oddParts])!;
    expect(plugins.installedPluginParts(oddRows[0])).toEqual(
      upstreamInstalledParts(oddParts.config),
    );

    expect(integrationDecoder.decodeCapabilityInstalls([{ ...partial, id: "" }])).toBeNull();
    expect(integrationDecoder.decodeCapabilityInstalls([{ ...partial, kind: "bogus" }])).toBeNull();
  });

  it("reports known skill counts only when preview skills are available", () => {
    const view = integrationDecoder.decodeCapabilityInstalls([baseRow({ parts: ["skills"] })])![0];
    const withPreview = {
      ...view,
      plugin: {
        format: "plugin",
        name: "Research Tools",
        version: "1.2.3",
        description: "",
        author: "",
        homepage: "",
        repository: "",
        license: "",
        keywords: [],
        resolvedSha: "",
        pinnedSource: "",
        installedSource: "",
        digest: "",
        skills: [{ name: "research-search", description: "Search" }],
        mcpServers: [],
        skipped: [],
        builtinNames: [],
      },
    };
    expect(plugins.pluginSkillCount(withPreview)).toBe(1);
  });
});

describe("pluginSkillCount upstream parity", () => {
  it("matches upstream pluginSkillCount across partial config combinations", () => {
    const configs: Record<string, unknown>[] = [
      {},
      { parts: ["skills"] },
      { parts: ["connector"] },
      { parts: ["unknown"] },
      {
        parts: ["skills"],
        skills: [
          { name: "a", description: "A" },
          { name: "b", description: "B" },
        ],
      },
      { skills: [{ name: "a", description: "A" }] },
      { skills: [{ name: "missing-description" }] },
      { skills: [{ name: "a", description: "A", files: ["ref.md"] }] },
    ];
    for (const config of configs) {
      const input = {
        id: "install-1",
        kind: "plugin",
        name: "Plugin",
        source: "https://github.com/acme/plugin",
        version: null,
        digest: null,
        secretConfigured: false,
        config,
        createdAt: "2026-12-27T00:00:00.000Z",
      };
      const parsed = CapabilityInstallSchema.parse(input);
      const rows = integrationDecoder.decodeCapabilityInstalls([input])!;
      expect(plugins.pluginSkillCount(rows[0])).toBe(upstreamSkillCount(parsed));
    }
  });
});
