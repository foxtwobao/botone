// Wire protocol for /api/model-account, ported from core/models/model-account-client.ts and
// contracts/model-account.ts. Builders stay pure so the real core client can differential-test them.
import { url } from '@kit.ArkTS';
import { asRecord, readBoolean, readString } from '../../../contract/decode';

export interface ModelAccountNavigationTarget {
  homeUrl: string;
  rechargeUrl: string;
}

export interface ModelAccountNavigationChannel extends ModelAccountNavigationTarget {
  channel: string;
}

export interface ModelAccountNavigationView {
  cookieName: string;
  defaults: ModelAccountNavigationTarget;
  channels: ModelAccountNavigationChannel[];
  productHosts: string[];
}

export interface ModelAccountConfigView {
  enabled: boolean;
  modelAccountOnly?: boolean;
  serviceName?: string;
  navigation?: ModelAccountNavigationView;
}

export interface ModelAccountStatusView {
  enabled: boolean;
  connected: boolean;
  credentialId?: string;
  linked?: boolean;
  apiProtocol?: string;
  recovery?: string;
}

export interface ModelAccountBalanceView {
  amount: string;
  unit: string;
}

export interface ModelAccountConnectView {
  connected: boolean;
  url?: string;
}

export interface ModelAccountLimitsView {
  reasoning?: boolean | null;
  thinkingLevel?: string | null;
  contextWindow?: number;
  maxTokens?: number;
}

export interface ModelAccountRequestInput {
  callbackURL?: string;
  apiProtocol?: string;
  credentialId?: string;
  modelId?: string;
  limits?: ModelAccountLimitsView;
}

export interface ModelAccountRequestSpec {
  method: string;
  path: string;
  body?: Record<string, Object>;
}

export const MODEL_ACCOUNT_ERROR_CODES: string[] = [
  'link_required', 'authorization_required', 'result_unknown', 'login_required', 'forbidden',
  'disabled', 'unavailable',
];
export const MODEL_ACCOUNT_RECOVERY: string[] = [
  'authorization_required', 'authorization_pending', 'authorization_unknown', 'revocation_unknown',
];

function has(record: Record<string, Object>, key: string): boolean {
  return Object.keys(record).includes(key);
}

function optionalBoolean(record: Record<string, Object>, key: string): boolean | null | undefined {
  if (!has(record, key)) return undefined;
  return readBoolean(record, key);
}

function optionalString(record: Record<string, Object>, key: string): string | null | undefined {
  if (!has(record, key)) return undefined;
  return readString(record, key);
}

function httpsLink(value: string): boolean {
  try {
    const parsed = url.URL.parseURL(value);
    return parsed.protocol === 'https:' && !parsed.username && !parsed.password;
  } catch (err) {
    return false;
  }
}

function loopback(hostname: string): boolean {
  const host = hostname.toLowerCase();
  return host === 'localhost' || host === '127.0.0.1' || host === '[::1]' || host === '::1'
    || host.endsWith('.localhost') || /^127\.\d+\.\d+\.\d+$/.test(host);
}

/** HTTPS, loopback HTTP, or HTTP on the page's own host, exactly like the shared connect schema. */
export function isModelAccountConnectLink(value: string, pageHostname?: string): boolean {
  try {
    const parsed = url.URL.parseURL(value);
    if (parsed.username || parsed.password) return false;
    if (parsed.protocol === 'https:') return true;
    return parsed.protocol === 'http:' && (loopback(parsed.hostname)
      || (pageHostname !== undefined && parsed.hostname.toLowerCase() === pageHostname.toLowerCase()));
  } catch (err) {
    return false;
  }
}

/** External navigation never accepts a script or custom-scheme destination. */
export function safeModelAccountExternalUrl(value: string): boolean {
  try {
    const parsed = url.URL.parseURL(value);
    return (parsed.protocol === 'https:' || parsed.protocol === 'http:')
      && !parsed.username && !parsed.password;
  } catch (err) {
    return false;
  }
}

