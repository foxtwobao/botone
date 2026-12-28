// Offline /api/model-account fixture. The default is the ordinary non-hosted deployment.
// Authorization pages and every account/model identifier are fake and safe for the public repo.
import { bearer, json } from "../fixture-http.mjs";
import {
  applyModelAccountFixtureLimits,
  MODEL_ACCOUNT_CREDENTIAL_ID,
  resetModelsFixture,
  syncModelAccountCredential,
} from "../model-fixture.mjs";

let me = null;
let writes = [];
let state;
let holdNextSettings = false;
let heldSettings = null;
const settingsWaiters = [];
let holdNextRecover = false;
let heldRecover = null;
const recoverWaiters = [];
let holdNextConfig = false;
let heldConfig = null;
const configWaiters = [];
const defaults = () => ({
  enabled: false,
  modelAccountOnly: false,
  connected: false,
  linked: true,
  recovery: null,
  apiProtocol: "chat-completions",
  balance: { amount: "12.50", unit: "USD" },
  navigation: true,
  directConnect: false,
  recoverSucceeds: true,
  failNext: {},
  modelRefreshes: 0,
  configReads: 0,
});

export function resetModelAccountFixture(currentMe) {
  if (heldSettings) errorResponse(heldSettings, "unavailable");
  if (heldRecover) errorResponse(heldRecover, "unavailable");
  if (heldConfig) errorResponse(heldConfig, "unavailable");
  heldSettings = null;
  heldRecover = null;
  heldConfig = null;
  holdNextSettings = false;
  holdNextRecover = false;
  holdNextConfig = false;
  me = currentMe;
  state = defaults();
  writes = [];
  syncModelAccountCredential(me, false);
}

function sync() {
  syncModelAccountCredential(me, state.connected, state.apiProtocol);
}

/** Used by both the HTTP control route and the protocol differential test. */
export function configureModelAccountFixture(input = {}) {
  if (input.action === "restoreOrdinary") {
    resetModelsFixture(me);
    resetModelAccountFixture(me);
    return state;
  }
  if (input.action === "completeLink") state.linked = true;
  if (typeof input.holdNextSettings === "boolean") holdNextSettings = input.holdNextSettings;
  if (typeof input.holdNextRecover === "boolean") holdNextRecover = input.holdNextRecover;
  if (typeof input.holdNextConfig === "boolean") holdNextConfig = input.holdNextConfig;
  for (const field of [
    "enabled",
    "modelAccountOnly",
    "linked",
    "navigation",
    "directConnect",
    "recoverSucceeds",
  ]) {
    if (typeof input[field] === "boolean") state[field] = input[field];
  }
  if (typeof input.connected === "boolean") state.connected = input.connected;
  if (["chat-completions", "responses"].includes(input.apiProtocol)) {
    state.apiProtocol = input.apiProtocol;
  }
  if (
    input.recovery === null ||
    [
      "authorization_required",
      "authorization_pending",
      "authorization_unknown",
      "revocation_unknown",
    ].includes(input.recovery)
  ) {
    state.recovery = input.recovery;
  }
  if (input.balance && typeof input.balance === "object") {
    state.balance = { amount: String(input.balance.amount), unit: String(input.balance.unit) };
  }
  if (input.failNext && typeof input.failNext === "object") {
    state.failNext = { ...input.failNext };
  }
  if (input.action === "completeAuthorization") {
    state.enabled = true;
    state.connected = true;
    state.linked = true;
    state.recovery = null;
  }
  if (!state.connected) state.apiProtocol = input.apiProtocol ?? state.apiProtocol;
  sync();
  return state;
}

function errorResponse(res, code) {
  const status =
    code === "login_required"
      ? 401
      : code === "forbidden" || code === "authorization_required" || code === "link_required"
        ? 403
        : code === "disabled"
          ? 404
          : 503;
  json(res, status, { error: code }, { "cache-control": "no-store" });
}

function authorized(req, res, operation) {
  if (bearer(req) !== "fake-token") {
    errorResponse(res, "login_required");
    return false;
  }
  if (req.method === "POST" && req.headers.origin !== "rakazo://") {
    errorResponse(res, "forbidden");
    return false;
  }
  if (!state.enabled) {
    errorResponse(res, "disabled");
    return false;
  }
  const injected = state.failNext[operation];
  if (injected) {
    delete state.failNext[operation];
    errorResponse(res, injected);
    return false;
  }
  return true;
}

