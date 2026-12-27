// Offline integrations, managed connections, custom sources and MCP management RPCs. Inputs are
// intentionally strict: missing fields, wrong enums and stale revisions fail instead of passing a
// native client with a misspelled payload. Every id and credential is a fake local fixture value.

import { currentApprovalRules } from "../approvals/fixture.mjs";
import { bearer, json, rpcError } from "../fixture-http.mjs";
import {
  findIntegrationMcpServer,
  listIntegrationMcpServers,
  makeIntegrationServer,
  removeIntegrationMcpServer,
  resetIntegrationMcpStore,
  saveIntegrationMcpServer,
} from "./mcp-store.mjs";
import {
  handlePluginSkillsRpc,
  makePluginInstall,
  pluginSkillsState,
  resetPluginSkillsFixture,
  syncPluginInstallServers,
  updatePluginSkillsControl,
} from "./plugin-skills-fixture.mjs";

const stamp = "2026-12-27T00:00:00.000Z";
let sequence;
let catalog;
let connections;
let installs;
let presets;
let writes;
let ready;
let oauthOutcome;
let devicePolls;
let deviceOutcome;
let assignments;
let catalogSize;
let holdNextCompletion;
let mcpBeginStatus;
let permissionMode;

const seedCatalog = () => [
  {
    connectorId: "connector-managed",
    slug: "gmail",
    name: "Gmail",
    description: "Search and send email",
    logo: null,
    connected: false,
    noAuth: false,
  },
  {
    connectorId: "connector-managed",
    slug: "notion",
    name: "Notion",
    description: "Search and edit pages",
    logo: null,
    connected: true,
    noAuth: false,
  },
  {
    connectorId: "connector-managed",
    slug: "hackernews",
    name: "Hacker News",
    description: "Read stories",
    logo: null,
    connected: false,
    noAuth: true,
  },
  {
    connectorId: "connector-managed",
    slug: "slack",
    name: "Slack",
    description: "Message your bot",
    logo: null,
    connected: false,
    noAuth: false,
    chatApp: true,
  },
];

const seedPresets = () => [
  {
    id: "fixture-oauth",
    name: "Fixture OAuth",
    description: "Browser sign-in",
    url: "https://oauth.example.com/mcp",
    site: "https://example.com",
    signIn: true,
    featured: true,
  },
  {
    id: "fixture-device",
    name: "Fixture Device",
    description: "Device code sign-in",
    url: "https://device.example.com/mcp",
    signIn: true,
    deviceFlow: {
      authorizationEndpoint: "https://example.com/oauth/device",
      tokenEndpoint: "https://example.com/oauth/token",
      clientId: "fixture-client",
      scope: "read",
    },
  },
  {
    id: "fixture-token",
    name: "Fixture Token",
    description: "Token and endpoint form",
    defaultUrl: "https://token.example.com/mcp",
    urlPlaceholder: "https://example.com/mcp",
  },
  {
    id: "fixture-open",
    name: "Public Docs",
    description: "No account needed",
    url: "https://docs.example.com/mcp",
    noAuth: true,
  },
];

const seedInstalls = () => [
  {
    id: "install-api",
    kind: "api",
    name: "Team API",
    source: "https://api.example.com/openapi.json",
    version: null,
    digest: null,
    secretConfigured: false,
    config: { openApi: true, auth: { type: "none" } },
    manageable: true,
    availability: { allSpaces: true, spaceIds: ["space-fake"] },
    createdAt: stamp,
  },
  makePluginInstall("https://example.com/gmail", ["skills"], "install-gmail"),
];

function expandCatalog() {
  if (catalogSize <= 4) return;
  const base = [...catalog];
  for (let index = 5; index <= catalogSize; index += 1) {
    base.push({
      connectorId: "connector-managed",
      slug: `app-${index}`,
      name: `Example App ${index}`,
      description: "Fixture catalog entry",
      logo: null,
      connected: false,
      noAuth: true,
    });
  }
  catalog = base;
}

