import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { McpServerConfigInput } from "@rakazo/contracts";
import { appContract } from "@rakazo/contracts/app-contract";
import {
  mcpServerAccountInput as coreAccountInput,
  catalogItemAccounts as coreAccounts,
  filterConnectionCatalogItems as coreFilter,
  mcpServerHeaders as coreHeaders,
  remoteMcpServerUpdate as coreMcpUpdate,
  nextCatalogAccountLabel as coreNextLabel,
  matchesWordPrefixes as corePrefixes,
  presetAuth as corePresetAuth,
  appToolPermissionChoices as coreToolChoices,
  appToolPermissionRequest as coreToolRequest,
} from "@rakazo/core";
import { afterAll, describe, expect, it } from "vitest";
import type {
  ConnectionCatalogItemView,
  ConnectionView,
  McpServerIntegrationView,
} from "../entry/src/main/ets/contract/decode-integrations.ets";
import type * as catalogPort from "../entry/src/main/ets/features/integrations/catalog/catalog-rules.ets";
import type * as actionsPort from "../entry/src/main/ets/features/integrations/catalog/connection-actions.ets";
import type * as mcpPort from "../entry/src/main/ets/features/integrations/mcp/mcp-rules.ets";
import type * as appConnectPort from "../entry/src/main/ets/features/integrations/oauth/app-connect-rules.ets";
import type * as permissionPort from "../entry/src/main/ets/features/integrations/permissions/tool-permission-rules.ets";
import type * as sourcePort from "../entry/src/main/ets/features/integrations/sources/source-form-rules.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const featureRoot = path.join(appRoot, "entry/src/main/ets/features/integrations");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-integrations-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));
for (const [source, target] of [
  ["catalog/catalog-rules.ets", "catalog-rules.ts"],
  ["mcp/mcp-rules.ets", "mcp-rules.ts"],
  ["permissions/tool-permission-rules.ets", "permission-rules.ts"],
]) {
  writeFileSync(
    path.join(outDir, target),
    readFileSync(path.join(featureRoot, source), "utf8").replace(
      "../mcp/mcp-rules",
      "./mcp-rules.ts",
    ),
  );
}
writeFileSync(
  path.join(outDir, "source-form-rules.ts"),
  readFileSync(path.join(featureRoot, "sources/source-form-rules.ets"), "utf8")
    .replace(
      "import { newClientNonce } from '../../../thread/thread-send';",
      "const newClientNonce = () => '12345678-1234-4234-9234-123456789012';",
    )
    .replace("../catalog/catalog-rules", "./catalog-rules.ts"),
);
writeFileSync(
  path.join(outDir, "app-connect-rules.ts"),
  readFileSync(path.join(featureRoot, "oauth/app-connect-rules.ets"), "utf8").replace(
    "../catalog/catalog-rules",
    "./catalog-rules.ts",
  ),
);
writeFileSync(
  path.join(outDir, "connection-actions.ts"),
  readFileSync(path.join(featureRoot, "catalog/connection-actions.ets"), "utf8"),
);
const catalog = (await import(
  pathToFileURL(path.join(outDir, "catalog-rules.ts")).href
)) as typeof catalogPort;
const mcp = (await import(pathToFileURL(path.join(outDir, "mcp-rules.ts")).href)) as typeof mcpPort;
const sources = (await import(
  pathToFileURL(path.join(outDir, "source-form-rules.ts")).href
)) as typeof sourcePort;
const permissions = (await import(
  pathToFileURL(path.join(outDir, "permission-rules.ts")).href
)) as typeof permissionPort;
const appConnect = (await import(
  pathToFileURL(path.join(outDir, "app-connect-rules.ts")).href
)) as typeof appConnectPort;
const actions = (await import(
  pathToFileURL(path.join(outDir, "connection-actions.ts")).href
)) as typeof actionsPort;

