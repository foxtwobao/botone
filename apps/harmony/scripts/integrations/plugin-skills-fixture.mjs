// Offline plugin previews/parts, marketplace/skill-directory search and SKILL.md CRUD. The main
// integrations fixture owns installs and assignments and passes their accessors in one context.
import { json, rpcError } from "../fixture-http.mjs";
import {
  listIntegrationMcpServers,
  makeIntegrationServer,
  removeIntegrationMcpServer,
  saveIntegrationMcpServer,
} from "./mcp-store.mjs";

const stamp = "2026-12-27T00:00:00.000Z";
const PLUGIN_SHA = "a".repeat(40);
const PLUGIN_DIGEST = `sha256:${"b".repeat(64)}`;
let marketplace;
let marketplaceUnavailable;
let marketplaceSize;
let directoryError;
let agentSkills;

function pluginPreview(source) {
  const base = String(source).split("#")[0].split("@")[0].replace(/\/$/, "");
  const research = base.toLowerCase().includes("research");
  const gmail = base.toLowerCase().includes("gmail");
  const name = research
    ? "Research Tools"
    : gmail
      ? "Gmail"
      : base.split("/").pop() || "Imported skill";
  const skills = research
    ? [
        {
          name: "research-search",
          description: "Search fixture sources",
          files: ["references/search.md"],
        },
        { name: "research-summary", description: "Summarize fixture results" },
      ]
    : [
        {
          name: gmail ? "email-search" : "imported-skill",
          description: "Reusable fixture instructions",
        },
        ...(gmail ? [{ name: "email-summary", description: "Summarize email threads" }] : []),
      ];
  return {
    format: "agent-plugins",
    name,
    version: "1.0.0",
    description: research ? "Fixture research connector and skills" : `${name} skill pack`,
    author: "Fixture Author",
    homepage: null,
    repository: base,
    license: "MIT",
    keywords: research ? ["research", "search"] : ["skills"],
    resolvedSha: PLUGIN_SHA,
    pinnedSource: `${base}@${PLUGIN_SHA}`,
    installedSource: base,
    digest: PLUGIN_DIGEST,
    skills,
    mcpServers: research
      ? [
          {
            name: "Research",
            transport: "streamable_http",
            endpoint: "https://research.example.com/mcp",
            staticHeaderKeys: [],
          },
        ]
      : [],
    skipped: [],
    builtinNames: [],
  };
}

export function makePluginInstall(source, parts, id) {
  const preview = pluginPreview(source);
  return {
    id,
    kind: "plugin",
    name: preview.name,
    source: preview.installedSource,
    version: preview.version,
    digest: preview.digest,
    secretConfigured: false,
    config: { ...preview, parts },
    manageable: true,
    availability: { allSpaces: true, spaceIds: ["space-fake"] },
    createdAt: stamp,
  };
}

const seedMarketplace = () => [
  {
    id: "fixture:gmail",
    name: "gmail",
    displayName: "Gmail",
    description: "Email skills",
    keywords: ["email"],
    category: "communication",
    logo: null,
    homepage: null,
    domains: [],
    registry: "fixture",
    source: "https://example.com/gmail",
    installedSource: "https://example.com/gmail",
    hasConnector: false,
    skillCount: 2,
  },
  {
    id: "fixture:notion",
    name: "notion",
    displayName: "Notion",
    description: "Page skills",
    keywords: ["pages"],
    category: "productivity",
    logo: null,
    homepage: null,
    domains: [],
    registry: "fixture",
    source: "https://example.com/notion",
    installedSource: "https://example.com/notion",
    hasConnector: false,
    skillCount: 1,
  },
  {
    id: "fixture:research",
    name: "research",
    displayName: "Research Tools",
    description: "Search and summarize fixture sources",
    keywords: ["research", "search"],
    category: "productivity",
    logo: null,
    homepage: "https://example.com",
    domains: ["example.com"],
    registry: "fixture",
    source: "https://example.com/research",
    installedSource: "https://example.com/research",
    hasConnector: true,
    skillCount: 2,
  },
];

