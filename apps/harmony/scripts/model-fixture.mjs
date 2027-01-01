// Offline model, bot-model and policy RPCs. Every provider, credential, key and OAuth code is fake.
// Secret values are never retained in the inspectable fixture state.
import { outputJson, requestInput } from "./bots/fixture-contract.mjs";
import { bearer, json, rpcError } from "./fixture-http.mjs";

const SPACE = "space-fake";
const THINKING_LEVELS = ["off", "minimal", "low", "medium", "high", "xhigh", "max"];
const own = (value, key) => Object.hasOwn(value, key);

function seedCatalog() {
  return [
    {
      provider: "fake-provider",
      id: "fake-model",
      label: "Fake Fast Model",
      providerName: "Fake Maker",
      recommended: true,
      auth: "api-key",
      billing: "credits",
      thinkingLevels: ["low", "medium", "high"],
    },
    {
      provider: "fake-provider",
      id: "fake-slow",
      label: "Fake Slow Model",
      providerName: "Fake Maker",
      auth: "api-key",
      billing: "credits",
      thinkingLevels: ["low", "medium", "high"],
    },
    {
      provider: "fake-both",
      id: "fake-both-model",
      label: "Fake Both Model",
      providerName: "Fake Both",
      auth: "both",
      billing: "credits",
    },
    {
      provider: "fake-oauth",
      id: "fake-oauth-model",
      label: "Fake Sign-in Model",
      providerName: "Fake Sign-in",
      subscriptionName: "Fake Subscription",
      oauthLabel: "Sign in with Fake",
      signIn: "fake",
      auth: "oauth",
      billing: "subscription",
    },
    {
      provider: "fake-cli",
      id: "fake-cli-model",
      label: "Fake CLI Model",
      providerName: "Fake CLI",
      auth: "cli",
      cliSetup: { signInCommand: "fake-cli login" },
    },
    {
      provider: "openai-compatible",
      id: "compatible-model",
      label: "Custom model",
      providerName: "OpenAI-compatible",
      placeholder: true,
      billing: "free",
    },
  ];
}

function seedRoles() {
  return {
    main: { primary: null, backups: [], seesImages: true },
    approval: { primary: null, backups: [] },
    computer: { primary: null, backups: [] },
  };
}

let catalog = seedCatalog();
let credentials = [];
let connects = [];
let connectionCount = 0;
let roles = seedRoles();
let media = { image: null, video: null };
const organizationSelectedIds = new Map();
let sharedModelCount = 0;
const sharedModels = new Map();
let modelLocked = false;
let overrides = [];
let settingsWrites = [];
let failNextModelSettings = false;
let roleWrites = [];
let failNextRole = false;
let activeRoleWrites = 0;
let maxActiveRoleWrites = 0;
let botUpdates = [];
let oauthAttempts = new Map();
let oauthEvents = [];
let oauthCount = 0;
let oauthMode = "device-code";

export function resetModelsFixture(me) {
  sharedModelCount = 0;
  organizationSelectedIds.clear();
  catalog = seedCatalog();
  credentials = [];
  connects = [];
  connectionCount = 0;
  roles = seedRoles();
  media = { image: null, video: null };
  sharedModels.clear();
  modelLocked = false;
  overrides = [];
  settingsWrites = [];
  failNextModelSettings = false;
  roleWrites = [];
  failNextRole = false;
  activeRoleWrites = 0;
  maxActiveRoleWrites = 0;
  botUpdates = [];
  oauthAttempts = new Map();
  oauthEvents = [];
  oauthCount = 0;
  oauthMode = "device-code";
  me.needsModel = false;
  me.defaultProvider = "fake-provider";
  me.defaultModel = "fake-model";
  delete me.defaultCredentialId;
  delete me.starterCredits;
  delete me.classicModelPicker;
}

const CREDENTIAL_FIELDS = [
  "preserveModelOrder",
  "preferenceRank",
  "preferenceModelId",
  "displayOnlyModelId",
  "contextWindow",
  "maxTokens",
  "maxImagesPerPrompt",
  "headerNames",
  "endpointName",
  "apiProtocol",
  "accountId",
  "gatewayId",
  "projectId",
  "region",
  "zeroDataRetention",
  "reasoning",
  "thinkingLevel",
  "enabledModelIds",
  "modelLabels",
  "originalModelNames",
  "visionModelIds",
  "defaultReasoningModelIds",
  "modelSettings",
  "modelDefaults",
  "modelThinkingLevels",
  "authKind",
  "reconnectRequired",
  "signInExpiresAt",
];