const stamp = "2026-12-27T00:00:00.000Z";
const app = (slug: string, name = slug): ConnectionCatalogItemView => ({
  connectorId: "connector-managed",
  slug,
  name,
  description: "",
  logo: null,
  connected: false,
  noAuth: false,
  chatApp: false,
});
const connection = (
  provider: string,
  displayName: string,
  status = "connected",
): ConnectionView => ({
  id: `connection-${provider}-${displayName}`,
  connectorId: "connector-managed",
  provider,
  displayName,
  status,
  organization: false,
  manageable: true,
  chatApp: false,
});
const server = (): McpServerIntegrationView => ({
  id: "server-2",
  spaceId: "space-fake",
  installId: "",
  slug: "shared",
  name: "Shared Research",
  description: "Research",
  transport: "streamable_http",
  endpoint: "https://example.com/mcp",
  logo: "",
  command: "",
  hasArgs: false,
  envKeys: [],
  fileKeys: [],
  headerKeys: ["Authorization", "x-team"],
  hasSecret: true,
  oauthStatus: "none",
  oauthClientId: "stored-client",
  oauthAuthorizationServer: "",
  oauthRedirectUri: "https://app.example.com/mcp/oauth/callback",
  accountOfId: "",
  healthStatus: "ok",
  healthMessage: "",
  healthCode: "",
  toolCount: 2,
  enabled: true,
  verbatimResults: false,
  revision: 3,
  allBots: false,
  organization: false,
  manageable: true,
  organizationTools: ["shared_search"],
});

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

describe("Harmony connection catalog ports", () => {
  it("matches core account labels, featured filtering and prefix search", () => {
    const items = [
      app("gmail", "Gmail"),
      app("googlecalendar", "Google Calendar"),
      app("notion", "Notion"),
      app("other", "Other"),
    ];
    const rows = [connection("notion", "Notion"), connection("notion", "Notion 2")];
    expect(catalog.catalogItemAccounts(rows, items[2])).toEqual(coreAccounts(rows, items[2]));
    expect(catalog.nextCatalogAccountLabel(rows, items[2])).toBe(coreNextLabel(rows, items[2]));
    expect(catalog.filterConnectionCatalogItems(items, "")).toEqual(coreFilter(items, ""));
    expect(catalog.filterConnectionCatalogItems(items, "not")).toEqual(coreFilter(items, "not"));
    expect(catalog.CONNECTION_CATALOG_PAGE_SIZE).toBe(60);
    for (const [text, query] of [
      ["Google Drive", "go dr"],
      ["Notion", "no"],
      ["学术研究", "学"],
      ["Slack", "zzz"],
    ]) {
      expect(catalog.matchesWordPrefixes(text, query)).toBe(corePrefixes(text, query));
    }
  });

  it("adds shared connections missing from a provider catalog without duplicating brands", () => {
    const shared = { ...connection("custom", "Company Gmail", "error"), organization: true };
    const merged = catalog.catalogWithOrganizationConnections([app("notion", "Notion")], [shared]);
    expect(merged.map((item) => item.slug)).toEqual(["notion", "custom"]);
    expect(catalog.isCatalogItemConnected([shared], merged[1])).toBe(true);
    expect(catalog.catalogWithOrganizationConnections(merged, [shared])).toHaveLength(2);
  });

  it("uses server presets and public catalog eligibility with the same rules as core", () => {
    const preset = {
      id: "fixture",
      name: "Fixture",
      description: "",
      logo: "",
      site: "",
      url: "",
      defaultUrl: "https://example.com/mcp",
      urlPlaceholder: "",
      connectHint: "",
      signIn: true,
      noAuth: false,
      featured: true,
      credentialHelpUrl: "",
      deviceFlow: null,
    };
    expect(catalog.presetAuth(preset)).toBe(corePresetAuth(preset));
    expect(catalog.addMenuPresets([preset])).toHaveLength(1);
    expect(catalog.presetsOutsideCatalog([preset], [app("fixture")])).toEqual([]);
    expect(catalog.publicMcpCatalogQuery("  ab  ", "ab")).toEqual({
      query: "ab",
      eligible: true,
      requested: true,
    });
    expect(catalog.publicMcpCatalogQuery("a", "")).toEqual({
      query: "a",
      eligible: false,
      requested: false,
    });
  });
});

