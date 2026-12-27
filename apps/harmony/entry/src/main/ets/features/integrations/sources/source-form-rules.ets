// Custom MCP/OpenAPI/GraphQL source form defaults and exact create-procedure selection.
import type { McpSourcePresetView } from '../../../contract/decode-integrations';
import { newClientNonce } from '../../../thread/thread-send';
import { presetAuth } from '../catalog/catalog-rules';

export interface SourceFormState {
  kind: string;
  preset: McpSourcePresetView | null;
  name: string;
  url: string;
  credential: string;
  auth: string;
  authHeader: string;
  owner: string;
  spaceIds: string[] | null;
  botIds: string[] | null;
}

export function beginSourceForm(kind: string, preset: McpSourcePresetView | null = null): SourceFormState {
  return {
    kind: kind, preset: preset, name: preset?.name ?? '', url: preset?.url ?? preset?.defaultUrl ?? '',
    credential: '', auth: presetAuth(preset), authHeader: 'x-api-key', owner: 'me', spaceIds: null, botIds: null,
  };
}

export function sourceFormText(form: SourceFormState, key: string, value: string): SourceFormState {
  const next: SourceFormState = {
    kind: form.kind, preset: form.preset, name: form.name, url: form.url, credential: form.credential,
    auth: form.auth, authHeader: form.authHeader, owner: form.owner, spaceIds: form.spaceIds, botIds: form.botIds,
  };
  if (key === 'name') next.name = value;
  else if (key === 'url') next.url = value;
  else if (key === 'credential') next.credential = value;
  else if (key === 'auth') next.auth = value;
  else if (key === 'authHeader') next.authHeader = value;
  else if (key === 'owner') next.owner = value;
  return next;
}

export function sourceFormIds(form: SourceFormState, key: string, value: string[] | null): SourceFormState {
  const next: SourceFormState = {
    kind: form.kind, preset: form.preset, name: form.name, url: form.url, credential: form.credential,
    auth: form.auth, authHeader: form.authHeader, owner: form.owner, spaceIds: form.spaceIds, botIds: form.botIds,
  };
  if (key === 'spaces') next.spaceIds = value;
  else if (key === 'bots') next.botIds = value;
  return next;
}

export function sourceDisplayName(form: SourceFormState): string {
  return form.name.trim() || (form.preset?.name ?? (form.kind === 'graphql' ? 'GraphQL' : 'Custom connector'));
}

export function sourceFormValid(form: SourceFormState): boolean {
  if (!/^https?:\/\/[^\s]+$/.test(form.url.trim())) return false;
  if (form.auth === 'header' && !form.authHeader.trim()) return false;
  if (form.spaceIds !== null && form.spaceIds.length === 0) return false;
  return true;
}

export interface SourceCreateRequest {
  procedure: string;
  input: Record<string, Object>;
  oauth: boolean;
}

function customMcpInput(form: SourceFormState): Record<string, Object> {
  const config: Record<string, Object> = {};
  config['slug'] = `integration-${newClientNonce().slice(0, 8)}`;
  config['name'] = sourceDisplayName(form);
  config['transport'] = 'streamable_http';
  config['endpoint'] = form.url.trim();
  const secret = form.credential.trim();
  if (form.auth === 'bearer' && secret) config['secret'] = secret;
  if (form.auth === 'header' && secret) {
    const headers: Record<string, Object> = {};
    headers[form.authHeader.trim()] = secret;
    config['headers'] = headers;
  }
  return config;
}

function sourceAuth(form: SourceFormState): Record<string, Object> {
  const auth: Record<string, Object> = {};
  auth['type'] = form.auth === 'header' ? 'header' : form.auth === 'bearer' ? 'bearer' : 'none';
  if (form.auth === 'header') auth['name'] = form.authHeader.trim();
  return auth;
}

export function sourceCreateRequest(form: SourceFormState, organizationName: string): SourceCreateRequest {
  const organization = form.owner === 'organization' && Boolean(organizationName);
  if (form.kind === 'mcp' && (organization || form.preset === null)) {
    const config = customMcpInput(form);
    let procedure = 'mcp/servers/create';
    let input: Record<string, Object> = config;
    if (organization) procedure = 'mcp/servers/createForOrganization';
    else if (form.spaceIds !== null) {
      procedure = 'mcp/servers/createInSpaces';
      const access: Record<string, Object> = {};
      access['allBots'] = form.botIds === null;
      access['botIds'] = form.botIds ?? [];
      input = {};
      input['config'] = config;
      input['spaceIds'] = form.spaceIds;
      input['access'] = access;
    } else if (form.botIds !== null) {
      procedure = 'mcp/servers/createForBots';
      input = {};
      input['config'] = config;
      input['botIds'] = form.botIds;
    }
    return { procedure: procedure, input: input, oauth: form.auth === 'oauth' };
  }
  if (form.auth === 'oauth') {
    return { procedure: 'mcp/servers/create', input: customMcpInput(form), oauth: true };
  }
  const input: Record<string, Object> = {};
  input['kind'] = form.kind;
  input['name'] = sourceDisplayName(form);
  input['source'] = form.url.trim();
  const credential = form.auth !== 'none' ? form.credential.trim() : '';
  if (credential) input['credential'] = credential;
  const config: Record<string, Object> = {};
  if (form.preset !== null) config['preset'] = form.preset.id;
  else if (form.kind === 'api') {
    config['openApi'] = true;
    config['auth'] = sourceAuth(form);
  } else if (form.kind === 'graphql') config['auth'] = sourceAuth(form);
  else {
    config['preset'] = 'custom';
    config['auth'] = sourceAuth(form);
  }
  input['config'] = config;
  return { procedure: 'capabilities/install', input: input, oauth: false };
}

export function availabilitySetInput(kind: string, id: string, allSpaces: boolean,
  spaceIds: string[]): Record<string, Object> {
  const input: Record<string, Object> = {};
  input['kind'] = kind;
  input['id'] = id;
  input['allSpaces'] = allSpaces;
  input['spaceIds'] = spaceIds;
  return input;
}
