// Offline approval-rule, auto-review and MCP-assignment RPCs. Inputs are deliberately strict so a
// native client cannot pass tests with a misspelled scope, effect or decision field.
import { bearer, json, rpcError } from "../fixture-http.mjs";

const EFFECTS = ["always_allow", "require_approval", "deny"];
const MATCH_KINDS = ["tool", "connector", "site", "connection_tool"];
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
let failNext;
let sequence;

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

export function handleApprovalsRpc(req, res, body) {
  if (!ROUTES.includes(req.url)) return false;
  if (bearer(req) !== "fake-token") {
    rpcError(res, 401, "UNAUTHORIZED", "Session expired");
    return true;
  }
  const input = JSON.parse(body || "{}").json ?? {};
  const scope = input.scope === "space" ? "space" : "account";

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
    settings[scope] = { ...settings[scope], mode: input.mode };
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
  if (req.url === "/rpc/mcp/oauth/begin") {
    if (
      typeof input.serverId !== "string" ||
      !input.serverId ||
      input.client !== "mobile" ||
      (input.botId !== undefined && typeof input.botId !== "string")
    )
      return bad(res, "invalid OAuth begin");
    oauthBegins.push(input);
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

export function handleApprovalsControl(req, res, body) {
  if (req.url === "/__approvalControl") {
    const input = body ? JSON.parse(body) : {};
    if (typeof input.failNextRule === "boolean") failNext.rule = input.failNextRule;
    if (typeof input.failNextMode === "boolean") failNext.mode = input.failNextMode;
    if (typeof input.failNextMcp === "boolean") failNext.mcp = input.failNextMcp;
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
    json(res, 200, { settings, rules, writes, decisions, oauthBegins, oauthCompletes });
    return true;
  }
  return false;
}