describe("Harmony catalog connection notifications", () => {
  it("sends schema-valid personal and organization notifications only for the current visit", async () => {
    const calls: Array<{ procedure: string; input: Record<string, unknown> }> = [];
    const send = async (procedure: string, input: Record<string, unknown>) => {
      calls.push({ procedure, input });
      return { ok: true };
    };
    const item = app("gmail", "Gmail");
    expect(
      await actions.notifyCatalogAppConnected(
        send,
        async () => "bot-1",
        item,
        "",
        () => true,
        () => true,
      ),
    ).toBe(true);
    expect(calls[0].procedure).toBe("onboarding/appConnected");
    expect(calls[0].input).toEqual({
      botId: "bot-1",
      provider: "gmail",
      connectorId: "connector-managed",
    });
    expect(schema("onboarding", "appConnected").safeParse(calls[0].input).success).toBe(true);

    expect(
      await actions.notifyCatalogAppConnected(
        send,
        async () => "bot-1",
        item,
        "connection-org",
        () => true,
        () => true,
      ),
    ).toBe(true);
    expect(calls[1].input).toMatchObject({ organizationConnectionId: "connection-org" });
    expect(schema("onboarding", "appConnected").safeParse(calls[1].input).success).toBe(true);

    expect(
      await actions.notifyCatalogAppConnected(
        send,
        async () => "",
        item,
        "",
        () => true,
        () => true,
      ),
    ).toBe(false);
    expect(
      await actions.notifyCatalogAppConnected(
        send,
        async () => "bot-1",
        item,
        "",
        () => false,
        () => true,
      ),
    ).toBe(false);
    expect(
      await actions.notifyCatalogAppConnected(
        send,
        async () => "bot-1",
        item,
        "",
        () => true,
        () => false,
      ),
    ).toBe(false);
    expect(calls).toHaveLength(2);
  });

  it("keeps notification failure best-effort", async () => {
    const item = app("gmail", "Gmail");
    expect(
      await actions.notifyCatalogAppConnected(
        async () => {
          throw new Error("offline");
        },
        async () => "bot-1",
        item,
        "",
        () => true,
        () => true,
      ),
    ).toBe(false);
    expect(
      await actions.notifyCatalogAppConnected(
        async () => ({}),
        async () => {
          throw new Error("storage unavailable");
        },
        item,
        "",
        () => true,
        () => true,
      ),
    ).toBe(false);
  });
});

describe("Harmony MCP edit and access ports", () => {
  it("preserves stored headers and secrets exactly like core and passes the real update schema", () => {
    const current = server();
    const draft = {
      ...mcp.remoteMcpServerEdit(current),
      name: "Research Team",
      oauthScope: "read write",
      oauthParams: "prompt=consent",
      verbatimResults: true,
    };
    expect(mcp.remoteMcpServerChanged(current, draft)).toBe(true);
    const config = mcp.remoteMcpServerUpdate(current, draft)!;
    expect(config).toEqual(coreMcpUpdate(current as never, draft));
    expect(McpServerConfigInput.safeParse(config).success).toBe(true);
    expect(
      schema("mcp.servers", "update").safeParse({
        id: current.id,
        config,
        expectedRevision: current.revision,
      }).success,
    ).toBe(true);
    expect(config.headers).toEqual({ Authorization: "", "x-team": "" });
    expect(config.secret).toBeUndefined();
    expect(config.oauthClient).toEqual({
      clientId: "stored-client",
      scope: "read write",
      authorizationParams: "prompt=consent",
    });
  });

  it("drops or renames stored headers only with a replacement value", () => {
    for (const [name, value] of [
      ["", ""],
      ["x-new", ""],
      ["x-new", "secret"],
      ["Authorization", ""],
    ]) {
      expect(mcp.mcpServerHeaders(["Authorization"], name, value)).toEqual(
        coreHeaders({ storedKeys: ["Authorization"], name, value }),
      );
    }
    expect(mcp.mcpHeaderEditValid(["Authorization"], "x-new", "")).toBe(false);
    expect(mcp.mcpHeaderEditValid(["Authorization"], "x-new", "replacement")).toBe(true);
  });

  it("creates an account at the pinned endpoint with independent credentials", () => {
    const current = server();
    const draft = {
      ...mcp.remoteMcpServerEdit(current),
      name: "Work",
      headerName: "x-api-key",
      headerValue: "fake-secret",
      oauthClientId: "work-client",
      oauthScope: "read",
    };
    const input = mcp.mcpServerAccountInput(current, draft);
    expect(input).toEqual(
      coreAccountInput(
        current.id,
        {
          name: "Work",
          headerName: "x-api-key",
          headerValue: "fake-secret",
          oauthClientId: "work-client",
          oauthClientSecret: "",
          oauthScope: "read",
          oauthParams: "",
        },
        current as never,
      ),
    );
    expect(schema("mcp.servers", "addAccount").safeParse(input).success).toBe(true);
  });

  it("builds revision-pinned all/current/future and selected-tool writes", () => {
    const current = { ...server(), organization: true, organizationTools: null };
    const access = mcp.mcpToolAccess(current, [], null);
    expect(access.edit.all).toBe(true);
    const input = mcp.mcpOrganizationToolsInput(current.id, {
      revision: current.revision,
      all: false,
      names: ["shared_search"],
    });
    expect(schema("mcp.servers", "organizationTools").safeParse(input).success).toBe(true);
    expect(input.tools).toEqual(["shared_search"]);
    expect(mcp.mcpOrganizationToolsInput(current.id, access.edit).tools).toBeNull();
  });
});

