// Remote MCP edit, account and organization-tool access rules ported from core. Stored secrets
// never read back: blank header values preserve them and a revision pins every config write.
import type { AppPermissionToolView, McpServerIntegrationView } from '../../../contract/decode-integrations';
import type { McpOAuthServerView } from '../../approvals/mcp-oauth-controller';

export interface McpServerDraft {
  name: string;
  endpoint: string;
  token: string;
  transport: string;
  headerName: string;
  headerValue: string;
  oauthClientId: string;
  oauthClientSecret: string;
  oauthScope: string;
  oauthParams: string;
  verbatimResults: boolean;
}

export interface McpAccessDraft {
  allBots: boolean;
  botIds: string[];
}

export function mcpDraftText(draft: McpServerDraft, key: string, value: string): McpServerDraft {
  const next: McpServerDraft = {
    name: draft.name, endpoint: draft.endpoint, token: draft.token, transport: draft.transport,
    headerName: draft.headerName, headerValue: draft.headerValue, oauthClientId: draft.oauthClientId,
    oauthClientSecret: draft.oauthClientSecret, oauthScope: draft.oauthScope, oauthParams: draft.oauthParams,
    verbatimResults: draft.verbatimResults,
  };
  if (key === 'name') next.name = value;
  else if (key === 'endpoint') next.endpoint = value;
  else if (key === 'token') next.token = value;
  else if (key === 'transport') next.transport = value;
  else if (key === 'headerName') next.headerName = value;
  else if (key === 'headerValue') next.headerValue = value;
  else if (key === 'oauthClientId') next.oauthClientId = value;
  else if (key === 'oauthClientSecret') next.oauthClientSecret = value;
  else if (key === 'oauthScope') next.oauthScope = value;
  else if (key === 'oauthParams') next.oauthParams = value;
  return next;
}

export function mcpDraftVerbatim(draft: McpServerDraft, value: boolean): McpServerDraft {
  const next = mcpDraftText(draft, '', '');
  next.verbatimResults = value;
  return next;
}

export function mcpAccessAll(access: McpAccessDraft, allBots: boolean): McpAccessDraft {
  return { allBots: allBots, botIds: access.botIds };
}

export function mcpServerConnection(server: McpServerIntegrationView): string {
  if (!server.enabled) return 'disabled';
  if (server.healthCode === 'MCP_OAUTH_CLIENT_REQUIRED' && !server.oauthClientId) return 'needs_client';
  if (server.oauthStatus === 'reconnect') return 'needs_sign_in';
  if (server.healthStatus === 'error') return 'not_working';
  if (server.oauthStatus === 'connected' || server.healthStatus === 'ok') return 'connected';
  return 'not_connected';
}

export function mcpServerNeedsSignIn(server: McpServerIntegrationView): boolean {
  const state = mcpServerConnection(server);
  return state !== 'disabled' && state !== 'connected' && server.oauthStatus !== 'connected';
}

export function mcpServerTakesAccounts(server: McpServerIntegrationView, spaceId: string): boolean {
  return server.spaceId === spaceId && server.manageable && !server.organization && !server.accountOfId
    && !server.installId && server.transport !== 'stdio';
}

export function mcpOAuthServerView(server: McpServerIntegrationView): McpOAuthServerView {
  return {
    id: server.id, slug: server.slug, name: server.name, description: server.description,
    transport: server.transport, endpoint: server.endpoint, headerKeys: server.headerKeys,
    enabled: server.enabled, verbatimResults: server.verbatimResults, oauthClientId: server.oauthClientId,
    oauthAuthorizationServer: server.oauthAuthorizationServer, oauthRedirectUri: server.oauthRedirectUri,
    revision: server.revision, manageable: server.manageable,
  };
}