function navigationTarget(value: Object | null | undefined): ModelAccountNavigationTarget | null {
  const record = asRecord(value);
  if (record === null) return null;
  const homeUrl = readString(record, 'homeUrl');
  const rechargeUrl = readString(record, 'rechargeUrl');
  if (homeUrl === null || rechargeUrl === null || !httpsLink(homeUrl) || !httpsLink(rechargeUrl)) {
    return null;
  }
  const target: ModelAccountNavigationTarget = { homeUrl: homeUrl, rechargeUrl: rechargeUrl };
  return target;
}

function stringArray(value: Object | null | undefined): string[] | null {
  if (value === undefined) return [];
  if (!Array.isArray(value)) return null;
  const result: string[] = [];
  for (const item of value as Object[]) {
    if (typeof item !== 'string') return null;
    result.push(item as string);
  }
  return result;
}

function navigation(value: Object | null | undefined): ModelAccountNavigationView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const cookieName = readString(record, 'cookieName');
  const defaults = navigationTarget(record['defaults']);
  const productHosts = stringArray(record['productHosts']);
  if (cookieName === null || defaults === null || productHosts === null) return null;
  const rawChannels = record['channels'];
  if (rawChannels !== undefined && !Array.isArray(rawChannels)) return null;
  const channels: ModelAccountNavigationChannel[] = [];
  for (const item of (rawChannels ?? []) as Object[]) {
    const channelRecord = asRecord(item);
    if (channelRecord === null) return null;
    const channel = readString(channelRecord, 'channel');
    const target = navigationTarget(channelRecord);
    if (channel === null || target === null) return null;
    const entry: ModelAccountNavigationChannel = {
      channel: channel, homeUrl: target.homeUrl, rechargeUrl: target.rechargeUrl,
    };
    channels.push(entry);
  }
  const view: ModelAccountNavigationView = {
    cookieName: cookieName, defaults: defaults, channels: channels, productHosts: productHosts,
  };
  return view;
}

export function parseModelAccountConfig(value: Object | null | undefined): ModelAccountConfigView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const enabled = readBoolean(record, 'enabled');
  if (enabled === null) return null;
  const accountOnly = optionalBoolean(record, 'modelAccountOnly');
  if (accountOnly === null) return null;
  const config: ModelAccountConfigView = { enabled: enabled };
  if (accountOnly !== undefined) config.modelAccountOnly = accountOnly;
  if (!enabled) return config;
  const serviceName = optionalString(record, 'serviceName');
  if (serviceName === null) return null;
  if (serviceName !== undefined) {
    const trimmed = serviceName.trim();
    if (!trimmed || trimmed.length > 80) return null;
    config.serviceName = trimmed;
  }
  if (has(record, 'navigation')) {
    const parsed = navigation(record['navigation']);
    if (parsed === null) return null;
    config.navigation = parsed;
  }
  return config;
}

export function parseModelAccountStatus(value: Object | null | undefined): ModelAccountStatusView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const enabled = readBoolean(record, 'enabled');
  const connected = readBoolean(record, 'connected');
  if (enabled === null || connected === null) return null;
  const status: ModelAccountStatusView = { enabled: enabled, connected: connected };
  const credentialId = optionalString(record, 'credentialId');
  const linked = optionalBoolean(record, 'linked');
  const apiProtocol = optionalString(record, 'apiProtocol');
  const recovery = optionalString(record, 'recovery');
  if (credentialId === null || linked === null || apiProtocol === null || recovery === null) return null;
  if (apiProtocol !== undefined && apiProtocol !== 'chat-completions' && apiProtocol !== 'responses') {
    return null;
  }
  if (recovery !== undefined && !MODEL_ACCOUNT_RECOVERY.includes(recovery)) return null;
  if (credentialId !== undefined) status.credentialId = credentialId;
  if (linked !== undefined) status.linked = linked;
  if (apiProtocol !== undefined) status.apiProtocol = apiProtocol;
  if (recovery !== undefined) status.recovery = recovery;
  return status;
}