describe("Harmony app tool permission ports", () => {
  const tools = [
    { name: "shared_search", description: "Search", readOnly: true, approvalKey: "app-key-read" },
    { name: "shared_send", description: "Send", approvalKey: "app-key-send" },
    {
      name: "shared_send",
      description: "Explicit write",
      readOnly: false,
      approvalKey: "app-key-write",
    },
  ];
  it("groups read and other actions using both names and explicit hints", () => {
    expect(
      permissions.groupAppPermissionTools(tools).map((group) => [group.key, group.tools.length]),
    ).toEqual([
      ["reads", 1],
      ["other", 2],
    ]);
    const info = permissions.appToolInfo(
      tools[1],
      [
        {
          id: "rule-1",
          effect: "deny",
          matchKind: "tool",
          matchValue: "APP-KEY-SEND",
          createdAt: stamp,
        },
      ],
      "shared",
    );
    expect(info.value).toBe("deny");
    expect(info.label).toBe("Send");
  });

  it("uses ordinary tool rules with expectedTarget and validates set/remove against contracts", () => {
    const target = { scope: "account", spaceId: "space-fake" };
    const rules = [
      { id: "rule-1", effect: "deny", matchKind: "tool", matchValue: "app-key", createdAt: stamp },
    ];
    const set = permissions.appToolPermissionRequest("app-key", "require_approval", rules, target)!;
    const remove = permissions.appToolPermissionRequest("app-key", "default", rules, target)!;
    expect(set).toEqual(
      coreToolRequest(
        { key: "app-key", permission: "require_approval" },
        new Map([["app-key", rules[0]]]),
        target as never,
      ),
    );
    expect(schema("approvalRules", "set").safeParse(set.input).success).toBe(true);
    expect(schema("approvalRules", "remove").safeParse(remove.input).success).toBe(true);
    expect(permissions.appToolPermissionRequest("missing", "default", rules, target)).toBeNull();
  });
  it("matches core choice disabling in Never ask and loaded modes", () => {
    for (const mode of ["never", "ask", "auto", undefined] as const) {
      const choices = coreToolChoices(mode);
      for (const choice of choices) {
        expect(permissions.appToolPermissionDisabled(mode ?? "", choice.permission)).toBe(
          choice.disabled,
        );
      }
    }
    expect(permissions.appToolPermissionDisabled("never", "default")).toBe(false);
    expect(permissions.appToolPermissionDisabled("never", "deny")).toBe(false);
    expect(permissions.appToolPermissionDisabled("never", "always_allow")).toBe(true);
    expect(permissions.appToolPermissionDisabled("never", "require_approval")).toBe(true);
  });
});