export function remoteMcpServerEdit(server: McpServerIntegrationView): McpServerDraft {
  return {
    name: server.name, endpoint: server.endpoint, token: '',
    transport: server.transport === 'sse' ? 'sse' : 'streamable_http',
    headerName: server.headerKeys[0] ?? 'Authorization', headerValue: '',
    oauthClientId: server.oauthClientId, oauthClientSecret: '', oauthScope: '', oauthParams: '',
    verbatimResults: server.verbatimResults,
  };
}

function editedHeaderName(name: string, value: string): string {
  return name.trim() || (value.trim() ? 'Authorization' : '');
}

export function mcpServerHeaders(storedKeys: string[], name: string, value: string): Record<string, Object> {
  const editedName = editedHeaderName(name, value);
  const editedValue = value.trim();
  const first = storedKeys[0] ?? '';
  const headers: Record<string, Object> = {};
  for (const key of storedKeys) {
    if (first && key === first && editedName !== first && (editedValue || !editedName)) continue;
    headers[key] = '';
  }
  if (editedName && editedValue) headers[editedName] = editedValue;
  return headers;
}

export function mcpHeaderEditValid(storedKeys: string[], name: string, value: string): boolean {
  const stored = storedKeys[0] ?? '';
  const edited = editedHeaderName(name, value);
  return !stored || !edited || edited === stored || Boolean(value.trim());
}

function oauthClientInput(draft: McpServerDraft, stored: McpServerIntegrationView | null): Record<string, Object> | null | undefined {
  const clientId = draft.oauthClientId.trim();
  const storedId = stored?.oauthClientId ?? '';
  if (!clientId) return storedId ? null : undefined;
  const client: Record<string, Object> = {};
  client['clientId'] = clientId;
  if (draft.oauthClientSecret) client['clientSecret'] = draft.oauthClientSecret;
  if (draft.oauthScope.trim()) client['scope'] = draft.oauthScope.trim();
  if (draft.oauthParams.trim()) client['authorizationParams'] = draft.oauthParams.trim();
  if (clientId === storedId && !draft.oauthClientSecret && !draft.oauthScope.trim() && !draft.oauthParams.trim()) {
    return undefined;
  }
  return client;
}

export function remoteMcpServerChanged(server: McpServerIntegrationView, draft: McpServerDraft): boolean {
  const stored = server.headerKeys[0] ?? '';
  return draft.name.trim() !== server.name || draft.endpoint.trim() !== server.endpoint
    || Boolean(draft.token.trim()) || draft.transport !== server.transport || Boolean(draft.headerValue.trim())
    || (Boolean(stored) && editedHeaderName(draft.headerName, draft.headerValue) !== stored)
    || oauthClientInput(draft, server) !== undefined || draft.verbatimResults !== server.verbatimResults;
}

export function remoteMcpServerUpdate(server: McpServerIntegrationView,
  draft: McpServerDraft): Record<string, Object> | null {
  if (server.transport === 'stdio') return null;
  const config: Record<string, Object> = {};
  config['slug'] = server.slug;
  config['name'] = draft.name.trim();
  config['description'] = server.description;
  config['enabled'] = server.enabled;
  config['verbatimResults'] = draft.verbatimResults;
  config['transport'] = draft.transport;
  config['endpoint'] = draft.endpoint.trim();
  config['headers'] = mcpServerHeaders(server.headerKeys, draft.headerName, draft.headerValue);
  if (draft.token.trim()) config['secret'] = draft.token.trim();
  const oauth = oauthClientInput(draft, server);
  if (oauth !== undefined) config['oauthClient'] = oauth as Object;
  return config;
}

export function mcpAdvancedInUse(server: McpServerIntegrationView): boolean {
  return server.transport === 'sse' || server.headerKeys.length > 0 || Boolean(server.oauthClientId)
    || server.verbatimResults;
}

export function sameMcpServerAccess(a: McpAccessDraft, b: McpAccessDraft): boolean {
  return a.allBots === b.allBots && [...a.botIds].sort().join() === [...b.botIds].sort().join();
}

