// Offline approval-rule, auto-review and MCP-assignment RPCs. Inputs are deliberately strict so a
// native client cannot pass tests with a misspelled scope, effect or decision field.
import { bearer, json, rpcError } from "../fixture-http.mjs";
import { listIntegrationMcpServers } from "../integrations/mcp-store.mjs";

const EFFECTS = ["always_allow", "require_approval", "deny"];
const MATCH_KINDS = ["tool", "command", "connector", "site", "connection_tool"];
const MODES = ["never", "auto", "ask"];
const ROUTES = [
  "/rpc/approvalRules/list",
  "/rpc/approvalRules/set",
  "/rpc/approvalRules/remove",
  "/rpc/autoReview/get",
  "/rpc/autoReview/set",
  "/rpc/mcp/assignments/approve",
  "/rpc/mcp/assignments/dismiss",
  "/rpc/mcp/oauth/begin",
  "/rpc/mcp/oauth/complete",
  "/rpc/mcp/servers/list",
  "/rpc/mcp/servers/update",
];

const stamp = "2026-12-27T00:00:00.000Z";
const seedRules = () => [
  {
    id: "rule-browser",
    effect: "always_allow",
    matchKind: "tool",
    matchValue: "browser_navigate",
    createdAt: stamp,
  },
  {
    id: "rule-shell",
    effect: "require_approval",
    matchKind: "tool",
    matchValue: "shell",
    createdAt: stamp,
  },
  {
    id: "rule-email",
    effect: "deny",
    matchKind: "tool",
    matchValue: "send_email",
    createdAt: stamp,
  },
];
const seedSettings = () => ({
  mode: "ask",
  enabled: true,
  checkerAvailable: true,
  skipApprovals: false,
});

let settings;
let rules;
let writes;
let decisions;
let oauthBegins;
let oauthCompletes;
let oauthClientUpdates;
let oauthMode;
let oauthOutcome;
let server;
let failNext;
let sequence;

const seedServer = () => ({
  id: "server-1",
  spaceId: "space-fake",
  slug: "example",
  name: "Example MCP",
  description: "Offline OAuth fixture",
  transport: "streamable_http",
  endpoint: "https://example.com/mcp",
  command: null,
  hasArgs: false,
  envKeys: [],
  fileKeys: [],
  headerKeys: [],
  hasSecret: false,
  oauthStatus: "none",
  oauthClientId: null,
  oauthAuthorizationServer: "https://example.com/oauth",
  oauthRedirectUri: "https://app.example.com/mcp/oauth/callback",
  health: {
    status: "error",
    message: "Register an OAuth client",
    code: "MCP_OAUTH_CLIENT_REQUIRED",
    toolCount: null,
    checkedAt: stamp,
  },
  enabled: true,
  verbatimResults: false,
  revision: 1,
  manageable: true,
  createdAt: stamp,
  updatedAt: stamp,
});

export function resetApprovalsFixture() {
  settings = { account: seedSettings(), space: { ...seedSettings(), mode: "auto" } };
  rules = {
    account: seedRules(),
    space: [
      {
        id: "rule-space",
        effect: "require_approval",
        matchKind: "site",
        matchValue: "example.com",
        createdAt: stamp,
      },
    ],
  };
  writes = [];
  decisions = [];
  oauthBegins = [];
  oauthCompletes = [];
  oauthClientUpdates = [];
  oauthMode = "not_requested";
  oauthOutcome = "success";
  server = seedServer();
  failNext = { rule: false, mode: false, mcp: false };
  sequence = 0;
}
resetApprovalsFixture();

function bad(res, message) {
  rpcError(res, 400, "BAD_REQUEST", message);
  return true;
}

function ok(res, value) {
  json(res, 200, value);
  return true;
}

function validScope(input) {
  return input.scope === "account" || input.scope === "space";
}

function validRuleInput(input) {
  return (
    validScope(input) &&
    EFFECTS.includes(input.effect) &&
    MATCH_KINDS.includes(input.matchKind) &&
    typeof input.matchValue === "string" &&
    input.matchValue.trim().length > 0
  );
}

function validSpaceHeader(req) {
  const value = req.headers["x-rakazo-space-id"];
  return value === undefined || (typeof value === "string" && value.length > 0);
}

function validOauthBegin(input) {
  if (
    typeof input.serverId !== "string" ||
    !input.serverId ||
    input.client !== "mobile" ||
    (input.botId !== undefined && (typeof input.botId !== "string" || !input.botId))
  )
    return false;
  if (input.expectedEndpoint !== undefined) {
    try {
      if (new URL(input.expectedEndpoint).href !== new URL(server.endpoint).href) return false;
    } catch {
      return false;
    }
  }
  if (input.card !== undefined) {
    const card = input.card;
    if (!card || typeof card !== "object" || Array.isArray(card)) return false;
    if (
      typeof card.botId !== "string" ||
      !card.botId ||
      typeof card.threadId !== "string" ||
      !card.threadId ||
      typeof card.messageId !== "string" ||
      !card.messageId ||
      (input.botId !== undefined && card.botId !== input.botId)
    )
      return false;
  }
  return true;
}