describe("Harmony custom source and app card request ports", () => {
  const oauthPreset = {
    id: "fixture-oauth",
    name: "Fixture OAuth",
    description: "",
    logo: "",
    site: "",
    url: "https://oauth.example.com/mcp",
    defaultUrl: "",
    urlPlaceholder: "",
    connectHint: "",
    signIn: true,
    noAuth: false,
    featured: true,
    credentialHelpUrl: "",
    deviceFlow: null,
  };
  it("selects personal, Space, bot and organization MCP creation with valid nested payloads", () => {
    const base = sources.beginSourceForm("mcp");
    base.name = "My MCP";
    base.url = "https://example.com/mcp";
    base.auth = "bearer";
    base.credential = "fake-token";
    const personal = sources.sourceCreateRequest(base, "Fake Organization");
    expect(schema("mcp.servers", "create").safeParse(personal.input).success).toBe(true);
    const scoped = sources.sourceCreateRequest(
      { ...base, spaceIds: ["space-fake"], botIds: ["bot-1"] },
      "Fake Organization",
    );
    expect(scoped.procedure).toBe("mcp/servers/createInSpaces");
    expect(schema("mcp.servers", "createInSpaces").safeParse(scoped.input).success).toBe(true);
    const bots = sources.sourceCreateRequest({ ...base, botIds: ["bot-1"] }, "Fake Organization");
    expect(schema("mcp.servers", "createForBots").safeParse(bots.input).success).toBe(true);
    const organization = sources.sourceCreateRequest(
      { ...base, owner: "organization" },
      "Fake Organization",
    );
    expect(
      schema("mcp.servers", "createForOrganization").safeParse(organization.input).success,
    ).toBe(true);
  });

  it("keeps preset, OpenAPI and GraphQL install config distinct and validates availability", () => {
    const preset = sources.sourceCreateRequest(
      sources.beginSourceForm("mcp", oauthPreset),
      "Fake Organization",
    );
    expect(preset.procedure).toBe("mcp/servers/create");
    expect(preset.oauth).toBe(true);
    expect(schema("mcp.servers", "create").safeParse(preset.input).success).toBe(true);
    const api = sources.beginSourceForm("api");
    api.name = "Team API";
    api.url = "https://example.com/openapi.json";
    api.auth = "header";
    api.authHeader = "x-api-key";
    api.credential = "fake";
    const installed = sources.sourceCreateRequest(api, "");
    expect(schema("capabilities", "install").safeParse(installed.input).success).toBe(true);
    expect(installed.input.config).toEqual({
      openApi: true,
      auth: { type: "header", name: "x-api-key" },
    });
    const availability = sources.availabilitySetInput("install", "install-1", false, [
      "space-fake",
    ]);
    expect(schema("availability", "set").safeParse(availability).success).toBe(true);
  });

  it("blocks parent sign-in until accounts load and offers Retry on load failure", () => {
    expect(
      appConnect.appConnectParentState({
        parentId: "",
        boundAccountId: "",
        accountsLoaded: false,
        accountsLoading: false,
      }),
    ).toEqual({ needsParent: false, loadingParent: false, retryParent: false });
    expect(
      appConnect.appConnectParentState({
        parentId: "server-parent",
        boundAccountId: "",
        accountsLoaded: false,
        accountsLoading: true,
      }),
    ).toEqual({ needsParent: true, loadingParent: true, retryParent: false });
    expect(
      appConnect.appConnectParentState({
        parentId: "server-parent",
        boundAccountId: "",
        accountsLoaded: false,
        accountsLoading: false,
      }),
    ).toEqual({ needsParent: true, loadingParent: false, retryParent: true });
    expect(
      appConnect.appConnectParentState({
        parentId: "server-parent",
        boundAccountId: "",
        accountsLoaded: true,
        accountsLoading: false,
      }),
    ).toEqual({ needsParent: false, loadingParent: false, retryParent: false });
    expect(
      appConnect.appConnectParentState({
        parentId: "server-parent",
        boundAccountId: "server-child",
        accountsLoaded: false,
        accountsLoading: true,
      }).needsParent,
    ).toBe(false);
  });

  it("uses a disconnected parent directly and creates an account only after explicit Add another", () => {
    const base = {
      parentId: "server-parent",
      accountId: "",
      missingAccount: false,
      explicitAdding: false,
      existing: false,
      accountName: "",
      editClient: false,
      useExisting: false,
    };
    const direct = appConnect.appConnectAccountState(base);
    expect(direct).toEqual({
      adding: false,
      missingName: false,
      requestAccountId: "server-parent",
      createAccount: false,
    });
    const form = appConnect.mcpPresetFormState(oauthPreset, "", "");
    const block = {
      kind: "app_connect",
      connectorId: "mcp_preset",
      provider: "fixture-oauth",
      name: "Fixture OAuth",
      description: "",
      logo: null,
      status: "pending",
      organizationConnectionId: "",
      accountParentId: "server-parent",
      accountServerId: "",
    };
    const directInput = appConnect.appMcpConnectInput(
      oauthPreset,
      form.endpoint,
      block,
      "bot-1",
      "thread-1",
      "message-1",
      direct.requestAccountId,
      "",
      false,
      true,
      direct.createAccount,
    );
    expect(directInput.account).toEqual({ id: "server-parent" });
    expect(schema("mcp.servers", "connect").safeParse(directInput).success).toBe(true);
    expect(appConnect.appConnectAccountState({ ...base, missingAccount: true }).missingName).toBe(
      true,
    );

    expect(appConnect.appConnectAccountState({ ...base, explicitAdding: true }).missingName).toBe(
      true,
    );
    const adding = appConnect.appConnectAccountState({
      ...base,
      explicitAdding: true,
      accountName: "Work",
    });
    expect(adding).toMatchObject({ adding: true, missingName: false, createAccount: true });
    const addInput = appConnect.appMcpConnectInput(
      oauthPreset,
      form.endpoint,
      block,
      "bot-1",
      "thread-1",
      "message-1",
      adding.requestAccountId,
      "Work",
      false,
      true,
      adding.createAccount,
    );
    expect(addInput.account).toEqual({ id: "server-parent", addName: "Work" });
    expect(schema("mcp.servers", "connect").safeParse(addInput).success).toBe(true);

    const connectedParent = appConnect.appConnectAccountState({ ...base, existing: true });
    expect(connectedParent).toMatchObject({
      adding: true,
      missingName: false,
      createAccount: true,
    });
    const optionalNameInput = appConnect.appMcpConnectInput(
      oauthPreset,
      form.endpoint,
      block,
      "bot-1",
      "thread-1",
      "message-1",
      connectedParent.requestAccountId,
      "",
      false,
      true,
      connectedParent.createAccount,
    );
    expect(optionalNameInput.account).toEqual({ id: "server-parent", addName: null });
    expect(schema("mcp.servers", "connect").safeParse(optionalNameInput).success).toBe(true);

    const existing = appConnect.appConnectAccountState({
      ...base,
      existing: true,
      useExisting: true,
    });
    expect(existing).toMatchObject({
      adding: true,
      createAccount: false,
      requestAccountId: "server-parent",
    });
    const existingInput = appConnect.appMcpConnectInput(
      oauthPreset,
      form.endpoint,
      block,
      "bot-1",
      "thread-1",
      "message-1",
      existing.requestAccountId,
      "",
      false,
      true,
      existing.createAccount,
    );
    expect(existingInput.account).toEqual({ id: "server-parent" });
  });

  it("builds managed, organization and preset app_connect requests accepted by their schemas", () => {
    const block = {
      kind: "app_connect",
      connectorId: "connector-managed",
      provider: "gmail",
      name: "Gmail",
      description: "",
      logo: null,
      status: "pending",
      organizationConnectionId: "",
      accountParentId: "",
      accountServerId: "",
    };
    const managed = appConnect.appConnectRequest(block);
    expect(schema("connections", "begin").safeParse(managed.input).success).toBe(true);
    const reconnect = appConnect.appConnectRequest({
      ...block,
      organizationConnectionId: "connection-org",
    });
    expect(reconnect.procedure).toBe("connections/reconnectOrganization");
    expect(schema("connections", "reconnectOrganization").safeParse(reconnect.input).success).toBe(
      true,
    );
    const completed = appConnect.appConnectedInput("bot-1", "thread-1", block, "message-1");
    expect(schema("onboarding", "appConnected").safeParse(completed).success).toBe(true);
    const form = appConnect.mcpPresetFormState(oauthPreset, "", "");
    expect(form.authMode).toBe("oauth");
    const connect = appConnect.appMcpConnectInput(
      oauthPreset,
      form.endpoint,
      block,
      "bot-1",
      "thread-1",
      "message-1",
      "server-1",
      "Work",
      true,
      true,
    );
    expect(schema("mcp.servers", "connect").safeParse(connect).success).toBe(true);
    const install = appConnect.mcpPresetInstallInput(oauthPreset, form.endpoint, "fake-token");
    expect(schema("capabilities", "install").safeParse(install).success).toBe(true);
  });

  it("lets only fixed preset OAuth finish the card on the server", () => {
    const block = {
      kind: "app_connect",
      connectorId: "mcp_preset",
      provider: "fixture-oauth",
      name: "Fixture OAuth",
      description: "",
      logo: null,
      status: "pending",
      organizationConnectionId: "",
      accountParentId: "",
      accountServerId: "",
    };
    expect(
      appConnect.appPresetCardOnServer(block, oauthPreset, "bot-1", "thread-1", "message-1"),
    ).toBe(true);
    expect(appConnect.appPresetCardOnServer(block, oauthPreset, "bot-1", "thread-1", "")).toBe(
      false,
    );
    expect(
      appConnect.appPresetCardOnServer(
        { ...block, connectorId: "connector-managed" },
        oauthPreset,
        "bot-1",
        "thread-1",
        "message-1",
      ),
    ).toBe(false);
    const devicePreset = {
      ...oauthPreset,
      deviceFlow: {
        authorizationEndpoint: "https://example.com/device",
        tokenEndpoint: "https://example.com/token",
        clientId: "fixture-client",
        scope: "read",
      },
    };
    expect(
      appConnect.appPresetCardOnServer(block, devicePreset, "bot-1", "thread-1", "message-1"),
    ).toBe(false);
    expect(
      appConnect.appPresetCardOnServer(
        block,
        { ...oauthPreset, signIn: false },
        "bot-1",
        "thread-1",
        "message-1",
      ),
    ).toBe(false);
  });
});