function requireConnected(res) {
  if (state.connected) return true;
  errorResponse(res, "authorization_required");
  return false;
}

function sendConfig(res) {
  const config = state.enabled
    ? {
        enabled: true,
        serviceName: "Fake Models",
        ...(state.modelAccountOnly ? { modelAccountOnly: true } : {}),
        ...(state.navigation
          ? {
              navigation: {
                cookieName: "fake-channel",
                defaults: {
                  homeUrl: "https://example.com/models",
                  rechargeUrl: "https://example.com/recharge",
                },
                channels: [],
                productHosts: [],
              },
            }
          : {}),
      }
    : {
        enabled: false,
        ...(state.modelAccountOnly ? { modelAccountOnly: true } : {}),
      };
  json(res, 200, config, { "cache-control": "no-store" });
}

/** The exact HTTP surface consumed by core's createModelAccountClient. */
export function handleModelAccountHttp(req, res, body = "") {
  if (!req.url.startsWith("/api/model-account/")) return false;
  const operation = req.url.slice("/api/model-account/".length).split("?")[0];
  if (operation === "config" && req.method === "GET") {
    state.configReads += 1;
    if (state.failNext.config) {
      const code = state.failNext.config;
      delete state.failNext.config;
      errorResponse(res, code);
      return true;
    }
    if (holdNextConfig) {
      holdNextConfig = false;
      heldConfig = res;
      for (const waiter of configWaiters.splice(0)) json(waiter, 200, { held: true });
      return true;
    }
    sendConfig(res);
    return true;
  }
  if (!authorized(req, res, operation)) return true;
  writes.push({
    method: req.method,
    operation,
    body: body ? JSON.parse(body) : null,
    origin: req.headers.origin ?? "",
    space: req.headers["x-rakazo-space-id"] ?? "",
    authenticated: true,
  });
  if (operation === "status" && req.method === "GET") {
    json(
      res,
      200,
      {
        enabled: true,
        connected: state.connected,
        ...(state.connected ? { credentialId: MODEL_ACCOUNT_CREDENTIAL_ID } : {}),
        linked: state.linked,
        ...(state.connected ? { apiProtocol: state.apiProtocol } : {}),
        ...(state.recovery ? { recovery: state.recovery } : {}),
      },
      { "cache-control": "no-store" },
    );
    return true;
  }
  if (operation === "balance" && req.method === "GET") {
    if (!requireConnected(res)) return true;
    json(res, 200, state.balance);
    return true;
  }
  if (operation === "connect" && req.method === "POST") {
    if (!state.linked) {
      errorResponse(res, "link_required");
      return true;
    }
    if (state.connected || state.directConnect) {
      state.connected = true;
      state.recovery = null;
      sync();
      json(res, 200, { connected: true });
      return true;
    }
    state.recovery = "authorization_pending";
    const host = req.headers.host ?? "127.0.0.1:8787";
    json(res, 200, {
      connected: false,
      url: `http://${host}/__modelAccountAuthorize`,
    });
    return true;
  }
  if (operation === "recover" && req.method === "POST") {
    if (holdNextRecover) {
      holdNextRecover = false;
      heldRecover = res;
      for (const waiter of recoverWaiters.splice(0)) json(waiter, 200, { held: true });
      return true;
    }
    if (state.recovery !== "authorization_unknown") {
      json(res, 200, { connected: state.connected });
      return true;
    }
    if (!state.recoverSucceeds) {
      errorResponse(res, "authorization_required");
      return true;
    }
    state.connected = true;
    state.recovery = null;
    sync();
    json(res, 200, { connected: true });
    return true;
  }
  if (operation === "models" && req.method === "POST") {
    if (!requireConnected(res)) return true;
    state.modelRefreshes += 1;
    sync();
    json(res, 200, { connected: true });
    return true;
  }
  if (operation === "settings" && req.method === "POST") {
    if (!requireConnected(res)) return true;
    if (holdNextSettings) {
      holdNextSettings = false;
      heldSettings = res;
      for (const waiter of settingsWaiters.splice(0)) json(waiter, 200, { held: true });
      return true;
    }
    const input = JSON.parse(body || "{}");
    if (["chat-completions", "responses"].includes(input.apiProtocol)) {
      state.apiProtocol = input.apiProtocol;
      sync();
      json(res, 200, { apiProtocol: state.apiProtocol });
      return true;
    }
    if (
      input.credentialId === MODEL_ACCOUNT_CREDENTIAL_ID &&
      typeof input.modelId === "string" &&
      input.limits &&
      applyModelAccountFixtureLimits(input.credentialId, input.modelId, input.limits)
    ) {
      json(res, 200, { ok: true });
      return true;
    }
    json(res, 400, { error: "invalid_request" });
    return true;
  }
  if (operation === "revoke" && req.method === "POST") {
    state.connected = false;
    state.recovery = null;
    sync();
    json(res, 200, { connected: false });
    return true;
  }
  json(res, 404, { error: "unavailable" });
  return true;
}

