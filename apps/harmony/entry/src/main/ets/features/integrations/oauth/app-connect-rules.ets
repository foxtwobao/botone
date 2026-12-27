// Inline app_connect request construction and bounded RFC 8628 device authorization polling.
import type { AppConnectBlockView } from '../../../thread/block-view';
import type { McpSourcePresetView } from '../../../contract/decode-integrations';
import { connectionLabelFrom } from '../catalog/catalog-rules';

export type AppConnectSend = (procedure: string, input: Record<string, Object>) => Promise<Object>;

export interface AppConnectRequestView {
  procedure: string;
  input: Record<string, Object>;
}

export function appConnectRequest(block: AppConnectBlockView): AppConnectRequestView {
  if (block.organizationConnectionId) {
    const input: Record<string, Object> = {};
    input['connectionId'] = block.organizationConnectionId;
    return { procedure: 'connections/reconnectOrganization', input: input };
  }
  const input: Record<string, Object> = {};
  if (block.connectorId) input['connectorId'] = block.connectorId;
  input['provider'] = block.provider;
  input['displayName'] = connectionLabelFrom(block.name, block.provider);
  return { procedure: 'connections/begin', input: input };
}

export function appConnectedInput(botId: string, threadId: string, block: AppConnectBlockView,
  messageId: string): Record<string, Object> {
  const input: Record<string, Object> = {};
  input['botId'] = botId;
  input['threadId'] = threadId;
  if (messageId) input['messageId'] = messageId;
  if (block.organizationConnectionId) input['organizationConnectionId'] = block.organizationConnectionId;
  if (block.connectorId) input['connectorId'] = block.connectorId;
  input['provider'] = block.provider;
  return input;
}

export interface McpPresetFormState {
  authMode: string;
  hasDeviceFlow: boolean;
  needsUrl: boolean;
  needsToken: boolean;
  needsForm: boolean;
  endpoint: string;
  token: string;
  canSubmit: boolean;
}

export function mcpPresetFormState(preset: McpSourcePresetView | null, endpointUrl: string,
  token: string): McpPresetFormState {
  const authMode = preset === null ? '' : preset.signIn ? 'oauth' : preset.noAuth ? 'none' : 'bearer';
  const hasDeviceFlow = preset?.deviceFlow !== null && preset?.deviceFlow !== undefined;
  const needsUrl = Boolean(preset && !preset.url);
  const needsToken = !hasDeviceFlow && authMode === 'bearer';
  const endpoint = preset ? preset.url || endpointUrl.trim() : '';
  const trimmed = token.trim();
  return {
    authMode: authMode, hasDeviceFlow: hasDeviceFlow, needsUrl: needsUrl, needsToken: needsToken,
    needsForm: needsUrl || needsToken, endpoint: endpoint, token: trimmed,
    canSubmit: (!needsUrl || Boolean(endpoint)) && (!needsToken || Boolean(trimmed)),
  };
}

export function mcpPresetInstallInput(preset: McpSourcePresetView, endpoint: string,
  credential: string): Record<string, Object> {
  const input: Record<string, Object> = {};
  input['kind'] = 'mcp';
  input['name'] = preset.name;
  input['source'] = endpoint;
  if (credential.trim()) input['credential'] = credential.trim();
  const config: Record<string, Object> = {};
  config['preset'] = preset.id;
  input['config'] = config;
  return input;
}

function nullAccountName(): Object {
  const value: Record<string, Object> = JSON.parse('{"addName":null}') as Record<string, Object>;
  return value['addName'];
}

export interface AppConnectAccountRuleInput {
  parentId: string;
  accountId: string;
  missingAccount: boolean;
  explicitAdding: boolean;
  existing: boolean;
  accountName: string;
  editClient: boolean;
  useExisting: boolean;
}

export interface AppConnectAccountRuleState {
  adding: boolean;
  missingName: boolean;
  requestAccountId: string;
  createAccount: boolean;
}

/** useAppConnectAccount: a saved parent signs in directly until Add another is explicitly chosen. */
export function appConnectAccountState(input: AppConnectAccountRuleInput): AppConnectAccountRuleState {
  const adding = !input.accountId && (input.explicitAdding || input.existing);
  const createAccount = adding && !input.editClient && !input.useExisting;
  return {
    adding: adding,
    missingName: (Boolean(input.parentId) && input.missingAccount && !adding)
      || (adding && !input.existing && !input.accountName.trim()),
    requestAccountId: createAccount || input.useExisting ? input.parentId : input.accountId || input.parentId,
    createAccount: createAccount,
  };
}