/** The saved connection wire shape. It cannot contain an API key or custom-header values. */
function credentialWire(entry) {
  const wire = {
    id: entry.id,
    provider: entry.provider,
    label: entry.label,
    hasKey: entry.hasKey,
    isDefault: entry.isDefault === true,
  };
  if (entry.modelId) wire.modelId = entry.modelId;
  if (entry.baseUrl) wire.baseUrl = entry.baseUrl;
  for (const field of CREDENTIAL_FIELDS) {
    if (entry[field] !== undefined) wire[field] = entry[field];
  }
  return wire;
}

function safeConnectRecord(input, key) {
  const record = { ...input, credentialIdWasNull: input.credentialId === null };
  delete record.apiKey;
  delete record.headers;
  record.apiKeyReceived = key.length > 0;
  if (input.headers && typeof input.headers === "object") {
    record.headerNames = Object.keys(input.headers);
    record.headerValuesReceived = Object.values(input.headers).every(
      (value) => typeof value === "string" && value.length > 0,
    );
  }
  return record;
}

function setMainChoice(entry, makeDefault, me) {
  if (!makeDefault) return;
  me.defaultProvider = entry.provider;
  me.defaultModel = entry.modelId;
  me.defaultCredentialId = entry.id;
  me.needsModel = false;
  roles.main.primary = {
    provider: entry.provider,
    modelId: entry.modelId,
    credentialId: entry.id,
  };
}

function mediaOptions() {
  const options = [];
  for (const credential of credentials) {
    const ids = credential.enabledModelIds?.length
      ? credential.enabledModelIds
      : credential.modelId
        ? [credential.modelId]
        : [];
    for (const modelId of ids) {
      if (modelId === credential.displayOnlyModelId) continue;
      const entry = catalog.find(
        (row) => row.provider === credential.provider && row.id === modelId,
      );
      const label = credential.modelLabels?.[modelId] ?? entry?.label ?? modelId;
      options.push({
        credentialId: credential.id,
        modelId,
        label,
        provider: credential.provider,
        connectionLabel: credential.label,
      });
    }
  }
  return options;
}

function mediaWire() {
  const options = mediaOptions();
  const selected = (role) => {
    const value = media[role];
    return value &&
      options.some(
        (option) => option.credentialId === value.credentialId && option.modelId === value.modelId,
      )
      ? value
      : null;
  };
  return {
    image: { options, selected: selected("image"), usesMainModel: true },
    video: { options, selected: selected("video"), usesMainModel: false },
  };
}

// Organization settings writes shared keys in the default Space. The picker reads the same rows.
export function sharedModelConnections(spaceId = SPACE) {
  if (!sharedModels.has(spaceId)) sharedModels.set(spaceId, []);
  return sharedModels.get(spaceId);
}

export function nextSharedModelId() {
  let id;
  do {
    id = `org-model-${++sharedModelCount}`;
  } while ([...sharedModels.values()].some((rows) => rows.some((row) => row.id === id)));
  return id;
}

export function forgetSharedSelection(spaceId, id = organizationSelectedIds.get(spaceId)) {
  if (organizationSelectedIds.get(spaceId) === id) organizationSelectedIds.delete(spaceId);
}

function organizationWire(spaceId = SPACE) {
  const connections = sharedModelConnections(spaceId);
  const selectedId = organizationSelectedIds.get(spaceId) ?? null;
  return { connections, selectedId, canManage: true };
}

function finishRoleWrite(res, role, input) {
  if (failNextRole) {
    failNextRole = false;
    rpcError(res, 500, "INTERNAL", "Fake role save failed");
    return;
  }
  if (own(input, "primary")) roles[role].primary = input.primary;
  if (own(input, "backups")) roles[role].backups = input.backups;
  json(res, 200, { json: roles[role] });
}

