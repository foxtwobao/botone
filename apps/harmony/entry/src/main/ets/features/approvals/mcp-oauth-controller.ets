// Pre-registered MCP OAuth clients and the browser attempt lifecycle. Kept free of ArkUI so the
// callback, cancellation and save/retry transitions can be checked against the real RPC schemas.
export const MCP_OAUTH_CLIENT_REQUIRED = 'MCP_OAUTH_CLIENT_REQUIRED';
export const MCP_OAUTH_DENIED = 'oauth_denied';
export const MCP_OAUTH_INVALID = 'oauth_invalid';
export const MCP_OAUTH_NOT_REQUESTED = 'authorization_not_requested';

export interface McpOAuthServerView {
  id: string;
  slug: string;
  name: string;
  description: string;
  transport: string;
  endpoint: string;
  headerKeys: string[];
  enabled: boolean;
  verbatimResults: boolean;
  oauthClientId: string;
  oauthAuthorizationServer: string;
  oauthRedirectUri: string;
  revision: number;
  manageable: boolean;
}

export interface McpOAuthSetupResult {
  server: McpOAuthServerView | null;
  readOnly: boolean;
}

export interface McpOAuthClientValues {
  clientId: string;
  clientSecret: string;
  scope: string;
  authorizationParams: string;
}

export interface McpOAuthState {
  pending: boolean;
  open: boolean;
  authorizationUrl: string;
  sessionId: string;
  error: string;
  setup: McpOAuthServerView | null;
  setupReadOnly: boolean;
}

export type McpOAuthSend = (procedure: string, input: Record<string, Object>) => Promise<Object>;
export type McpOAuthApprove = () => Promise<boolean>;
export type McpOAuthLoadSetup = (error: Object) => Promise<McpOAuthSetupResult>;
export type McpOAuthNotRequested = 'approve' | 'error' | 'ignore';

function record(value: Object | undefined): Record<string, Object> | null {
  return value !== undefined && value !== null && typeof value === 'object' && !Array.isArray(value)
    ? value as Record<string, Object> : null;
}

function text(value: Object | undefined): string {
  return typeof value === 'string' ? value as string : '';
}

function strings(value: Object | undefined): string[] {
  if (!Array.isArray(value)) return [];
  return (value as Object[]).filter((item: Object): boolean => typeof item === 'string')
    .map((item: Object): string => item as string);
}

export function mcpErrorCode(error: Object): string {
  return text((error as Record<string, Object>)['code']);
}

function errorMessage(error: Object): string {
  return error instanceof Error ? error.message : MCP_OAUTH_INVALID;
}

export function decodeMcpServer(value: Object | undefined): McpOAuthServerView | null {
  const source = record(value);
  if (source === null) return null;
  const id = text(source['id']);
  const slug = text(source['slug']);
  const name = text(source['name']);
  const endpoint = text(source['endpoint']);
  const transport = text(source['transport']);
  const revision = source['revision'];
  if (!id || !slug || !name || !endpoint || (transport !== 'streamable_http' && transport !== 'sse')
    || typeof revision !== 'number' || revision <= 0) return null;
  return {
    id: id,
    slug: slug,
    name: name,
    description: text(source['description']),
    transport: transport,
    endpoint: endpoint,
    headerKeys: strings(source['headerKeys']),
    enabled: source['enabled'] !== false,
    verbatimResults: source['verbatimResults'] === true,
    oauthClientId: text(source['oauthClientId']),
    oauthAuthorizationServer: text(source['oauthAuthorizationServer']),
    oauthRedirectUri: text(source['oauthRedirectUri']),
    revision: revision as number,
    manageable: source['manageable'] !== false,
  };
}

export function decodeMcpServers(value: Object | undefined): McpOAuthServerView[] {
  if (!Array.isArray(value)) return [];
  const servers: McpOAuthServerView[] = [];
  for (const item of value as Object[]) {
    const server = decodeMcpServer(item);
    if (server !== null) servers.push(server);
  }
  return servers;
}