export function mcpServerAccountInput(server: McpServerIntegrationView, draft: McpServerDraft): Record<string, Object> {
  const input: Record<string, Object> = {};
  input['id'] = server.id;
  input['name'] = draft.name.trim();
  input['headers'] = mcpServerHeaders([], draft.headerName, draft.headerValue);
  const accountDraft: McpServerDraft = {
    name: '', endpoint: '', token: '', transport: 'streamable_http', headerName: '', headerValue: '',
    oauthClientId: draft.oauthClientId, oauthClientSecret: draft.oauthClientSecret,
    oauthScope: draft.oauthScope, oauthParams: draft.oauthParams, verbatimResults: false,
  };
  const oauth = oauthClientInput(accountDraft, null);
  if (oauth !== undefined) input['oauthClient'] = oauth as Object;
  if (server.endpoint) input['expectedEndpoint'] = server.endpoint;
  if (server.transport === 'streamable_http' || server.transport === 'sse') {
    input['expectedTransport'] = server.transport;
  }
  return input;
}

export interface McpToolDraft {
  revision: number;
  all: boolean;
  names: string[];
}

export interface McpToolChoice {
  name: string;
  label: string;
  checked: boolean;
}

export interface McpToolAccessView {
  personal: AppPermissionToolView[];
  choices: McpToolChoice[];
  edit: McpToolDraft;
  stale: boolean;
}

function humanizeToolName(name: string): string {
  const spaced = name.replace(/_/g, ' ').trim();
  if (!spaced) return name;
  const lower = spaced.toLowerCase();
  return lower.charAt(0).toUpperCase() + lower.slice(1);
}

export function appToolLabel(name: string, appSlug: string): string {
  const prefix = `${appSlug}_`.toLowerCase();
  return humanizeToolName(name.toLowerCase().startsWith(prefix) ? name.slice(prefix.length) : name);
}

export function mcpToolAccess(server: McpServerIntegrationView, tools: AppPermissionToolView[],
  draft: McpToolDraft | null): McpToolAccessView {
  const saved = server.organizationTools;
  const edit: McpToolDraft = draft ?? {
    revision: server.revision, all: saved === null, names: saved ?? [],
  };
  const names = new Set<string>();
  for (const tool of tools) if (tool.name && tool.name.length <= 200 && !tool.name.includes('\u0000')) names.add(tool.name);
  for (const name of saved ?? []) names.add(name);
  for (const name of edit.names) names.add(name);
  const labels = new Map<string, number>();
  const choices: McpToolChoice[] = [];
  for (const name of Array.from(names)) {
    const label = appToolLabel(name, server.slug);
    labels.set(label, (labels.get(label) ?? 0) + 1);
    choices.push({ name: name, label: label, checked: edit.names.includes(name) });
  }
  for (const choice of choices) {
    if ((labels.get(choice.label) ?? 0) !== 1) choice.label = `${choice.label} (${choice.name})`;
  }
  const allowed = saved === undefined && server.organization && !server.manageable ? new Set<string>()
    : saved !== undefined && saved !== null ? new Set<string>(saved) : null;
  return {
    personal: tools.filter((tool: AppPermissionToolView): boolean => Boolean(tool.approvalKey)
      && (allowed === null || allowed.has(tool.name))),
    choices: choices, edit: edit, stale: edit.revision !== server.revision,
  };
}

function nullToolAccess(): Object {
  const value: Record<string, Object> = JSON.parse('{"tools":null}') as Record<string, Object>;
  return value['tools'];
}

export function mcpOrganizationToolsInput(serverId: string, draft: McpToolDraft): Record<string, Object> {
  const input: Record<string, Object> = {};
  input['id'] = serverId;
  input['expectedRevision'] = draft.revision;
  input['tools'] = draft.all ? nullToolAccess() : draft.names;
  return input;
}