function handleOAuth(req, res, input, me) {
  if (req.url === "/rpc/models/beginOAuth") {
    oauthCount += 1;
    const loginId = `fake-login-${oauthCount}`;
    oauthAttempts.set(loginId, { ...input, loginId, ready: false, cancelled: false });
    oauthEvents.push({ type: "begin", loginId, surface: input.surface });
    json(res, 200, {
      json: {
        loginId,
        provider: input.provider,
        verificationUri: "https://example.com/fake-sign-in",
        expiresInSeconds: 60,
        mode: oauthMode,
        ...(oauthMode === "device-code" ? { userCode: "FAKE-CODE" } : {}),
      },
    });
    return true;
  }
  const attempt = oauthAttempts.get(input.loginId);
  if (!attempt) {
    rpcError(res, 404, "NOT_FOUND", "Sign-in attempt not found");
    return true;
  }
  if (req.url === "/rpc/models/submitOAuthCode") {
    if (input.code !== "fake-code") {
      rpcError(res, 400, "BAD_REQUEST", "The fake code is fake-code");
      return true;
    }
    attempt.ready = true;
    oauthEvents.push({ type: "code", loginId: attempt.loginId });
    json(res, 200, { json: { ok: true } });
    return true;
  }
  if (req.url === "/rpc/models/completeOAuth") {
    json(res, 200, {
      json: attempt.cancelled
        ? { status: "error", error: "Sign-in was cancelled" }
        : attempt.ready
          ? { status: "ready" }
          : { status: "pending" },
    });
    return true;
  }
  if (req.url === "/rpc/models/cancelOAuth") {
    attempt.cancelled = true;
    oauthEvents.push({ type: "cancel", loginId: attempt.loginId, reason: input.reason });
    json(res, 200, { json: { ok: true } });
    return true;
  }
  if (req.url === "/rpc/models/finishOAuth") {
    if (!attempt.ready || attempt.cancelled) {
      rpcError(res, 400, "BAD_REQUEST", "Sign-in is not ready");
      return true;
    }
    connectionCount += 1;
    const entry = {
      id: attempt.credentialId ?? `oauth-cred-${connectionCount}`,
      provider: attempt.provider,
      label: attempt.label || "Fake Subscription",
      hasKey: false,
      modelId: attempt.modelId,
      enabledModelIds: [attempt.modelId],
      thinkingLevel: attempt.thinkingLevel,
      authKind: "oauth",
    };
    const existing = credentials.findIndex((credential) => credential.id === entry.id);
    if (existing >= 0) credentials[existing] = { ...credentials[existing], ...entry };
    else credentials.push(entry);
    setMainChoice(entry, attempt.makeDefault !== false, me);
    oauthEvents.push({ type: "finish", loginId: attempt.loginId, credentialId: entry.id });
    json(res, 200, { json: credentialWire(entry) });
    return true;
  }
  return false;
}