export interface AppConnectParentStateInput {
  parentId: string;
  boundAccountId: string;
  accountsLoaded: boolean;
  accountsLoading: boolean;
}

export interface AppConnectParentState {
  needsParent: boolean;
  loadingParent: boolean;
  retryParent: boolean;
}

/** Upstream needsParent / loadingParent / retryParent: before the first successful read finishes, never sign in directly. */
export function appConnectParentState(input: AppConnectParentStateInput): AppConnectParentState {
  const needsParent = Boolean(input.parentId) && !input.boundAccountId && !input.accountsLoaded;
  const retryParent = needsParent && !input.accountsLoading;
  return { needsParent, loadingParent: needsParent && !retryParent, retryParent };
}

export function appMcpConnectInput(preset: McpSourcePresetView, endpoint: string,
  block: AppConnectBlockView, botId: string, threadId: string, messageId: string,
  accountId: string, addName: string, editClient: boolean, offerSetup: boolean,
  createAccount: boolean = false): Record<string, Object> {
  const input: Record<string, Object> = {};
  input['name'] = preset.name;
  input['endpoint'] = endpoint;
  input['client'] = 'mobile';
  input['botId'] = botId;
  const card: Record<string, Object> = {};
  card['botId'] = botId;
  card['threadId'] = threadId;
  card['messageId'] = messageId;
  card['appProvider'] = block.provider;
  input['card'] = card;
  if (accountId) {
    const account: Record<string, Object> = {};
    account['id'] = accountId;
    if (createAccount) account['addName'] = addName.trim() ? addName.trim() : nullAccountName();
    else if (addName) account['addName'] = addName;
    if (editClient) account['editClient'] = true;
    input['account'] = account;
  }
  if (offerSetup) input['offerSetup'] = true;
  return input;
}