export function handleApprovalsRpc(req, res, body) {
  if (!ROUTES.includes(req.url)) return false;
  if (bearer(req) !== "fake-token") {
    rpcError(res, 401, "UNAUTHORIZED", "Session expired");
    return true;
  }
  if (!validSpaceHeader(req)) return bad(res, "invalid Space header");
  const rawInput = JSON.parse(body || "{}").json ?? {};
  const scope =
    (rawInput.scope ?? rawInput.expectedTarget?.scope) === "space" ? "space" : "account";
  const input = { ...rawInput, scope: rawInput.scope ?? rawInput.expectedTarget?.scope };
  if (
    rawInput.expectedTarget !== undefined &&
    (rawInput.expectedTarget?.scope !== scope ||
      typeof rawInput.expectedTarget?.spaceId !== "string" ||
      !rawInput.expectedTarget.spaceId)
  ) {
    return bad(res, "invalid expected approval target");
  }

  if (req.url === "/rpc/approvalRules/list") {
    if (!validScope(input)) return bad(res, "scope is required");
    return ok(res, { json: rules[scope] });
  }
  if (req.url === "/rpc/autoReview/get") {
    if (!validScope(input)) return bad(res, "scope is required");
    return ok(res, { json: settings[scope] });
  }
  if (req.url === "/rpc/autoReview/set") {
    if (!validScope(input) || !MODES.includes(input.mode))
      return bad(res, "invalid auto review mode");
    if (failNext.mode) {
      failNext.mode = false;
      rpcError(res, 500, "INTERNAL_SERVER_ERROR", "Approval mode failed");
      return true;
    }
    settings[scope] = { ...settings[scope], mode: input.mode, awayMode: input.awayMode };
    writes.push({
      kind: "mode",
      scope,
      mode: input.mode,
      space: req.headers["x-rakazo-space-id"] ?? "",
    });
    return ok(res, { json: settings[scope] });
  }
  if (req.url === "/rpc/approvalRules/set") {
    if (!validRuleInput(input)) return bad(res, "invalid approval rule");
    if (failNext.rule) {
      failNext.rule = false;
      rpcError(res, 500, "INTERNAL_SERVER_ERROR", "Approval rule failed");
      return true;
    }
    const matchValue = input.matchValue.trim();
    const existing = rules[scope].find(
      (rule) =>
        rule.matchKind === input.matchKind &&
        rule.matchValue.toLowerCase() === matchValue.toLowerCase(),
    );
    const saved = {
      id: existing?.id ?? `rule-${++sequence}`,
      effect: input.effect,
      matchKind: input.matchKind,
      matchValue,
      createdAt: existing?.createdAt ?? stamp,
    };
    rules[scope] = [...rules[scope].filter((rule) => rule.id !== saved.id), saved];
    writes.push({ kind: "set", scope, rule: saved, space: req.headers["x-rakazo-space-id"] ?? "" });
    return ok(res, { json: saved });
  }
  if (req.url === "/rpc/approvalRules/remove") {
    if (!validScope(input) || typeof input.id !== "string" || !input.id)
      return bad(res, "invalid rule id");
    if (failNext.rule) {
      failNext.rule = false;
      rpcError(res, 500, "INTERNAL_SERVER_ERROR", "Approval rule failed");
      return true;
    }
    rules[scope] = rules[scope].filter((rule) => rule.id !== input.id);
    writes.push({
      kind: "remove",
      scope,
      id: input.id,
      space: req.headers["x-rakazo-space-id"] ?? "",
    });
    return ok(res, { json: { ok: true } });
  }

  if (req.url.startsWith("/rpc/mcp/assignments/")) {
    if (
      typeof input.botId !== "string" ||
      !input.botId ||
      typeof input.serverId !== "string" ||
      !input.serverId ||
      (input.threadId !== undefined && typeof input.threadId !== "string") ||
      (input.messageId !== undefined && typeof input.messageId !== "string")
    ) {
      return bad(res, "invalid MCP assignment decision");
    }
    if (failNext.mcp) {
      failNext.mcp = false;
      rpcError(res, 500, "INTERNAL_SERVER_ERROR", "MCP approval failed");
      return true;
    }
    const action = req.url.endsWith("/approve") ? "approve" : "dismiss";
    decisions.push({ action, ...input });
    if (action === "dismiss") return ok(res, { json: { ok: true } });
    return ok(res, {
      json: {
        id: `assignment-${decisions.length}`,
        botId: input.botId,
        serverId: input.serverId,
        allowAllTools: true,
        allowedTools: [],
        createdAt: stamp,
        updatedAt: stamp,
      },
    });
  }
  if (req.url === "/rpc/mcp/servers/list") {
    return ok(res, {
      json: [
        { ...server, manageable: oauthMode !== "client_required_readonly" },
        ...listIntegrationMcpServers(),
      ],
    });
  }
  if (req.url === "/rpc/mcp/servers/update") {
    const config = input.config;
    const client = config?.oauthClient;
    if (
      input.id !== server.id ||
      input.expectedRevision !== server.revision ||
      !config ||
      typeof config !== "object" ||
      config.endpoint !== server.endpoint ||
      !client ||
      typeof client.clientId !== "string" ||
      !client.clientId.trim() ||
      (client.clientSecret !== undefined && typeof client.clientSecret !== "string") ||
      (client.scope !== undefined && typeof client.scope !== "string") ||
      (client.authorizationParams !== undefined &&
        typeof client.authorizationParams !== "string") ||
      oauthMode === "client_required_readonly"
    )
      return bad(res, "invalid OAuth client update");
    oauthClientUpdates.push(input);
    server = {
      ...server,
      ...config,
      oauthClientId: client.clientId.trim(),
      revision: server.revision + 1,
      updatedAt: stamp,
      health: { ...server.health, status: "unknown", message: null, code: null },
    };
    oauthMode = "required";
    return ok(res, { json: server });
  }
  if (req.url === "/rpc/mcp/oauth/begin") {
    if (input.serverId !== server.id) return false;
    if (!validOauthBegin(input)) return bad(res, "invalid OAuth begin");
    oauthBegins.push(input);
    if (oauthMode === "client_required" || oauthMode === "client_required_readonly") {
      rpcError(res, 400, "MCP_OAUTH_CLIENT_REQUIRED", "Register an OAuth client");
      return true;
    }
    if (oauthMode === "required") {
      const sessionId = `session-${++sequence}`;
      const host = req.headers.host ?? "127.0.0.1:8787";
      return ok(res, {
        json: {
          status: "authorization_required",
          sessionId,
          authorizationUrl: `http://${host}/fake-mcp-oauth?session=${encodeURIComponent(sessionId)}`,
        },
      });
    }
    return ok(res, { json: { status: "authorization_not_requested" } });
  }
  if (req.url === "/rpc/mcp/oauth/complete") {
    if (
      typeof input.sessionId !== "string" ||
      !input.sessionId ||
      typeof input.code !== "string" ||
      !input.code ||
      typeof input.state !== "string" ||
      input.state !== input.sessionId
    )
      return bad(res, "invalid OAuth completion");
    oauthCompletes.push(input);
    return ok(res, { json: { ok: true } });
  }
  return false;
}