function handleBotModelRpc(req, res, input, bots) {
  if (typeof input.botId !== "string" || !input.botId.trim()) {
    rpcError(res, 400, "BAD_REQUEST", "Bot id is required");
    return true;
  }
  const bot = bots.find((entry) => entry.id === input.botId);
  if (!bot) {
    rpcError(res, 404, "NOT_FOUND", "Bot not found");
    return true;
  }
  if (req.url === "/rpc/bots/get") {
    json(res, 200, { json: bot });
    return true;
  }
  for (const field of ["modelProvider", "modelId", "modelCredentialId"]) {
    if (
      own(input, field) &&
      input[field] !== null &&
      (typeof input[field] !== "string" || !input[field].trim())
    ) {
      rpcError(res, 400, "BAD_REQUEST", `${field} must be a non-empty string or null`);
      return true;
    }
  }
  if (
    own(input, "thinkingLevel") &&
    input.thinkingLevel !== null &&
    !THINKING_LEVELS.includes(input.thinkingLevel)
  ) {
    rpcError(res, 400, "BAD_REQUEST", "Invalid thinking level");
    return true;
  }
  const hasProvider = own(input, "modelProvider");
  const hasModel = own(input, "modelId");
  if (
    hasProvider !== hasModel ||
    (hasProvider && (input.modelProvider === null) !== (input.modelId === null)) ||
    (input.modelCredentialId && !input.modelProvider)
  ) {
    rpcError(res, 400, "BAD_REQUEST", "Model provider, model id and connection must agree");
    return true;
  }
  if (
    own(input, "name") &&
    (typeof input.name !== "string" || !input.name.trim() || input.name.trim().length > 80)
  ) {
    rpcError(res, 400, "BAD_REQUEST", "Invalid bot name");
    return true;
  }
  if (
    own(input, "description") &&
    (typeof input.description !== "string" || input.description.length > 4000)
  ) {
    rpcError(res, 400, "BAD_REQUEST", "Invalid bot description");
    return true;
  }
  if (
    own(input, "instructions") &&
    (typeof input.instructions !== "string" || input.instructions.length > 20000)
  ) {
    rpcError(res, 400, "BAD_REQUEST", "Invalid bot instructions");
    return true;
  }
  if (
    own(input, "expectedInstructions") &&
    input.expectedInstructions !== (bot.instructions ?? "")
  ) {
    rpcError(res, 409, "CONFLICT", "Instructions changed. Refresh and try again.");
    return true;
  }
  if (own(input, "color") && (typeof input.color !== "string" || !input.color)) {
    rpcError(res, 400, "BAD_REQUEST", "Invalid bot avatar");
    return true;
  }
  if (
    own(input, "avatarSet") &&
    !["organic", "graphic", "matte", "birds", "rakazo"].includes(input.avatarSet)
  ) {
    rpcError(res, 400, "BAD_REQUEST", "Invalid bot avatar set");
    return true;
  }
  for (const field of [
    "notifyOnFinish",
    "autoSpeak",
    "speakInInternalMeetings",
    "speakInExternalMeetings",
    "crossSpaceCommunication",
    "dailyCheckIns",
    "fleetManagement",
  ]) {
    if (own(input, field) && typeof input[field] !== "boolean") {
      rpcError(res, 400, "BAD_REQUEST", `${field} must be a boolean`);
      return true;
    }
  }
  if (own(input, "replyMode") && !["chat", "messages"].includes(input.replyMode)) {
    rpcError(res, 400, "BAD_REQUEST", "Invalid reply mode");
    return true;
  }
  if (own(input, "conversationMode") && !["shared", "private"].includes(input.conversationMode)) {
    rpcError(res, 400, "BAD_REQUEST", "Invalid conversation mode");
    return true;
  }
  botUpdates.push({ ...input });
  if (own(input, "instructions") && input.instructions !== bot.instructions) {
    bot.instructionHistory = [
      {
        id: `instructions-${bot.id}-${Date.now()}`,
        instructions: bot.instructions ?? "",
        reason: "Before edit",
        createdAt: new Date().toISOString(),
      },
      ...(bot.instructionHistory ?? []),
    ];
  }
  for (const field of [
    "modelProvider",
    "modelId",
    "modelCredentialId",
    "thinkingLevel",
    "name",
    "description",
    "instructions",
    "color",
    "avatarSet",
    "notifyOnFinish",
    "autoSpeak",
    "speakInInternalMeetings",
    "speakInExternalMeetings",
    "crossSpaceCommunication",
    "dailyCheckIns",
    "fleetManagement",
    "replyMode",
    "conversationMode",
  ]) {
    if (own(input, field)) bot[field] = input[field];
  }
  bot.updatedAt = new Date().toISOString();
  json(res, 200, { json: bot });
  return true;
}

/** models/* plus the bot-model and policy reads consumed by the model screens. */
export const MODEL_ACCOUNT_CREDENTIAL_ID = "external-fake-account";

/** Keeps the ordinary models RPC surface consistent with the model-account HTTP fixture. */
export function syncModelAccountCredential(me, connected, apiProtocol = "chat-completions") {
  const previous = credentials.find((entry) => entry.id === MODEL_ACCOUNT_CREDENTIAL_ID);
  credentials = credentials.filter((entry) => entry.id !== MODEL_ACCOUNT_CREDENTIAL_ID);
  catalog = catalog.filter((entry) => !["managed-a", "managed-b"].includes(entry.id));
  if (!connected) {
    for (const role of Object.values(roles)) {
      if (role.primary?.credentialId === MODEL_ACCOUNT_CREDENTIAL_ID) role.primary = null;
      role.backups = role.backups.filter(
        (choice) => choice.credentialId !== MODEL_ACCOUNT_CREDENTIAL_ID,
      );
    }
    return;
  }
  const entry = {
    id: MODEL_ACCOUNT_CREDENTIAL_ID,
    provider: "openai-compatible",
    label: "Model account",
    hasKey: true,
    modelId: "managed-a",
    enabledModelIds: ["managed-a", "managed-b"],
    modelLabels: { "managed-a": "Managed Alpha", "managed-b": "Managed Beta" },
    modelThinkingLevels: {
      "managed-a": ["low", "medium", "high"],
      "managed-b": ["low", "medium", "high"],
    },
    apiProtocol,
    reasoning: true,
    isDefault: true,
  };
  if (previous?.modelSettings) entry.modelSettings = previous.modelSettings;
  credentials.push(entry);
  catalog.push(
    {
      provider: "openai-compatible",
      id: "managed-a",
      label: "Managed Alpha",
      providerName: "Fake hosted models",
      thinkingLevels: ["low", "medium", "high"],
    },
    {
      provider: "openai-compatible",
      id: "managed-b",
      label: "Managed Beta",
      providerName: "Fake hosted models",
      thinkingLevels: ["low", "medium", "high"],
    },
  );
  me.needsModel = false;
  me.defaultProvider = entry.provider;
  me.defaultModel = entry.modelId;
  me.defaultCredentialId = entry.id;
  roles.main.primary = previous
    ? roles.main.primary
    : {
        provider: entry.provider,
        modelId: entry.modelId,
        credentialId: entry.id,
      };
}

