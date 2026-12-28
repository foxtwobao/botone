// Authenticated native transport for model-account-protocol.ets. Every request is pinned to the
// server, session and Space captured here; a late answer from another account is never delivered.
import { http } from '@kit.NetworkKit';
import { url } from '@kit.ArkTS';
import { parseJsonObject, requestJson, RPC_TIMEOUT_MS } from '../../../net/http';
import type { HttpResponseView } from '../../../net/http';
import { authHeaders } from '../../../net/rpc';
import { currentApiBase } from '../../../net/server-store';
import { currentSessionGeneration, selectedSpaceId } from '../../../net/session';
import { buildModelAccountRequest, modelAccountErrorCode, parseModelAccountBalance,
  parseModelAccountConfig, parseModelAccountConnect, parseModelAccountRevocation,
  parseModelAccountStatus } from './model-account-protocol';
import type { ModelAccountBalanceView, ModelAccountConfigView, ModelAccountConnectView,
  ModelAccountLimitsView, ModelAccountRequestInput, ModelAccountStatusView } from './model-account-protocol';

const MAX_MODEL_ACCOUNT_RESPONSE_BYTES = 64 * 1024;
const MODEL_ACCOUNT_MUTATION_TIMEOUT_MS = 40_000;

export class ModelAccountClientError extends Error {
  readonly code: string;
  constructor(code: string) {
    super('Model account request failed');
    this.code = code;
  }
}

export class HarmonyModelAccountClient {
  private readonly base: string;
  private readonly generation: number;
  private readonly spaceId: string;

  constructor(spaceId: string = '') {
    this.base = currentApiBase();
    this.generation = currentSessionGeneration();
    this.spaceId = spaceId || selectedSpaceId();
  }

  private requireCurrent(): void {
    if (this.base !== currentApiBase() || this.generation !== currentSessionGeneration()) {
      throw new Error('Account changed');
    }
  }

  private async request(operation: string, input: ModelAccountRequestInput = {}): Promise<Record<string, Object>> {
    const spec = buildModelAccountRequest(operation, input);
    if (spec === null) throw new ModelAccountClientError('unavailable');
    const headers: Record<string, string> = await authHeaders(this.spaceId || null);
    this.requireCurrent();
    headers['origin'] = 'rakazo://';
    const body = spec.body === undefined ? null : JSON.stringify(spec.body);
    if (body !== null) headers['content-type'] = 'application/json';
    let response: HttpResponseView;
    try {
      response = await requestJson(spec.method === 'GET' ? http.RequestMethod.GET : http.RequestMethod.POST,
        `${this.base}/api/model-account/${spec.path}`, headers, body,
        spec.method === 'GET' ? RPC_TIMEOUT_MS : MODEL_ACCOUNT_MUTATION_TIMEOUT_MS,
        MAX_MODEL_ACCOUNT_RESPONSE_BYTES);
    } catch (err) {
      this.requireCurrent();
      if (err instanceof ModelAccountClientError) throw err;
      throw new ModelAccountClientError(spec.method === 'POST' ? 'result_unknown' : 'unavailable');
    }
    this.requireCurrent();
    const value = parseJsonObject(response.body);
    if (response.status < 200 || response.status >= 300) {
      throw new ModelAccountClientError(modelAccountErrorCode(value));
    }
    if (value === null) {
      throw new ModelAccountClientError(spec.method === 'POST' ? 'result_unknown' : 'unavailable');
    }
    return value;
  }

  async config(): Promise<ModelAccountConfigView> {
    const value = parseModelAccountConfig(await this.request('config'));
    if (value === null) throw new ModelAccountClientError('unavailable');
    return value;
  }

  async status(): Promise<ModelAccountStatusView> {
    const initial = parseModelAccountStatus(await this.request('status'));
    if (initial === null) throw new ModelAccountClientError('unavailable');
    if (initial.linked === false || initial.recovery !== 'authorization_unknown') return initial;
    try {
      await this.request('recover');
      const recovered = parseModelAccountStatus(await this.request('status'));
      if (recovered === null) throw new ModelAccountClientError('unavailable');
      return recovered;
    } catch (err) {
      this.requireCurrent();
      if (err instanceof ModelAccountClientError && err.code === 'authorization_required') {
        const required: ModelAccountStatusView = {
          enabled: initial.enabled, connected: initial.connected, recovery: 'authorization_required',
        };
        if (initial.credentialId !== undefined) required.credentialId = initial.credentialId;
        if (initial.linked !== undefined) required.linked = initial.linked;
        if (initial.apiProtocol !== undefined) required.apiProtocol = initial.apiProtocol;
        return required;
      }
      return initial;
    }
  }

  async balance(): Promise<ModelAccountBalanceView> {
    const value = parseModelAccountBalance(await this.request('balance'));
    if (value === null) throw new ModelAccountClientError('unavailable');
    return value;
  }

  async connect(callbackURL?: string): Promise<ModelAccountConnectView> {
    const input: ModelAccountRequestInput = {};
    if (callbackURL !== undefined) input.callbackURL = callbackURL;
    let hostname = '';
    try {
      hostname = url.URL.parseURL(this.base).hostname;
    } catch (err) {
      hostname = '';
    }
    const value = parseModelAccountConnect(await this.request('connect', input), hostname);
    if (value === null) throw new ModelAccountClientError('result_unknown');
    return value;
  }

  async refreshModels(): Promise<void> {
    await this.request('models');
  }

  async settings(apiProtocol: string): Promise<void> {
    const input: ModelAccountRequestInput = { apiProtocol: apiProtocol };
    await this.request('settings', input);
  }

  async saveLimits(credentialId: string, modelId: string, limits: ModelAccountLimitsView): Promise<void> {
    const input: ModelAccountRequestInput = {
      credentialId: credentialId, modelId: modelId, limits: limits,
    };
    await this.request('settings', input);
  }

  async revoke(): Promise<boolean> {
    const connected = parseModelAccountRevocation(await this.request('revoke'));
    if (connected === null) throw new ModelAccountClientError('result_unknown');
    return connected;
  }
}

export function modelAccountClient(spaceId: string = ''): HarmonyModelAccountClient {
  return new HarmonyModelAccountClient(spaceId);
}