export function currentApprovalRules(scope = "account") {
  return rules[scope];
}

export function handleApprovalsControl(req, res, body) {
  if (req.url === "/__approvalControl") {
    const input = body ? JSON.parse(body) : {};
    if (typeof input.failNextRule === "boolean") failNext.rule = input.failNextRule;
    if (typeof input.failNextMode === "boolean") failNext.mode = input.failNextMode;
    if (typeof input.failNextMcp === "boolean") failNext.mcp = input.failNextMcp;
    if (
      ["not_requested", "required", "client_required", "client_required_readonly"].includes(
        input.oauthMode,
      )
    ) {
      oauthMode = input.oauthMode;
    }
    if (["success", "denied", "bad_state"].includes(input.oauthOutcome)) {
      oauthOutcome = input.oauthOutcome;
    }
    if (typeof input.checkerAvailable === "boolean") {
      settings.account.checkerAvailable = input.checkerAvailable;
      settings.space.checkerAvailable = input.checkerAvailable;
    }
    if (MODES.includes(input.accountMode)) settings.account.mode = input.accountMode;
    if (MODES.includes(input.spaceMode)) settings.space.mode = input.spaceMode;
    json(res, 200, { ok: true });
    return true;
  }
  if (req.url === "/__approvalState") {
    json(res, 200, {
      settings,
      rules,
      writes,
      decisions,
      oauthBegins,
      oauthCompletes,
      oauthClientUpdates,
      oauthMode,
      oauthOutcome,
      server,
    });
    return true;
  }
  return false;
}

/** A local authorization page whose redirect exercises the same ArkWeb interception as a provider. */
export function handleApprovalsPage(req, res) {
  if (!req.url?.startsWith("/fake-mcp-oauth")) return false;
  const parsed = new URL(req.url, "http://fixture.local");
  const session = parsed.searchParams.get("session") ?? "";
  const state = oauthOutcome === "bad_state" ? "wrong-state" : session;
  const target =
    oauthOutcome === "denied"
      ? `rakazo://mcp-oauth?error=access_denied&state=${encodeURIComponent(state)}`
      : `rakazo://mcp-oauth?code=fake-code&state=${encodeURIComponent(state)}`;
  res.writeHead(200, { "content-type": "text/html; charset=utf-8" });
  res.end(
    `<!doctype html><meta name="viewport" content="width=device-width"><title>OAuth fixture</title><p>Authorizing…</p><script>location.replace(${JSON.stringify(target)})</script>`,
  );
  return true;
}