export function resetIntegrationsFixture() {
  sequence = 0;
  catalog = seedCatalog();
  catalogSize = 4;
  connections = [
    {
      id: "conn-notion",
      connectorId: "connector-managed",
      provider: "notion",
      displayName: "Notion workspace",
      status: "connected",
      capabilities: [],
      createdAt: stamp,
      manageable: true,
    },
  ];
  installs = seedInstalls();
  presets = seedPresets();
  writes = [];
  ready = new Set(["conn-notion"]);
  oauthOutcome = "success";
  holdNextCompletion = false;
  mcpBeginStatus = "required";
  permissionMode = "ask";
  resetPluginSkillsFixture();
  devicePolls = new Map();
  deviceOutcome = "success";
  assignments = [];
  resetIntegrationMcpStore();
}

resetIntegrationsFixture();

function pluginSkillsContext() {
  return {
    installs,
    setInstalls: (next) => {
      installs = next;
    },
    writes,
    nextSequence: () => ++sequence,
    getAssignments: () => assignments,
    setAssignments: (next) => {
      assignments = next;
    },
  };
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

function validUrl(value) {
  if (typeof value !== "string" || value.length > 2048) return false;
  try {
    const parsed = new URL(value);
    return (
      (parsed.protocol === "https:" || parsed.protocol === "http:") &&
      !parsed.username &&
      !parsed.password &&
      !parsed.hash
    );
  } catch {
    return false;
  }
}

function validConfig(config) {
  return (
    record(config) &&
    validName(config.name) &&
    /^[a-z0-9][a-z0-9_-]{0,63}$/.test(config.slug) &&
    (config.transport === "streamable_http" || config.transport === "sse") &&
    validUrl(config.endpoint) &&
    record(config.headers ?? {}) &&
    (config.secret === undefined || typeof config.secret === "string") &&
    (config.oauthClient === undefined ||
      config.oauthClient === null ||
      (record(config.oauthClient) && validName(config.oauthClient.clientId, 512)))
  );
}

function connectionRow(row) {
  return { capabilities: [], createdAt: stamp, ...row };
}

function nextConnection(input, organization = false) {
  const id = `connection-${++sequence}`;
  const row = connectionRow({
    id,
    connectorId: input.connectorId ?? "connector-managed",
    provider: input.provider,
    displayName: input.displayName.trim(),
    status: "pending",
    ...(organization ? { organization: true } : {}),
    manageable: true,
  });
  connections.push(row);
  return row;
}

function beginManaged(req, input, organization = false, reconnect = false) {
  if (!validName(input.provider) || (!reconnect && !validName(input.displayName, 80))) return null;
  let row;
  if (reconnect) {
    row = connections.find(
      (item) => item.id === input.connectionId && item.organization && item.status !== "revoked",
    );
    if (!row) return null;
  } else {
    row = nextConnection(input, organization);
  }
  const item = catalog.find(
    (entry) => entry.connectorId === row.connectorId && entry.slug === row.provider,
  );
  if (!item) return null;
  const host = req.headers.host ?? "127.0.0.1:8787";
  const callback = `http://${host}/integrations/callback`;
  if (item.noAuth) ready.add(row.id);
  return {
    connectionId: row.id,
    authorizationUrl: item.noAuth
      ? null
      : `http://${host}/fake-connection-oauth?connection=${encodeURIComponent(row.id)}&redirect_uri=${encodeURIComponent(callback)}`,
  };
}

function updateServer(id, input, access) {
  const server = findIntegrationMcpServer(id);
  if (
    access !== undefined &&
    (!record(access) || typeof access.allBots !== "boolean" || !Array.isArray(access.botIds))
  )
    return null;
  if (!server || input.expectedRevision !== server.revision || !validConfig(input.config))
    return null;
  const config = input.config;
  const next = {
    ...server,
    slug: config.slug,
    name: config.name.trim(),
    description: config.description ?? server.description,
    enabled: config.enabled ?? server.enabled,
    verbatimResults: config.verbatimResults ?? server.verbatimResults,
    transport: config.transport,
    endpoint: config.endpoint,
    headerKeys: Object.entries(config.headers ?? {})
      .filter(([, value]) => value)
      .map(([key]) => key),
    hasSecret: Boolean(config.secret) || server.hasSecret,
    oauthClientId:
      config.oauthClient === null ? null : (config.oauthClient?.clientId ?? server.oauthClientId),
    revision: server.revision + 1,
    updatedAt: stamp,
    ...(access ? { allBots: access.allBots } : {}),
  };
  saveIntegrationMcpServer(next);
  if (access) {
    assignments = assignments.filter((row) => row.serverId !== id);
    for (const botId of access.botIds ?? []) {
      assignments.push({
        id: `assignment-${++sequence}`,
        botId,
        serverId: id,
        allowAllTools: true,
        allowedTools: [],
        createdAt: stamp,
        updatedAt: stamp,
      });
    }
  }
  return next;
}

function newServer(config, over = {}) {
  const id = `server-${++sequence + 10}`;
  return makeIntegrationServer(id, {
    slug: config.slug,
    name: config.name.trim(),
    description: config.description ?? "",
    transport: config.transport,
    endpoint: config.endpoint,
    headerKeys: Object.entries(config.headers ?? {})
      .filter(([, value]) => value)
      .map(([key]) => key),
    hasSecret: Boolean(config.secret),
    oauthClientId: config.oauthClient?.clientId ?? null,
    ...over,
  });
}

function handleMcp(req, res, input) {
  const id = input.id ?? input.serverId;
  // Approval-card decisions belong to the approvals fixture; plugin assignment writes have no card.
  if (req.url === "/rpc/mcp/assignments/approve" && (input.threadId || input.messageId))
    return false;
  if (req.url === "/rpc/mcp/servers/update" && id === "server-1") return false;
  if (req.url === "/rpc/mcp/oauth/begin" && input.serverId === "server-1") return false;
  if (
    req.url === "/rpc/mcp/oauth/complete" &&
    !String(input.sessionId ?? "").startsWith("integration-session-")
  )
    return false;

  if (req.url === "/rpc/mcp/servers/spaceAccess") {
    const servers = listIntegrationMcpServers()
      .filter((server) => server.organization)
      .map((server) => ({
        id: server.id,
        name: server.name,
        availability: server.availability ?? { allSpaces: true, spaceIds: ["space-fake"] },
      }));
    return ok(res, {
      json: {
        spaces: [
          { id: "space-fake", name: "Fake Space" },
          { id: "space-other", name: "Research Space" },
        ],
        servers,
      },
    });
  }
  if (
    req.url === "/rpc/mcp/servers/create" ||
    req.url === "/rpc/mcp/servers/createForOrganization"
  ) {
    if (!validConfig(input)) return bad(res, "invalid MCP config");
    const server = newServer(
      input,
      req.url.endsWith("ForOrganization")
        ? {
            organization: true,
            organizationTools: null,
            availability: { allSpaces: true, spaceIds: ["space-fake"] },
          }
        : {},
    );
    saveIntegrationMcpServer(server);
    writes.push({ procedure: req.url, input });
    return ok(res, { json: server });
  }
  if (
    req.url === "/rpc/mcp/servers/createInSpaces" ||
    req.url === "/rpc/mcp/servers/createForBots"
  ) {
    if (!validConfig(input.config)) return bad(res, "invalid scoped MCP config");
    if (req.url.endsWith("createInSpaces")) {
      if (
        !Array.isArray(input.spaceIds) ||
        !input.spaceIds.length ||
        input.spaceIds.some((id) => typeof id !== "string" || !id) ||
        !record(input.access) ||
        typeof input.access.allBots !== "boolean" ||
        !Array.isArray(input.access.botIds)
      )
        return bad(res, "invalid Space access");
    } else if (
      !Array.isArray(input.botIds) ||
      input.botIds.some((id) => typeof id !== "string" || !id)
    )
      return bad(res, "invalid bot access");
    const botIds = req.url.endsWith("createInSpaces") ? input.access.botIds : input.botIds;
    const allBots = req.url.endsWith("createInSpaces") ? input.access.allBots : false;
    const server = newServer(input.config, {
      allBots,
      ...(req.url.endsWith("createInSpaces")
        ? { availability: { allSpaces: false, spaceIds: input.spaceIds } }
        : {}),
    });
    saveIntegrationMcpServer(server);
    for (const botId of botIds)
      assignments.push({
        id: `assignment-${++sequence}`,
        botId,
        serverId: server.id,
        allowAllTools: true,
        allowedTools: [],
        createdAt: stamp,
        updatedAt: stamp,
      });
    writes.push({ procedure: req.url, input });
    return ok(res, { json: server });
  }
  if (req.url === "/rpc/mcp/servers/update" || req.url === "/rpc/mcp/servers/save") {
    const saved = updateServer(id, input, req.url.endsWith("/save") ? input.access : undefined);
    if (!saved) return bad(res, "stale or invalid MCP update");
    writes.push({ procedure: req.url, input });
    return ok(res, { json: saved });
  }
  if (req.url === "/rpc/mcp/servers/agents") {
    const server = findIntegrationMcpServer(id);
    if (!server || typeof input.allBots !== "boolean" || !Array.isArray(input.botIds))
      return bad(res, "invalid MCP agents");
    server.allBots = input.allBots;
    assignments = assignments.filter((row) => row.serverId !== id);
    for (const botId of input.botIds)
      assignments.push({
        id: `assignment-${++sequence}`,
        botId,
        serverId: id,
        allowAllTools: true,
        allowedTools: [],
        createdAt: stamp,
        updatedAt: stamp,
      });
    saveIntegrationMcpServer(server);
    writes.push({ procedure: req.url, input });
    return ok(res, {
      json: { server, assignments: assignments.filter((row) => row.serverId === id) },
    });
  }
  if (req.url === "/rpc/mcp/servers/remove") {
    if (typeof id !== "string" || !findIntegrationMcpServer(id))
      return bad(res, "unknown MCP server");
    removeIntegrationMcpServer(id);
    assignments = assignments.filter((row) => row.serverId !== id);
    writes.push({ procedure: req.url, input });
    return ok(res, { json: { ok: true } });
  }
  if (req.url === "/rpc/mcp/servers/test") {
    const server = findIntegrationMcpServer(id);
    if (!server) return bad(res, "unknown MCP server");
    server.health = { status: "ok", message: null, toolCount: 2, checkedAt: stamp };
    saveIntegrationMcpServer(server);
    writes.push({ procedure: req.url, input });
    return ok(res, { json: server });
  }
  if (req.url === "/rpc/mcp/servers/tools" || req.url === "/rpc/connections/tools") {
    if (req.url.endsWith("servers/tools") && !findIntegrationMcpServer(id))
      return bad(res, "unknown MCP server");
    const slug = req.url.endsWith("connections/tools")
      ? input.provider
      : findIntegrationMcpServer(id).slug;
    if (
      req.url.endsWith("connections/tools") &&
      (typeof input.connectorId !== "string" || typeof slug !== "string")
    )
      return bad(res, "invalid app tools");
    const upper = slug.toUpperCase().replace(/[^A-Z0-9]+/g, "_");
    return ok(res, {
      json: [
        {
          name: `${upper}_SEARCH`,
          description: "Search records",
          readOnly: true,
          approvalKey: `app-tool/${JSON.stringify(["connector-managed", slug, `${upper}_SEARCH`])}`,
        },
        {
          name: `${upper}_SEND`,
          description: "Send a record",
          readOnly: false,
          approvalKey: `app-tool/${JSON.stringify(["connector-managed", slug, `${upper}_SEND`])}`,
        },
      ],
    });
  }
  if (req.url === "/rpc/mcp/servers/organizationTools") {
    const server = findIntegrationMcpServer(id);
    if (
      !server ||
      input.expectedRevision !== server.revision ||
      !(
        input.tools === null ||
        (Array.isArray(input.tools) && input.tools.every((name) => validName(name, 200)))
      )
    )
      return bad(res, "invalid organization tools");
    server.organizationTools = input.tools;
    server.revision += 1;
    saveIntegrationMcpServer(server);
    writes.push({ procedure: req.url, input });
    return ok(res, { json: { ok: true } });
  }
  if (req.url === "/rpc/mcp/servers/addAccount") {
    const parent =
      findIntegrationMcpServer(id) ??
      (id === "server-1" ? makeIntegrationServer("server-1", { name: "Example MCP" }) : null);
    if (
      !parent ||
      !validName(input.name, 60) ||
      !record(input.headers ?? {}) ||
      (input.expectedEndpoint !== undefined && input.expectedEndpoint !== parent.endpoint)
    )
      return bad(res, "invalid MCP account");
    const account = makeIntegrationServer(`account-${++sequence}`, {
      slug: parent.slug,
      name: input.name.trim(),
      transport: parent.transport,
      endpoint: parent.endpoint,
      accountOfId: parent.id,
      headerKeys: Object.entries(input.headers ?? {})
        .filter(([, value]) => value)
        .map(([key]) => key),
      oauthClientId: input.oauthClient?.clientId ?? null,
      allBots: parent.allBots,
    });
    saveIntegrationMcpServer(account);
    writes.push({ procedure: req.url, input });
    return ok(res, { json: account });
  }
  if (req.url === "/rpc/mcp/assignments/all") return ok(res, { json: assignments });
  if (req.url === "/rpc/mcp/assignments/list") {
    if (typeof input.botId !== "string" || !input.botId) return bad(res, "invalid assignment bot");
    return ok(res, { json: assignments.filter((row) => row.botId === input.botId) });
  }
  if (req.url === "/rpc/mcp/assignments/approve") {
    if (
      typeof input.botId !== "string" ||
      !input.botId ||
      typeof input.serverId !== "string" ||
      !findIntegrationMcpServer(input.serverId)
    )
      return bad(res, "invalid MCP assignment");
    let assignment = assignments.find(
      (row) => row.botId === input.botId && row.serverId === input.serverId,
    );
    if (!assignment) {
      assignment = {
        id: `assignment-${++sequence}`,
        botId: input.botId,
        serverId: input.serverId,
        allowAllTools: true,
        allowedTools: [],
        createdAt: stamp,
        updatedAt: stamp,
      };
      assignments.push(assignment);
    }
    writes.push({ procedure: req.url, input });
    return ok(res, { json: assignment });
  }
  if (req.url === "/rpc/mcp/servers/connect") {
    if (!validName(input.name) || !validUrl(input.endpoint) || input.client !== "mobile")
      return bad(res, "invalid MCP connect");
    const existing = listIntegrationMcpServers().find(
      (server) => server.endpoint === input.endpoint && !server.accountOfId,
    );
    const server =
      existing ??
      newServer({
        slug: `integration-${++sequence}`,
        name: input.name,
        transport: "streamable_http",
        endpoint: input.endpoint,
        headers: {},
      });
    saveIntegrationMcpServer(server);
    const preset = presets.find(
      (item) => item.url === input.endpoint || item.defaultUrl === input.endpoint,
    );
    const signIn = preset?.signIn
      ? {
          status: "authorization_required",
          sessionId: `integration-session-${++sequence}`,
          authorizationUrl: `http://${req.headers.host ?? "127.0.0.1:8787"}/fake-mcp-oauth?session=integration-session-${sequence}`,
        }
      : { status: "already_connected" };
    writes.push({ procedure: req.url, input });
    return ok(res, { json: { server, signIn, setupRequired: false } });
  }
  if (req.url === "/rpc/mcp/oauth/begin") {
    const server = findIntegrationMcpServer(input.serverId);
    if (
      !server ||
      input.client !== "mobile" ||
      (input.expectedEndpoint !== undefined && input.expectedEndpoint !== server.endpoint)
    )
      return bad(res, "invalid MCP OAuth begin");
    writes.push({ procedure: req.url, input });
    if (mcpBeginStatus === "not_requested") {
      return ok(res, { json: { status: "authorization_not_requested" } });
    }
    const sessionId = `integration-session-${++sequence}`;
    return ok(res, {
      json: {
        status: "authorization_required",
        sessionId,
        authorizationUrl: `http://${req.headers.host ?? "127.0.0.1:8787"}/fake-mcp-oauth?session=${sessionId}`,
      },
    });
  }
  if (req.url === "/rpc/mcp/oauth/complete") {
    if (
      typeof input.sessionId !== "string" ||
      typeof input.code !== "string" ||
      !input.code ||
      input.state !== input.sessionId
    )
      return bad(res, "invalid MCP OAuth completion");
    for (const server of listIntegrationMcpServers()) {
      if (server.oauthStatus !== "connected") server.oauthStatus = "connected";
      saveIntegrationMcpServer(server);
    }
    writes.push({ procedure: req.url, input });
    return ok(res, { json: { ok: true } });
  }
  return false;
}

export function handleIntegrationsRpc(req, res, body) {
  if (!req.url?.startsWith("/rpc/")) return false;
  const owned =
    req.url.startsWith("/rpc/connections/") ||
    req.url.startsWith("/rpc/capabilities/") ||
    req.url === "/rpc/approvalRules/effective" ||
    req.url === "/rpc/organizations/list" ||
    req.url === "/rpc/availability/set" ||
    req.url === "/rpc/onboarding/appConnected" ||
    req.url === "/rpc/marketplace/catalog" ||
    req.url === "/rpc/marketplace/skillDirectorySearch" ||
    req.url.startsWith("/rpc/agentSkills/") ||
    req.url.startsWith("/rpc/mcp/");
  if (!owned) return false;
  if (bearer(req) !== "fake-token") {
    rpcError(res, 401, "UNAUTHORIZED", "Session expired");
    return true;
  }
  const input = JSON.parse(body || "{}").json ?? {};
  if (req.url.startsWith("/rpc/mcp/")) {
    const handled = handleMcp(req, res, input);
    if (handled !== false) return handled;
  }
  if (handlePluginSkillsRpc(req, res, input, pluginSkillsContext())) return true;
  if (req.url === "/rpc/connections/tools") return handleMcp(req, res, input);
  if (req.url === "/rpc/connections/catalog") {
    const query = typeof input.query === "string" ? input.query.trim().toLowerCase() : "";
    const rows = catalog.filter(
      (item) =>
        (!query || `${item.name} ${item.slug}`.toLowerCase().includes(query)) &&
        (!input.connectorId || item.connectorId === input.connectorId),
    );
    return ok(res, { json: rows });
  }
  if (req.url === "/rpc/connections/list") return ok(res, { json: connections });
  if (
    [
      "/rpc/connections/begin",
      "/rpc/connections/beginForOrganization",
      "/rpc/connections/reconnectOrganization",
    ].includes(req.url)
  ) {
    const reconnect = req.url.endsWith("reconnectOrganization");
    const started = beginManaged(req, input, req.url.endsWith("ForOrganization"), reconnect);
    if (!started) return bad(res, "invalid connection begin");
    writes.push({ procedure: req.url, input, connectionId: started.connectionId });
    return ok(res, { json: started });
  }
  if (req.url === "/rpc/connections/complete") {
    const row = connections.find((item) => item.id === input.connectionId);
    if (!row) {
      rpcError(res, 404, "NOT_FOUND", "Connection not found");
      return true;
    }
    if (holdNextCompletion) holdNextCompletion = false;
    else if (ready.has(row.id)) row.status = "connected";
    writes.push({ procedure: req.url, input, status: row.status });
    return ok(res, { json: row });
  }
  if (req.url === "/rpc/connections/rename") {
    const row = connections.find((item) => item.id === input.connectionId);
    if (!row || !validName(input.displayName, 80)) return bad(res, "invalid connection label");
    row.displayName = input.displayName.trim();
    writes.push({ procedure: req.url, input });
    return ok(res, { json: row });
  }
  if (req.url === "/rpc/connections/revoke") {
    const row = connections.find((item) => item.id === input.connectionId);
    if (!row) return bad(res, "unknown connection");
    row.status = "revoked";
    ready.delete(row.id);
    writes.push({ procedure: req.url, input });
    return ok(res, { json: { ok: true } });
  }
  if (req.url === "/rpc/approvalRules/effective") {
    return ok(res, {
      json: {
        target: { scope: "account", spaceId: "space-fake" },
        mode: permissionMode,
        rules: currentApprovalRules("account"),
      },
    });
  }
  if (req.url === "/rpc/organizations/list") {
    return ok(res, {
      json: {
        activeOrganizationId: "org-fake",
        organizations: [
          {
            id: "org-fake",
            name: "Fake Organization",
            defaultSpaceId: "space-fake",
            spaceIds: ["space-fake", "space-other"],
            canManage: true,
            role: "owner",
            memberCount: 3,
          },
        ],
      },
    });
  }
  if (req.url === "/rpc/capabilities/list") return ok(res, { json: installs });
  if (req.url === "/rpc/capabilities/sourcePresets") return ok(res, { json: presets });
  if (req.url === "/rpc/capabilities/install") {
    if (
      !["skill", "mcp", "api", "graphql"].includes(input.kind) ||
      !validName(input.name) ||
      !validUrl(input.source) ||
      !record(input.config ?? {}) ||
      (input.credential !== undefined && typeof input.credential !== "string")
    )
      return bad(res, "invalid source install");
    const install = {
      id: `install-${++sequence}`,
      kind: input.kind,
      name: input.name.trim(),
      source: input.source.trim(),
      version: null,
      digest: null,
      secretConfigured: Boolean(input.credential),
      config: input.config ?? {},
      manageable: true,
      availability: { allSpaces: true, spaceIds: ["space-fake"] },
      createdAt: stamp,
    };
    installs.push(install);
    writes.push({ procedure: req.url, input });
    return ok(res, { json: install });
  }
  if (req.url === "/rpc/capabilities/remove") {
    if (typeof input.id !== "string" || !installs.some((item) => item.id === input.id))
      return bad(res, "unknown source");
    const removed = installs.find((item) => item.id === input.id);
    if (removed?.kind === "plugin") syncPluginInstallServers(removed, [], pluginSkillsContext());
    installs = installs.filter((item) => item.id !== input.id);
    writes.push({ procedure: req.url, input });
    return ok(res, { json: { ok: true } });
  }
  if (req.url === "/rpc/capabilities/catalogSearch") {
    if (
      typeof input.query !== "string" ||
      input.query.trim().length > 253 ||
      typeof input.usePublicCatalog !== "boolean"
    )
      return bad(res, "invalid catalog search");
    const query = input.query.trim().toLowerCase();
    writes.push({ procedure: req.url, input });
    const results =
      query.includes("public") || query.includes("example")
        ? [
            {
              domain: "example.com",
              name: "Public Example",
              description: "Public MCP fixture",
              pageUrl: null,
              surfaces: [
                {
                  kind: "mcp",
                  slug: "public-example",
                  source: "https://public.example.com/mcp",
                  auth: { type: "oauth", headerName: null, note: null },
                },
              ],
            },
          ]
        : [];
    return ok(res, { json: { enabled: true, results } });
  }
  if (req.url === "/rpc/capabilities/deviceFlow/begin") {
    if (input.presetId !== "fixture-device") return bad(res, "unknown device-flow preset");
    const sessionToken = `device-${++sequence}`;
    devicePolls.set(sessionToken, 0);
    writes.push({ procedure: req.url, input });
    return ok(res, {
      json: {
        sessionToken,
        userCode: "FAKE-CODE",
        verificationUri: "https://example.com/device",
        expiresIn: 60,
        interval: 1,
      },
    });
  }
  if (req.url === "/rpc/capabilities/deviceFlow/poll") {
    if (typeof input.sessionToken !== "string" || !devicePolls.has(input.sessionToken))
      return bad(res, "unknown device session");
    const count = devicePolls.get(input.sessionToken) + 1;
    devicePolls.set(input.sessionToken, count);
    writes.push({ procedure: req.url, input });
    if (deviceOutcome === "denied") return ok(res, { json: { status: "denied" } });
    if (deviceOutcome === "expired") return ok(res, { json: { status: "expired" } });
    if (count === 1) return ok(res, { json: { status: "pending" } });
    const install = {
      id: `install-${++sequence}`,
      kind: "mcp",
      name: "Fixture Device",
      source: "https://device.example.com/mcp",
      version: null,
      digest: null,
      secretConfigured: true,
      config: { preset: "fixture-device" },
      manageable: true,
      availability: { allSpaces: true, spaceIds: ["space-fake"] },
      createdAt: stamp,
    };
    installs.push(install);
    return ok(res, { json: { status: "connected", install } });
  }
  if (req.url === "/rpc/availability/set") {
    if (
      !["skill", "mcpServer", "install"].includes(input.kind) ||
      typeof input.id !== "string" ||
      typeof input.allSpaces !== "boolean" ||
      !Array.isArray(input.spaceIds) ||
      !input.spaceIds.length
    )
      return bad(res, "invalid availability");
    const value = { allSpaces: input.allSpaces, spaceIds: input.spaceIds };
    if (input.kind === "install") {
      const install = installs.find((item) => item.id === input.id);
      if (!install) return bad(res, "unknown source");
      install.availability = value;
    } else {
      const server = findIntegrationMcpServer(input.id);
      if (!server) return bad(res, "unknown MCP server");
      server.availability = value;
      saveIntegrationMcpServer(server);
    }
    writes.push({ procedure: req.url, input });
    return ok(res, { json: value });
  }
  if (req.url === "/rpc/onboarding/appConnected") {
    if (
      typeof input.botId !== "string" ||
      !input.botId ||
      typeof input.provider !== "string" ||
      !input.provider
    )
      return bad(res, "invalid app card completion");
    writes.push({ procedure: req.url, input });
    return ok(res, { json: { ok: true } });
  }
  return false;
}

export function handleIntegrationsControl(req, res, body) {
  if (req.url === "/__integrationControl") {
    const input = body ? JSON.parse(body) : {};
    if (["success", "denied", "bad_state"].includes(input.oauthOutcome))
      oauthOutcome = input.oauthOutcome;
    if (["success", "denied", "expired"].includes(input.deviceOutcome))
      deviceOutcome = input.deviceOutcome;
    if (Number.isInteger(input.catalogSize) && input.catalogSize >= 4 && input.catalogSize <= 200) {
      catalogSize = input.catalogSize;
      catalog = seedCatalog();
      expandCatalog();
    }
    if (input.readyConnection) ready.add(input.readyConnection);
    if (typeof input.holdNextCompletion === "boolean")
      holdNextCompletion = input.holdNextCompletion;
    if (["required", "not_requested"].includes(input.mcpBeginStatus))
      mcpBeginStatus = input.mcpBeginStatus;
    if (["ask", "never", "auto"].includes(input.permissionMode))
      permissionMode = input.permissionMode;
    updatePluginSkillsControl(input);
    return ok(res, { ok: true });
  }
  if (req.url === "/__integrationState") {
    return ok(res, {
      connections,
      installs,
      presets,
      writes,
      oauthOutcome,
      servers: listIntegrationMcpServers(),
      assignments,
      ...pluginSkillsState(),
    });
  }
  return false;
}

export function handleIntegrationsPage(req, res) {
  if (req.url?.startsWith("/fake-connection-oauth")) {
    const parsed = new URL(req.url, "http://fixture.local");
    const connection = parsed.searchParams.get("connection") ?? "";
    const host = req.headers.host ?? "127.0.0.1:8787";
    const state = oauthOutcome === "bad_state" ? "wrong-state" : `state-${connection}`;
    const error =
      oauthOutcome === "denied"
        ? "&error=access_denied"
        : oauthOutcome === "bad_state"
          ? "&error=invalid_state"
          : "";
    // The real provider and backend finish their server-side exchange before redirecting the
    // browser. ArkWeb intercepts that redirect, so readiness cannot depend on a callback page load.
    if (oauthOutcome === "success" && connections.some((row) => row.id === connection))
      ready.add(connection);
    const target = `http://${host}/integrations/callback?connection=${encodeURIComponent(connection)}&state=${encodeURIComponent(state)}${error}`;
    res.writeHead(200, { "content-type": "text/html; charset=utf-8" });
    res.end(
      `<!doctype html><meta name="viewport" content="width=device-width"><title>Connection OAuth fixture</title><p>Authorizing…</p><script>location.replace(${JSON.stringify(target)})</script>`,
    );
    return true;
  }
  if (req.url?.startsWith("/integrations/callback")) {
    const parsed = new URL(req.url, "http://fixture.local");
    const connection = parsed.searchParams.get("connection") ?? "";
    const state = parsed.searchParams.get("state") ?? "";
    const error = parsed.searchParams.get("error") ?? "";
    const valid =
      connections.some((row) => row.id === connection) && state === `state-${connection}` && !error;
    if (valid) ready.add(connection);
    res.writeHead(valid ? 200 : 400, { "content-type": "text/html; charset=utf-8" });
    res.end(
      `<!doctype html><title>Connection callback</title><p>${valid ? "You can close this window." : "Authorization failed."}</p>`,
    );
    return true;
  }
  return false;
}