function expandMarketplace() {
  const base = seedMarketplace();
  for (let index = 4; index <= marketplaceSize; index += 1) {
    base.push({
      id: `fixture:plugin-${index}`,
      name: `plugin-${index}`,
      displayName: `Example Plugin ${index}`,
      description: "Fixture plugin catalog entry",
      keywords: ["example"],
      category: index % 2 ? "code" : null,
      logo: null,
      homepage: null,
      domains: [],
      registry: "fixture",
      source: `https://example.com/plugin-${index}`,
      installedSource: `https://example.com/plugin-${index}`,
      hasConnector: true,
      skillCount: 0,
    });
  }
  marketplace = base;
}

const seedAgentSkills = () => [
  {
    id: "skill-own",
    name: "Meeting notes",
    description: "Summarize meetings",
    content:
      "---\nname: meeting-notes\ndescription: Summarize meetings.\n---\n\nList decisions and actions.\n",
    source: "user",
    readOnly: false,
    createdAt: stamp,
    updatedAt: stamp,
  },
  {
    id: "skill-builtin",
    name: "Built-in Research",
    description: "Built-in research guidance",
    content:
      "---\nname: built-in-research\ndescription: Built-in research guidance.\n---\n\nRead the sources.\n",
    source: "builtin",
    readOnly: true,
    createdAt: stamp,
    updatedAt: stamp,
  },
];

export function resetPluginSkillsFixture() {
  marketplaceUnavailable = false;
  marketplaceSize = 3;
  expandMarketplace();
  directoryError = false;
  agentSkills = seedAgentSkills();
}

function ok(res, value) {
  json(res, 200, value);
  return true;
}

function bad(res, message) {
  rpcError(res, 400, "BAD_REQUEST", message);
  return true;
}