export function applyModelAccountFixtureLimits(credentialId, modelId, limits) {
  const credential = credentials.find((entry) => entry.id === credentialId);
  if (!credential?.enabledModelIds.includes(modelId)) return false;
  const previous = credential.modelSettings?.[modelId] ?? {};
  const next = { ...previous };
  delete next.contextWindow;
  delete next.maxTokens;
  if (limits.contextWindow !== undefined) next.contextWindow = limits.contextWindow;
  if (limits.maxTokens !== undefined) next.maxTokens = limits.maxTokens;
  if (limits.thinkingLevel !== undefined || limits.reasoning !== undefined) {
    delete next.reasoning;
    delete next.thinkingLevel;
    const level =
      limits.thinkingLevel !== undefined
        ? limits.thinkingLevel
        : limits.reasoning === null
          ? null
          : limits.reasoning === false
            ? "off"
            : "medium";
    if (level !== null) {
      next.reasoning = level !== "off";
      if (level !== "off") next.thinkingLevel = level;
    }
  }
  credential.modelSettings ??= {};
  if (Object.keys(next).length) credential.modelSettings[modelId] = next;
  else delete credential.modelSettings[modelId];
  return true;
}

export function handleModelsRpc(req, res, body, me, bots = []) {
  const botRoute = req.url === "/rpc/bots/get" || req.url === "/rpc/bots/update";
  const policyRoute =
    req.url === "/rpc/spacePolicy/get" || req.url === "/rpc/spaceSettings/overrides";
  if (!req.url.startsWith("/rpc/models/") && !botRoute && !policyRoute) return false;
  if (bearer(req) !== "fake-token") {
    rpcError(res, 401, "UNAUTHORIZED", "Session expired");
    return true;
  }
  const checked =
    req.url === "/rpc/models/list" ||
    req.url === "/rpc/models/organizationConnections/available" ||
    req.url === "/rpc/models/organizationConnections/select";
  const input = checked
    ? requestInput(res, req.url.slice(5).replaceAll("/", "."), body)
    : (JSON.parse(body || "{}").json ?? {});
  if (!input) return true;
  if (botRoute) return handleBotModelRpc(req, res, input, bots);
  if (req.url === "/rpc/spacePolicy/get") {
    json(res, 200, {
      json: {
        model: modelLocked ? { provider: "fake-provider", modelId: "fake-model" } : null,
        canEdit: true,
        membersCreateBots: true,
        allowedTools: null,
      },
    });
    return true;
  }
  if (req.url === "/rpc/spaceSettings/overrides") {
    json(res, 200, { json: overrides });
    return true;
  }
  if (req.url.startsWith("/rpc/models/") && req.url.includes("OAuth")) {
    return handleOAuth(req, res, input, me);
  }
  if (req.url === "/rpc/models/list") {
    // Older scripted catalogs omit billing or use fixture-only names for sign-in and API keys.
    const entries = catalog.map((entry) => ({
      billing: "free",
      ...entry,
      ...(entry.signIn === "fake" ? { signIn: oauthMode } : {}),
      ...(entry.auth === "key" ? { auth: "api-key" } : {}),
    }));
    outputJson(res, "models.list", entries);
    return true;
  }
  if (req.url === "/rpc/models/forRole") {
    json(res, 200, { json: catalog });
    return true;
  }
  if (req.url === "/rpc/models/credentials") {
    json(res, 200, { json: credentials.map(credentialWire) });
    return true;
  }
  if (req.url === "/rpc/models/role") {
    if (typeof input.role !== "string" || !own(roles, input.role)) {
      rpcError(res, 400, "BAD_REQUEST", "Unknown model role");
      return true;
    }
    json(res, 200, { json: roles[input.role] });
    return true;
  }
  if (req.url === "/rpc/models/setRole") {
    if (typeof input.role !== "string" || !own(roles, input.role)) {
      rpcError(res, 400, "BAD_REQUEST", "Unknown model role");
      return true;
    }
    const role = input.role;
    roleWrites.push({ role, input: { ...input } });
    activeRoleWrites += 1;
    maxActiveRoleWrites = Math.max(maxActiveRoleWrites, activeRoleWrites);
    setTimeout(() => {
      activeRoleWrites -= 1;
      finishRoleWrite(res, role, input);
    }, 20);
    return true;
  }
  if (req.url === "/rpc/models/media") {
    json(res, 200, { json: mediaWire() });
    return true;
  }
  if (req.url === "/rpc/models/setMedia") {
    media[input.role] =
      input.credentialId === null
        ? null
        : { credentialId: input.credentialId, modelId: input.modelId };
    json(res, 200, { json: mediaWire() });
    return true;
  }
  if (req.url === "/rpc/models/organizationConnections/available") {
    outputJson(
      res,
      "models.organizationConnections.available",
      organizationWire(req.headers["x-rakazo-space-id"] || SPACE),
    );
    return true;
  }
  if (req.url === "/rpc/models/organizationConnections/select") {
    const spaceId = req.headers["x-rakazo-space-id"] || SPACE;
    const connections = sharedModelConnections(spaceId);
    if (input.id !== null && !connections.some((entry) => entry.id === input.id)) {
      rpcError(res, 404, "NOT_FOUND", "Organization model connection not found");
      return true;
    }
    if (input.expectedId && input.expectedId !== organizationSelectedIds.get(spaceId)) {
      rpcError(res, 409, "CONFLICT", "The selected organization model changed.");
      return true;
    }
    if (input.id === null) forgetSharedSelection(spaceId);
    else organizationSelectedIds.set(spaceId, input.id);
    outputJson(res, "models.organizationConnections.select", { ok: true });
    return true;
  }
  if (req.url === "/rpc/models/saveModelSettings") {
    const settings = input.settings;
    if (
      typeof input.credentialId !== "string" ||
      !input.credentialId.trim() ||
      typeof input.modelId !== "string" ||
      !input.modelId.trim() ||
      typeof settings !== "object" ||
      settings === null ||
      Array.isArray(settings)
    ) {
      rpcError(res, 400, "BAD_REQUEST", "Connection, model id and settings are required");
      return true;
    }
    const integerLimits = {
      contextWindow: 2_147_483_647,
      maxTokens: 2_147_483_647,
      maxImagesPerPrompt: 1000,
    };
    for (const [field, max] of Object.entries(integerLimits)) {
      if (
        own(settings, field) &&
        (!Number.isInteger(settings[field]) || settings[field] < 1 || settings[field] > max)
      ) {
        rpcError(res, 400, "BAD_REQUEST", `${field} must be an integer between 1 and ${max}`);
        return true;
      }
    }
    for (const field of ["images", "reasoning"]) {
      if (own(settings, field) && typeof settings[field] !== "boolean") {
        rpcError(res, 400, "BAD_REQUEST", `${field} must be a boolean`);
        return true;
      }
    }
    if (own(settings, "thinkingLevel") && !THINKING_LEVELS.includes(settings.thinkingLevel)) {
      rpcError(res, 400, "BAD_REQUEST", "Invalid thinking level");
      return true;
    }
    if (
      settings.maxTokens !== undefined &&
      settings.contextWindow !== undefined &&
      settings.maxTokens >= settings.contextWindow
    ) {
      rpcError(res, 400, "BAD_REQUEST", "Maximum output tokens must leave room for input");
      return true;
    }
    settingsWrites.push({ ...input });
    if (failNextModelSettings) {
      failNextModelSettings = false;
      rpcError(res, 500, "INTERNAL", "Fake model settings save failed");
      return true;
    }
    const credential = credentials.find((entry) => entry.id === input.credentialId);
    if (!credential) {
      rpcError(res, 404, "NOT_FOUND", "Connection not found");
      return true;
    }
    credential.modelSettings ??= {};
    credential.modelSettings[input.modelId] = { ...input.settings };
    json(res, 200, { json: credentialWire(credential) });
    return true;
  }
  if (req.url === "/rpc/models/rename") {
    const credential = credentials.find((entry) => entry.id === input.credentialId);
    if (!credential) {
      rpcError(res, 404, "NOT_FOUND", "Connection not found");
      return true;
    }
    credential.label = String(input.label ?? "").trim();
    json(res, 200, { json: credentialWire(credential) });
    return true;
  }
  if (req.url === "/rpc/models/disconnectPreview") {
    const usedBy = bots.filter(
      (bot) =>
        bot.modelCredentialId === input.credentialId ||
        (!bot.modelCredentialId && bot.modelProvider === input.provider),
    );
    json(res, 200, {
      json: {
        mainModel: me.defaultCredentialId === input.credentialId,
        otherChoice: Object.values(roles).some((role) =>
          [role.primary, ...role.backups].some(
            (choice) => choice?.credentialId === input.credentialId,
          ),
        ),
        usedBy: usedBy.map((bot) => bot.name),
        usedByTotal: usedBy.length,
      },
    });
    return true;
  }
  if (req.url === "/rpc/models/disconnect") {
    credentials = credentials.filter((entry) => entry.id !== input.credentialId);
    for (const role of Object.values(roles)) {
      if (role.primary?.credentialId === input.credentialId) role.primary = null;
      role.backups = role.backups.filter((choice) => choice.credentialId !== input.credentialId);
    }
    if (me.defaultCredentialId === input.credentialId) {
      me.defaultProvider = null;
      me.defaultModel = null;
      me.defaultCredentialId = null;
      me.needsModel = true;
    }
    json(res, 200, { json: { ok: true } });
    return true;
  }
  if (req.url === "/rpc/models/probeCli") {
    json(res, 200, {
      json: {
        models: [
          { id: "fake-cli-a", label: "Fake CLI A", thinkingLevels: ["medium", "high"] },
          { id: "fake-cli-b", label: "Fake CLI B" },
        ],
        defaultModelId: "fake-cli-a",
      },
    });
    return true;
  }
  if (req.url === "/rpc/models/probeOpenAiCompatible") {
    const baseUrl = String(input.baseUrl ?? "");
    if (!baseUrl.trim() || baseUrl.includes("unreachable")) {
      rpcError(res, 502, "BAD_GATEWAY", "Could not reach this model server");
      return true;
    }
    json(res, 200, {
      json: {
        models: ["found-a", "found-b"],
        modelLabels: { "found-a": "Found Alpha", "found-b": "Found Beta" },
      },
    });
    return true;
  }
  if (req.url === "/rpc/models/connect") {
    const provider = String(input.provider ?? "");
    const modelId = String(input.modelId ?? "").trim();
    const key = String(input.apiKey ?? "").trim();
    const baseUrl = String(input.baseUrl ?? "").trim();
    const credentialId = input.credentialId;
    const target =
      credentialId === undefined
        ? credentials.filter((entry) => entry.provider === provider).slice(-1)[0]
        : credentials.find((entry) => entry.id === credentialId);
    if (!provider) {
      rpcError(res, 400, "BAD_REQUEST", "Choose a provider");
      return true;
    }
    if (provider === "openai-compatible") {
      if (!baseUrl || !modelId) {
        rpcError(res, 400, "BAD_REQUEST", "Base URL and model id are required");
        return true;
      }
    } else {
      const cli = catalog.some((entry) => entry.provider === provider && entry.auth === "cli");
      if (!cli && !target && key.length < 8) {
        rpcError(res, 400, "BAD_REQUEST", "API key must contain at least 8 characters");
        return true;
      }
    }
    if (key.startsWith("bad-")) {
      rpcError(res, 422, "BAD_REQUEST", `The provider rejected API key ${key}.`);
      return true;
    }
    const providerName =
      catalog.find((entry) => entry.provider === provider)?.providerName ?? provider;
    connectionCount += 1;
    connects.push(safeConnectRecord(input, key));
    const entry = {
      ...(target ?? {}),
      id: target ? target.id : `cred-${connectionCount}`,
      provider,
      label: String(input.label ?? "").trim() || providerName,
      hasKey: key.length > 0 || target?.hasKey === true,
      modelId:
        modelId || catalog.find((row) => row.provider === provider && row.recommended)?.id || "",
      ...(baseUrl ? { baseUrl } : {}),
      isDefault: false,
    };
    for (const field of CREDENTIAL_FIELDS) {
      if (own(input, field)) entry[field] = input[field];
    }
    if (provider === "openai-compatible") {
      entry.enabledModelIds = [
        entry.modelId,
        ...(input.enabledModelIds ?? []).filter((id) => id !== entry.modelId),
      ];
    }
    if (own(input, "headers")) entry.headerNames = Object.keys(input.headers ?? {});
    if (catalog.some((row) => row.provider === provider && row.auth === "cli"))
      entry.authKind = "cli";
    if (target) credentials[credentials.indexOf(target)] = entry;
    else credentials.push(entry);
    setMainChoice(entry, input.makeDefault !== false, me);
    const wire = credentialWire(entry);
    wire.isDefault = input.makeDefault !== false;
    json(res, 200, { json: wire });
    return true;
  }
  rpcError(res, 404, "NOT_FOUND", "Not found");
  return true;
}