export function handleModelAccountControl(req, res, body = "") {
  if (req.url === "/api/auth/link-social" && req.method === "POST") {
    const input = body ? JSON.parse(body) : {};
    if (bearer(req) !== "fake-token") {
      errorResponse(res, "login_required");
      return true;
    }
    writes.push({
      method: req.method,
      operation: "link-social",
      body: input,
      origin: req.headers.origin ?? "",
      space: req.headers["x-rakazo-space-id"] ?? "",
      authenticated: true,
    });
    if (
      req.headers.origin !== "rakazo://" ||
      req.headers["x-skip-oauth-proxy"] !== "true" ||
      input.provider !== "oidc" ||
      input.callbackURL !== "rakazo://account" ||
      input.errorCallbackURL !== "rakazo://account" ||
      input.disableRedirect !== true
    ) {
      json(res, 400, { error: "invalid_request" });
      return true;
    }
    json(
      res,
      200,
      { url: "https://id.example.com/authorize?state=abc&client_id=fake" },
      { "set-cookie": "__Secure-better-auth.oauth_state=abc%3Adef; Path=/; HttpOnly" },
    );
    return true;
  }
  if (req.url === "/__modelAccount") {
    const input = body ? JSON.parse(body) : {};
    configureModelAccountFixture(input);
    json(res, 200, { ok: true });
    return true;
  }
  if (req.url === "/__modelAccountWaitForConfig") {
    if (heldConfig) json(res, 200, { held: true });
    else configWaiters.push(res);
    return true;
  }
  if (req.url === "/__modelAccountReleaseConfig") {
    if (!heldConfig) {
      json(res, 409, { ok: false });
      return true;
    }
    const pending = heldConfig;
    heldConfig = null;
    sendConfig(pending);
    json(res, 200, { ok: true });
    return true;
  }
  if (req.url === "/__modelAccountWaitForSettings") {
    if (heldSettings) json(res, 200, { held: true });
    else settingsWaiters.push(res);
    return true;
  }
  if (req.url === "/__modelAccountWaitForRecover") {
    if (heldRecover) json(res, 200, { held: true });
    else recoverWaiters.push(res);
    return true;
  }
  if (req.url === "/__modelAccountReleaseRecover") {
    if (!heldRecover) {
      json(res, 409, { ok: false });
      return true;
    }
    const pending = heldRecover;
    heldRecover = null;
    json(pending, 200, { connected: true });
    json(res, 200, { ok: true });
    return true;
  }
  if (req.url === "/__modelAccountReleaseSettings") {
    if (!heldSettings) {
      json(res, 409, { ok: false });
      return true;
    }
    const pending = heldSettings;
    heldSettings = null;
    json(pending, 200, { ok: true });
    json(res, 200, { ok: true });
    return true;
  }
  if (req.url === "/__modelAccountState") {
    json(res, 200, { state, writes, settingsHeld: Boolean(heldSettings) });
    return true;
  }
  if (req.url === "/__modelAccountAuthorize" && req.method === "GET") {
    res.writeHead(200, { "content-type": "text/html; charset=utf-8" });
    res.end(
      '<!doctype html><html><body><h1>Fake model authorization</h1><a href="/__modelAccountComplete">Complete fake authorization</a></body></html>',
    );
    return true;
  }
  if (req.url === "/__modelAccountComplete" && req.method === "GET") {
    configureModelAccountFixture({ action: "completeAuthorization" });
    res.writeHead(302, { location: "rakazo://model-authorization" });
    res.end();
    return true;
  }
  return false;
}