function record(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function validName(value, max = 120) {
  return typeof value === "string" && value.trim().length > 0 && value.trim().length <= max;
}

export function syncPluginInstallServers(install, parts, context) {
  const existing = listIntegrationMcpServers().filter((server) => server.installId === install.id);
  if (!parts.includes("connector")) {
    for (const server of existing) {
      context.setAssignments(context.getAssignments().filter((row) => row.serverId !== server.id));
      removeIntegrationMcpServer(server.id);
    }
    return;
  }
  for (const connector of install.config.mcpServers ?? []) {
    if (existing.some((server) => server.endpoint === connector.endpoint)) continue;
    const server = makeIntegrationServer(`plugin-server-${context.nextSequence()}`, {
      installId: install.id,
      slug: "plugin-connector",
      name: `${install.config.name}: ${connector.name}`,
      description: install.config.description,
      transport: connector.transport,
      endpoint: connector.endpoint,
      oauthAuthorizationServer: connector.oauthAuthorizationServer ?? null,
    });
    saveIntegrationMcpServer(server);
  }
}

function parsedSkillDocument(content, fallback = {}) {
  const name = /^name:\s*(.+)$/m.exec(content)?.[1]?.trim() || fallback.name || "Custom skill";
  const description =
    /^description:\s*(.+)$/m.exec(content)?.[1]?.trim() || fallback.description || "Custom skill";
  return { name: name.slice(0, 80), description: description.slice(0, 2000) };
}

function handleCapabilities(req, res, input, context) {
  if (req.url === "/rpc/capabilities/pluginPreview") {
    if (typeof input.source !== "string" || !input.source.trim() || input.source.length > 2048)
      return bad(res, "invalid plugin source");
    context.writes.push({ procedure: req.url, input });
    return ok(res, { json: pluginPreview(input.source) });
  }
  if (req.url === "/rpc/capabilities/install" && input.kind === "plugin") {
    if (
      !validName(input.name) ||
      typeof input.source !== "string" ||
      !input.source.trim() ||
      input.source.length > 2048 ||
      input.pluginDigest !== PLUGIN_DIGEST ||
      !record(input.config ?? {}) ||
      (input.organization !== undefined && typeof input.organization !== "boolean") ||
      (input.pluginParts !== undefined &&
        (!Array.isArray(input.pluginParts) ||
          !input.pluginParts.length ||
          input.pluginParts.length > 2 ||
          input.pluginParts.some((part) => part !== "connector" && part !== "skills")))
    )
      return bad(res, "invalid plugin install");
    const preview = pluginPreview(input.source);
    if (preview.name !== input.name) return bad(res, "plugin name does not match preview");
    const parts = input.pluginParts ?? [
      ...(preview.mcpServers.length ? ["connector"] : []),
      ...(preview.skills.length ? ["skills"] : []),
    ];
    const install = makePluginInstall(input.source, parts, `install-${context.nextSequence()}`);
    if (input.organization) {
      install.organization = true;
      delete install.availability;
    }
    context.installs.push(install);
    syncPluginInstallServers(install, parts, context);
    context.writes.push({ procedure: req.url, input });
    return ok(res, { json: install });
  }
  if (req.url === "/rpc/capabilities/pluginParts") {
    const install = context.installs.find((item) => item.kind === "plugin" && item.id === input.id);
    if (
      !install ||
      !Array.isArray(input.parts) ||
      input.parts.length > 2 ||
      input.parts.some((part) => part !== "connector" && part !== "skills")
    )
      return bad(res, "invalid plugin parts");
    context.writes.push({ procedure: req.url, input });
    syncPluginInstallServers(install, input.parts, context);
    if (!input.parts.length) {
      context.setInstalls(context.installs.filter((item) => item.id !== install.id));
      return ok(res, { json: { install: null } });
    }
    install.config.parts = input.parts;
    return ok(res, { json: { install } });
  }
  return false;
}

function handleMarketplace(req, res, input, context) {
  if (req.url === "/rpc/marketplace/catalog") {
    if (typeof input.query !== "string" || input.query.trim().length > 200)
      return bad(res, "invalid marketplace query");
    const query = input.query.trim().toLowerCase();
    const entries = marketplace.filter(
      (entry) =>
        !query ||
        `${entry.name} ${entry.displayName} ${entry.description} ${entry.keywords.join(" ")}`
          .toLowerCase()
          .includes(query),
    );
    return ok(res, {
      json: {
        entries,
        unavailableRegistries: marketplaceUnavailable ? ["fixture"] : [],
        skippedEntries: 0,
      },
    });
  }
  if (req.url === "/rpc/marketplace/skillDirectorySearch") {
    if (
      typeof input.query !== "string" ||
      input.query.trim().length < 2 ||
      input.query.trim().length > 100
    )
      return bad(res, "invalid skill directory query");
    if (directoryError) return bad(res, "skill directory unavailable");
    const query = input.query.trim().toLowerCase();
    const results = [
      {
        id: "directory-research",
        name: "Research Plus",
        source: "https://example.com/research-plus",
        repository: "fixture/research-plus",
        installs: 42,
      },
      {
        id: "directory-gmail",
        name: "Gmail Directory",
        source: "https://example.com/gmail",
        repository: "fixture/gmail",
        installs: 20,
      },
      {
        id: "directory-gmail-helper",
        name: "Gmail Helper",
        source: "https://example.com/gmail-helper",
        repository: "fixture/gmail-helper",
        installs: 10,
      },
    ].filter((entry) => `${entry.name} ${entry.repository}`.toLowerCase().includes(query));
    context.writes.push({ procedure: req.url, input });
    return ok(res, { json: { results } });
  }
  return false;
}

function handleAgentSkills(req, res, input, context) {
  if (req.url === "/rpc/agentSkills/list") {
    return ok(res, {
      json: agentSkills.map((skill) => ({
        id: skill.id,
        name: skill.name,
        description: skill.description,
        source: skill.source,
        readOnly: skill.readOnly,
        ...(skill.organization ? { organization: true } : {}),
        ...(skill.installId ? { installId: skill.installId } : {}),
        ...(skill.availability ? { availability: skill.availability } : {}),
      })),
    });
  }
  if (req.url === "/rpc/agentSkills/get") {
    const skill = agentSkills.find(
      (item) =>
        (input.skillId && item.id === input.skillId) || (input.name && item.name === input.name),
    );
    if (!skill) return bad(res, "unknown skill");
    return ok(res, { json: skill });
  }
  if (req.url === "/rpc/agentSkills/create") {
    if (
      (input.content !== undefined &&
        (typeof input.content !== "string" ||
          !input.content.trim() ||
          input.content.length > 100000)) ||
      (input.content === undefined &&
        (!validName(input.name, 80) || !validName(input.description, 2000))) ||
      (input.organization !== undefined && typeof input.organization !== "boolean")
    )
      return bad(res, "invalid skill content");
    const content =
      input.content ??
      `---\nname: ${input.name}\ndescription: ${input.description}\n---\n\n${input.body ?? ""}`;
    const parsed = parsedSkillDocument(content, input);
    const skill = {
      id: `skill-${context.nextSequence()}`,
      ...parsed,
      content,
      source: "user",
      readOnly: false,
      ...(input.organization ? { organization: true } : {}),
      createdAt: stamp,
      updatedAt: stamp,
    };
    agentSkills.push(skill);
    context.writes.push({ procedure: req.url, input });
    return ok(res, { json: skill });
  }
  if (req.url === "/rpc/agentSkills/update") {
    const skill = agentSkills.find((item) => item.id === input.skillId);
    if (!skill || skill.readOnly) return bad(res, "skill is missing or read only");
    if (
      input.content !== undefined &&
      (typeof input.content !== "string" || !input.content.trim() || input.content.length > 100000)
    )
      return bad(res, "invalid skill content");
    if (
      input.content === undefined &&
      input.name === undefined &&
      input.description === undefined &&
      input.body === undefined
    )
      return bad(res, "empty skill update");
    if (input.content !== undefined) {
      skill.content = input.content;
      Object.assign(skill, parsedSkillDocument(input.content, skill));
    }
    if (input.name !== undefined) {
      if (!validName(input.name, 80)) return bad(res, "invalid skill name");
      skill.name = input.name;
    }
    if (input.description !== undefined) {
      if (!validName(input.description, 2000)) return bad(res, "invalid skill description");
      skill.description = input.description;
    }
    skill.updatedAt = stamp;
    context.writes.push({ procedure: req.url, input });
    return ok(res, { json: skill });
  }
  if (req.url === "/rpc/agentSkills/remove") {
    const skill = agentSkills.find((item) => item.id === input.skillId);
    if (!skill || (skill.readOnly && skill.source !== "builtin"))
      return bad(res, "skill cannot be removed");
    agentSkills = agentSkills.filter((item) => item.id !== input.skillId);
    context.writes.push({ procedure: req.url, input });
    return ok(res, { json: { ok: true } });
  }
  return false;
}

export function handlePluginSkillsRpc(req, res, input, context) {
  if (req.url.startsWith("/rpc/agentSkills/")) return handleAgentSkills(req, res, input, context);
  if (req.url.startsWith("/rpc/marketplace/")) return handleMarketplace(req, res, input, context);
  if (req.url.startsWith("/rpc/capabilities/")) return handleCapabilities(req, res, input, context);
  return false;
}

export function updatePluginSkillsControl(input) {
  if (typeof input.marketplaceUnavailable === "boolean")
    marketplaceUnavailable = input.marketplaceUnavailable;
  if (
    Number.isInteger(input.marketplaceSize) &&
    input.marketplaceSize >= 3 &&
    input.marketplaceSize <= 60
  ) {
    marketplaceSize = input.marketplaceSize;
    expandMarketplace();
  }
  if (typeof input.directoryError === "boolean") directoryError = input.directoryError;
}

export function pluginSkillsState() {
  return { agentSkills, marketplace, marketplaceUnavailable, directoryError };
}