function scriptedCredential(entry, index) {
  const result = { ...entry };
  delete result.apiKey;
  delete result.headers;
  return {
    ...result,
    id: entry.id ?? `script-${index + 1}`,
    provider: entry.provider,
    label: entry.label ?? entry.provider,
    hasKey: entry.hasKey !== false,
    modelId: entry.modelId ?? "",
    isDefault: false,
  };
}

/** The controls the suites drive: /__models, /__modelScript and /__modelState. */
export function handleModelsControl(req, res, body, me) {
  if (req.url === "/__models") {
    const input = body ? JSON.parse(body) : {};
    if ("defaultProvider" in input) me.defaultProvider = input.defaultProvider;
    if ("defaultModel" in input) me.defaultModel = input.defaultModel;
    if (Array.isArray(input.catalog)) catalog = input.catalog;
    json(res, 200, { ok: true });
    return true;
  }
  if (req.url === "/__modelScript") {
    const input = body ? JSON.parse(body) : {};
    if (typeof input.needsModel === "boolean") me.needsModel = input.needsModel;
    if (typeof input.starterCredits === "boolean") me.starterCredits = input.starterCredits;
    if (typeof input.classicModelPicker === "boolean")
      me.classicModelPicker = input.classicModelPicker;
    if ("defaultProvider" in input) me.defaultProvider = input.defaultProvider;
    if ("defaultModel" in input) me.defaultModel = input.defaultModel;
    if ("defaultCredentialId" in input) me.defaultCredentialId = input.defaultCredentialId;
    if ("chatPreferences" in input) me.chatPreferences = input.chatPreferences;
    if (Array.isArray(input.credentials)) {
      credentials = input.credentials.map(scriptedCredential);
    }
    if (Array.isArray(input.catalog)) catalog = input.catalog;
    if (input.roles) roles = { ...seedRoles(), ...input.roles };
    if (typeof input.failNextModelSettings === "boolean") {
      failNextModelSettings = input.failNextModelSettings;
    }
    if (typeof input.failNextRole === "boolean") failNextRole = input.failNextRole;
    if (typeof input.modelLocked === "boolean") modelLocked = input.modelLocked;
    if (Array.isArray(input.overrides)) overrides = input.overrides;
    if (Array.isArray(input.organizationConnections)) {
      forgetSharedSelection(SPACE);
      sharedModels.set(SPACE, input.organizationConnections);
    }
    if (input.oauthMode === "device-code" || input.oauthMode === "auth-url") {
      oauthMode = input.oauthMode;
    }
    json(res, 200, { ok: true });
    return true;
  }
  if (req.url === "/__modelState") {
    json(res, 200, {
      catalog,
      credentials: credentials.map(credentialWire),
      connects,
      roles,
      roleWrites,
      maxActiveRoleWrites,
      settingsWrites,
      botUpdates,
      media: mediaWire(),
      organization: organizationWire(),
      modelLocked,
      oauthAttempts: [...oauthAttempts.values()].map((attempt) => ({
        loginId: attempt.loginId,
        ready: attempt.ready,
        cancelled: attempt.cancelled,
      })),
      oauthEvents,
      me: {
        spaceId: SPACE,
        needsModel: me.needsModel,
        defaultProvider: me.defaultProvider,
        defaultModel: me.defaultModel,
        defaultCredentialId: me.defaultCredentialId,
      },
    });
    return true;
  }
  return false;
}