export function mcpEndpointRequiresOAuthClient(endpoint: string): boolean {
  const match = /^https:\/\/([^\/?#]+)(?:\/[^?#]*)?$/.exec(endpoint.trim());
  if (match === null) return false;
  if (endpoint === 'https://mcp.facebook.com/ads') return true;
  const hosts: string[] = ['gmailmcp.googleapis.com', 'calendarmcp.googleapis.com', 'drivemcp.googleapis.com',
    'docsmcp.googleapis.com', 'sheetsmcp.googleapis.com', 'slidesmcp.googleapis.com', 'tasksmcp.googleapis.com',
    'chatmcp.googleapis.com', 'searchconsole.googleapis.com', 'analyticsdata.googleapis.com',
    'bigquery.googleapis.com', 'mapstools.googleapis.com', 'mcp.slack.com', 'mcp.hubspot.com', 'mcp.asana.com'];
  return hosts.includes(match[1].toLowerCase());
}

export function appPresetCardOnServer(block: AppConnectBlockView, preset: McpSourcePresetView | null,
  botId: string, threadId: string, messageId: string): boolean {
  return block.connectorId === 'mcp_preset' && preset !== null && Boolean(preset.url) && preset.signIn
    && preset.deviceFlow === null && Boolean(botId && threadId && messageId);
}

export interface DeviceFlowState {
  pending: boolean;
  connected: boolean;
  userCode: string;
  verificationUri: string;
  error: string;
}

interface DeviceFlowStart {
  sessionToken: string;
  interval: number;
  expiresIn: number;
}

function record(value: Object | undefined): Record<string, Object> | null {
  return value !== undefined && value !== null && typeof value === 'object' && !Array.isArray(value)
    ? value as Record<string, Object> : null;
}

function text(value: Object | undefined): string {
  return typeof value === 'string' ? value as string : '';
}

function positiveNumber(value: Object | undefined): number {
  return typeof value === 'number' && (value as number) > 0 ? value as number : 0;
}

export type DeviceFlowWait = (milliseconds: number) => Promise<boolean>;

export class DeviceFlowController {
  private send: AppConnectSend;
  private injectedWait: DeviceFlowWait | null;
  private generation: number = 0;
  private listeners: Set<() => void> = new Set<() => void>();
  private timer: number = -1;
  private wake: ((completed: boolean) => void) | null = null;
  private run: Promise<boolean> | null = null;
  private state: DeviceFlowState = { pending: false, connected: false, userCode: '', verificationUri: '', error: '' };

  constructor(send: AppConnectSend, wait: DeviceFlowWait | null = null) {
    this.send = send;
    this.injectedWait = wait;
  }

  snapshot(): DeviceFlowState {
    return this.state;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  private publish(state: DeviceFlowState): void {
    this.state = state;
    for (const listener of this.listeners) listener();
  }

  async begin(presetId: string): Promise<boolean> {
    if (this.state.pending) return false;
    this.cancelTimer();
    const generation = ++this.generation;
    this.publish({ pending: true, connected: false, userCode: '', verificationUri: '', error: '' });
    try {
      const body: Record<string, Object> = {};
      body['presetId'] = presetId;
      const started = record(await this.send('capabilities/deviceFlow/begin', body));
      if (generation !== this.generation) return false;
      const sessionToken = text(started?.['sessionToken']);
      const userCode = text(started?.['userCode']);
      const verificationUri = text(started?.['verificationUri']);
      const start: DeviceFlowStart = {
        sessionToken: sessionToken, interval: positiveNumber(started?.['interval']),
        expiresIn: positiveNumber(started?.['expiresIn']),
      };
      if (!sessionToken || !userCode || !verificationUri.startsWith('https://') || !start.interval || !start.expiresIn) {
        throw new Error('oauth_invalid');
      }
      this.publish({ pending: true, connected: false, userCode: userCode, verificationUri: verificationUri, error: '' });
      this.run = this.poll(generation, start);
      return true;
    } catch (error) {
      if (generation !== this.generation) return false;
      this.publish({
        pending: false, connected: false, userCode: '', verificationUri: '',
        error: error instanceof Error ? error.message : 'oauth_invalid',
      });
      return false;
    }
  }

  private async poll(generation: number, start: DeviceFlowStart): Promise<boolean> {
    let interval = Math.max(5000, start.interval * 1000);
    const deadline = Date.now() + Math.max(30, start.expiresIn) * 1000;
    while (generation === this.generation && Date.now() < deadline) {
      if (!await this.delay(interval)) return false;
      if (generation !== this.generation) return false;
      try {
        const input: Record<string, Object> = {};
        input['sessionToken'] = start.sessionToken;
        const result = record(await this.send('capabilities/deviceFlow/poll', input));
        if (generation !== this.generation) return false;
        const status = text(result?.['status']);
        if (status === 'connected') {
          this.publish({ pending: false, connected: true, userCode: '', verificationUri: '', error: '' });
          return true;
        }
        if (status === 'expired' || status === 'denied') {
          this.publish({ pending: false, connected: false, userCode: '', verificationUri: '', error: status });
          return false;
        }
        if (status === 'slow_down') {
          const next = positiveNumber(result?.['interval']);
          interval = next ? Math.max(interval, next * 1000) : interval + 5000;
        } else if (status !== 'pending') throw new Error('oauth_invalid');
      } catch (error) {
        if (error instanceof Error && error.message === 'oauth_invalid') {
          this.publish({ pending: false, connected: false, userCode: '', verificationUri: '', error: error.message });
          return false;
        }
        // A transient transport failure is retried inside the provider's expiry window.
      }
    }
    if (generation !== this.generation) return false;
    this.publish({ pending: false, connected: false, userCode: '', verificationUri: '', error: 'expired' });
    return false;
  }

  private delay(milliseconds: number): Promise<boolean> {
    if (this.injectedWait !== null) return this.injectedWait(milliseconds);
    return new Promise<boolean>((resolve: (value: boolean) => void): void => {
      this.wake = resolve;
      this.timer = setTimeout((): void => {
        this.timer = -1;
        this.wake = null;
        resolve(true);
      }, milliseconds) as number;
    });
  }

  private cancelTimer(): void {
    if (this.timer >= 0) clearTimeout(this.timer);
    this.timer = -1;
    const wake = this.wake;
    this.wake = null;
    if (wake !== null) wake(false);
  }

  settled(): Promise<boolean> {
    return this.run ?? Promise.resolve(this.state.connected);
  }

  cancel(): void {
    this.generation += 1;
    this.cancelTimer();
    this.publish({ pending: false, connected: false, userCode: '', verificationUri: '', error: '' });
  }
}