/** Mirrors mcpApprovalSetup: only the matching, manageable server can open the inline form. */
export function mcpApprovalSetup(error: Object, serverId: string, endpoint: string,
  servers: McpOAuthServerView[]): McpOAuthSetupResult {
  if (mcpErrorCode(error) !== MCP_OAUTH_CLIENT_REQUIRED) return { server: null, readOnly: false };
  const server = servers.find((candidate: McpOAuthServerView): boolean => candidate.id === serverId);
  if (server === undefined || server.endpoint !== endpoint) return { server: null, readOnly: false };
  return server.manageable ? { server: server, readOnly: false } : { server: null, readOnly: true };
}

/** The full remote-server edit pins the shown revision and blanks stored headers to keep them. */
export function mcpOAuthClientUpdateInput(server: McpOAuthServerView,
  values: McpOAuthClientValues): Record<string, Object> {
  const oauthClient: Record<string, Object> = {};
  oauthClient['clientId'] = values.clientId.trim();
  if (values.clientSecret) oauthClient['clientSecret'] = values.clientSecret;
  if (values.scope.trim()) oauthClient['scope'] = values.scope.trim();
  if (values.authorizationParams.trim()) {
    oauthClient['authorizationParams'] = values.authorizationParams.trim();
  }
  const headers: Record<string, Object> = {};
  for (const key of server.headerKeys) headers[key] = '';
  const config: Record<string, Object> = {};
  config['slug'] = server.slug;
  config['name'] = server.name;
  config['description'] = server.description;
  config['enabled'] = server.enabled;
  config['verbatimResults'] = server.verbatimResults;
  config['transport'] = server.transport;
  config['endpoint'] = server.endpoint;
  config['headers'] = headers;
  config['oauthClient'] = oauthClient;
  const input: Record<string, Object> = {};
  input['id'] = server.id;
  input['config'] = config;
  input['expectedRevision'] = server.revision;
  return input;
}

/** One generation owns the browser session; cancel makes every later callback a no-op. */
export class McpOAuthController {
  private send: McpOAuthSend;
  private approve: McpOAuthApprove;
  private loadSetup: McpOAuthLoadSetup;
  private generation: number = 0;
  private listeners: Set<() => void> = new Set<() => void>();
  private state: McpOAuthState = { pending: false, open: false, authorizationUrl: '', sessionId: '',
    error: '', setup: null, setupReadOnly: false };

  constructor(send: McpOAuthSend, approve: McpOAuthApprove, loadSetup: McpOAuthLoadSetup) {
    this.send = send;
    this.approve = approve;
    this.loadSetup = loadSetup;
  }