export function parseModelAccountBalance(value: Object | null | undefined): ModelAccountBalanceView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const amount = readString(record, 'amount');
  const unit = readString(record, 'unit');
  if (amount === null || unit === null || !/^-?\d+\.\d{2}$/.test(amount)
    || !['USD', 'CNY', 'QUOTA'].includes(unit)) return null;
  const balance: ModelAccountBalanceView = { amount: amount, unit: unit };
  return balance;
}

export function parseModelAccountConnect(value: Object | null | undefined,
  pageHostname?: string): ModelAccountConnectView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const connected = readBoolean(record, 'connected');
  if (connected === null) return null;
  const result: ModelAccountConnectView = { connected: connected };
  const target = optionalString(record, 'url');
  if (target === null) return null;
  if (target !== undefined) {
    if (!isModelAccountConnectLink(target, pageHostname)) return null;
    result.url = target;
  }
  return result;
}

export function parseModelAccountRevocation(value: Object | null | undefined): boolean | null {
  const record = asRecord(value);
  return record === null ? null : readBoolean(record, 'connected');
}

function nullField(key: string): Object {
  const values: Record<string, Object> = JSON.parse(`{"${key}":null}`) as Record<string, Object>;
  return values[key];
}

function limitsBody(limits: ModelAccountLimitsView): Record<string, Object> {
  const body: Record<string, Object> = {};
  if (limits.reasoning !== undefined) {
    body['reasoning'] = limits.reasoning === null ? nullField('reasoning') : limits.reasoning;
  }
  if (limits.thinkingLevel !== undefined) {
    body['thinkingLevel'] = limits.thinkingLevel === null ? nullField('thinkingLevel') : limits.thinkingLevel;
  }
  if (limits.contextWindow !== undefined) body['contextWindow'] = limits.contextWindow;
  if (limits.maxTokens !== undefined) body['maxTokens'] = limits.maxTokens;
  return body;
}

/** One of the eight core-client operations; no query parameters exist in this protocol. */
export function buildModelAccountRequest(operation: string,
  input: ModelAccountRequestInput = {}): ModelAccountRequestSpec | null {
  if (operation === 'config' || operation === 'status' || operation === 'balance') {
    const request: ModelAccountRequestSpec = { method: 'GET', path: operation };
    return request;
  }
  if (operation === 'recover' || operation === 'models' || operation === 'revoke') {
    const request: ModelAccountRequestSpec = { method: 'POST', path: operation };
    return request;
  }
  if (operation === 'connect') {
    const body: Record<string, Object> = {};
    if (input.callbackURL !== undefined) body['callbackURL'] = input.callbackURL;
    const request: ModelAccountRequestSpec = { method: 'POST', path: 'connect', body: body };
    return request;
  }
  if (operation === 'settings') {
    const body: Record<string, Object> = {};
    if (input.apiProtocol === 'chat-completions' || input.apiProtocol === 'responses') {
      body['apiProtocol'] = input.apiProtocol;
    } else if (input.credentialId && input.modelId && input.limits !== undefined) {
      body['credentialId'] = input.credentialId;
      body['modelId'] = input.modelId;
      body['limits'] = limitsBody(input.limits);
    } else {
      return null;
    }
    const request: ModelAccountRequestSpec = { method: 'POST', path: 'settings', body: body };
    return request;
  }
  return null;
}

export function modelAccountErrorCode(value: Object | null | undefined): string {
  const record = asRecord(value);
  const code = record === null ? null : readString(record, 'error');
  return code !== null && MODEL_ACCOUNT_ERROR_CODES.includes(code) ? code : 'unavailable';
}

/** Mobile passes no cookies or product hostname, so only the server-provided defaults apply. */
export function resolveModelAccountNavigation(config: ModelAccountConfigView): ModelAccountNavigationTarget | null {
  return config.enabled && config.navigation !== undefined ? config.navigation.defaults : null;
}