  snapshot(): McpOAuthState {
    return this.state;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  private publish(pending: boolean, open: boolean, authorizationUrl: string, sessionId: string,
    error: string, setup: McpOAuthServerView | null = this.state.setup,
    setupReadOnly: boolean = this.state.setupReadOnly): void {
    this.state = { pending: pending, open: open, authorizationUrl: authorizationUrl, sessionId: sessionId,
      error: error, setup: setup, setupReadOnly: setupReadOnly };
    for (const listener of this.listeners) listener();
  }

  async begin(input: Record<string, Object>,
    onAuthorizationNotRequested: McpOAuthNotRequested = 'approve'): Promise<boolean> {
    if (this.state.pending) return false;
    const generation = ++this.generation;
    this.publish(true, false, '', '', '', this.state.setup, false);
    try {
      const result = record(await this.send('mcp/oauth/begin', input));
      if (generation !== this.generation) return false;
      const status = text(result?.['status']);
      if (status === MCP_OAUTH_NOT_REQUESTED && onAuthorizationNotRequested === 'error') {
        throw new Error(MCP_OAUTH_NOT_REQUESTED);
      }
      if (status === MCP_OAUTH_NOT_REQUESTED && onAuthorizationNotRequested === 'ignore') {
        this.publish(false, false, '', '', '');
        return true;
      }
      if (status === 'already_connected' || status === MCP_OAUTH_NOT_REQUESTED) {
        const approved = await this.approve();
        if (generation !== this.generation) return false;
        this.publish(false, false, '', '', '');
        return approved;
      }
      const authorizationUrl = text(result?.['authorizationUrl']);
      const sessionId = text(result?.['sessionId']);
      if (status !== 'authorization_required' || !authorizationUrl || !sessionId) {
        throw new Error(MCP_OAUTH_INVALID);
      }
      this.publish(false, true, authorizationUrl, sessionId, '');
      return true;
    } catch (error) {
      if (generation !== this.generation) return false;
      if (mcpErrorCode(error as Object) === MCP_OAUTH_CLIENT_REQUIRED) {
        try {
          const setup = await this.loadSetup(error as Object);
          if (generation !== this.generation) return false;
          this.publish(false, false, '', '', '', setup.server, setup.readOnly);
        } catch (setupError) {
          if (generation === this.generation) {
            this.publish(false, false, '', '', errorMessage(setupError as Object), null, false);
          }
        }
      } else {
        const message = errorMessage(error as Object);
        this.publish(false, false, '', '', message === MCP_OAUTH_INVALID ? MCP_OAUTH_INVALID : message);
      }
      return false;
    }
  }

  /** Adopts an authorization session started by mcp/servers/connect on an app_connect card. */
  adopt(sessionId: string, authorizationUrl: string): boolean {
    if (this.state.pending || !sessionId || !authorizationUrl) return false;
    this.generation += 1;
    this.publish(false, true, authorizationUrl, sessionId, '', null, false);
    return true;
  }

  /** Consumes one main-frame callback. State is checked before any completion RPC is sent. */
  async callback(code: string, state: string, error: string, errorDescription: string): Promise<boolean> {
    if (!this.state.open || this.state.pending || !this.state.sessionId) return false;
    const generation = this.generation;
    const sessionId = this.state.sessionId;
    this.publish(true, false, '', sessionId, '');
    if (state !== sessionId) {
      this.publish(false, false, '', '', MCP_OAUTH_INVALID);
      return false;
    }
    if (!code) {
      if (!error || error === 'access_denied') {
        this.publish(false, false, '', '', error === 'access_denied' ? MCP_OAUTH_DENIED : '');
      } else {
        this.publish(false, false, '', '', errorDescription || MCP_OAUTH_INVALID);
      }
      return false;
    }
    try {
      const input: Record<string, Object> = {};
      input['sessionId'] = sessionId;
      input['code'] = code;
      input['state'] = state;
      const completed = record(await this.send('mcp/oauth/complete', input));
      if (generation !== this.generation) return false;
      const cardError = text(completed?.['cardError']);
      if (cardError) throw new Error(cardError);
      const approved = await this.approve();
      if (generation !== this.generation) return false;
      this.publish(false, false, '', '', '');
      return approved;
    } catch (completionError) {
      if (generation === this.generation) {
        this.publish(false, false, '', '', errorMessage(completionError as Object));
      }
      return false;
    }
  }

  /** Saves the client at the shown revision, then starts a fresh browser attempt. */
  async saveAndBegin(updateInput: Record<string, Object>, beginInput: Record<string, Object>,
    onAuthorizationNotRequested: McpOAuthNotRequested = 'approve'): Promise<boolean> {
    if (this.state.pending) return false;
    const generation = ++this.generation;
    this.publish(true, false, '', '', '');
    try {
      const saved = decodeMcpServer(await this.send('mcp/servers/update', updateInput));
      if (generation !== this.generation) return false;
      this.publish(false, false, '', '', '', saved ?? this.state.setup, false);
      return await this.begin(beginInput, onAuthorizationNotRequested);
    } catch (error) {
      if (generation === this.generation) {
        this.publish(false, false, '', '', errorMessage(error as Object));
      }
      return false;
    }
  }

  clearSetup(): void {
    if (!this.state.pending) this.publish(false, false, '', '', '', null, false);
  }

  cancel(): void {
    this.generation += 1;
    this.publish(false, false, '', '', '');
  }
}
