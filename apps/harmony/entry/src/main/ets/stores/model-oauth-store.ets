// Model subscription sign-in: browser handoff, pasted/device codes, bounded polling and cancellation.
import { rpc, captureContext } from '../net/rpc';
import type { RpcContext } from '../net/rpc';
import { RpcError, errorText, isServerUnreachable } from '../net/errors';
import { RequestCancellation } from '../net/request-cancellation';
import { decodeModelCredential, decodeOAuthBegin, decodeOAuthCompletion } from '../contract/decode-models';
import type { ModelCredentialView, ModelOAuthBeginView } from '../contract/decode-models';
import { t } from '../i18n/i18n';
import { clampCatalogThinkingLevel } from '../features/models/settings/model-settings-form';

export interface ModelOAuthStart {
  provider: string;
  modelId: string;
  label: string;
  thinkingLevel: string | null;
  thinkingLevels?: string[];
  makeDefault: boolean;
  scope: string;
  credentialId: string | null;
  spaceId?: string;
  onSaved: (credential: ModelCredentialView) => Promise<void>;
}

@ObservedV2
export class ModelOAuthStore {
  @Trace oauth: ModelOAuthBeginView | null = null;
  @Trace pending: boolean = false;
  @Trace pasteCode: string = '';
  @Trace error: string = '';
  @Trace pageOpen: boolean = false;
  private generation: number = 0;
  private activeLoginId: string = '';
  private activeSpaceId: string = '';
  private cancellation: RequestCancellation | null = null;
  private pollTimer: number = -1;
  private pollResolve: ((continueWaiting: boolean) => void) | null = null;

  private async context(spaceId: string | undefined): Promise<RpcContext> {
    return captureContext(spaceId ? spaceId : null);
  }

  private wakePoll(continueWaiting: boolean): void {
    if (this.pollTimer >= 0) clearTimeout(this.pollTimer);
    this.pollTimer = -1;
    const resolve = this.pollResolve;
    this.pollResolve = null;
    if (resolve !== null) resolve(continueWaiting);
  }

  private pause(): Promise<boolean> {
    return new Promise<boolean>((resolve: (continueWaiting: boolean) => void): void => {
      this.pollResolve = resolve;
      this.pollTimer = setTimeout((): void => {
        this.pollTimer = -1;
        this.pollResolve = null;
        resolve(true);
      }, 5000);
    });
  }

  /** Cancels local work immediately; the remote best-effort cancel cannot resurrect this attempt. */
  cancel(reason: string = 'cancelled'): void {
    const loginId = this.activeLoginId;
    const spaceId = this.activeSpaceId;
    ++this.generation;
    this.cancellation?.cancel();
    this.cancellation = null;
    this.wakePoll(false);
    this.oauth = null;
    this.pending = false;
    this.pasteCode = '';
    this.pageOpen = false;
    this.activeLoginId = '';
    this.activeSpaceId = '';
    if (loginId) void this.cancelRemote(loginId, spaceId, reason);
  }

  private async cancelRemote(loginId: string, spaceId: string, reason: string): Promise<boolean> {
    const body: Record<string, Object> = {};
    body['loginId'] = loginId;
    body['reason'] = reason;
    try {
      await rpc('models/cancelOAuth', body, { context: await this.context(spaceId) });
      return true;
    } catch (err) {
      // Cancellation is best effort: the server expires an abandoned attempt independently.
      return false;
    }
  }

  markPageOpen(open: boolean): void {
    this.pageOpen = open;
  }

  clearError(): void {
    this.error = '';
  }

  async start(input: ModelOAuthStart): Promise<boolean> {
    this.cancel('replaced');
    this.error = '';
    this.pending = true;
    const generation = this.generation;
    const cancellation = new RequestCancellation();
    this.cancellation = cancellation;
    const body: Record<string, Object> = {};
    body['provider'] = input.provider;
    body['modelId'] = input.modelId;
    body['makeDefault'] = input.makeDefault;
    body['scope'] = input.scope;
    body['label'] = input.label;
    body['codePage'] = true;
    body['surface'] = 'harmony';
    const level = clampCatalogThinkingLevel(input.thinkingLevel, input.thinkingLevels);
    body['thinkingLevel'] = level === null ? this.nullValue('thinkingLevel') : level;
    body['credentialId'] = input.credentialId === null ? this.nullValue('credentialId')
      : input.credentialId;
    try {
      const context = await this.context(input.spaceId);
      const oauth = decodeOAuthBegin(await rpc('models/beginOAuth', body,
        { context: context, cancellation: cancellation, timeoutMs: 60_000 }));
      if (oauth === null) throw new RpcError('Unexpected response from the server');
      if (generation !== this.generation) return false;
      this.oauth = oauth;
      this.activeLoginId = oauth.loginId;
      this.activeSpaceId = input.spaceId ?? '';
      if (oauth.mode === 'device-code') {
        void this.pollAndFinish(oauth, input, generation, cancellation);
      } else {
        this.pending = false;
      }
      return true;
    } catch (err) {
      if (generation === this.generation) {
        this.pending = false;
        this.error = errorText(err instanceof RpcError ? err : null, t('Could not start sign-in'));
      }
      return false;
    }
  }

  private nullValue(key: string): Object {
    const values: Record<string, Object> = JSON.parse(`{"${key}":null}`) as Record<string, Object>;
    return values[key];
  }

  async submitCode(input: ModelOAuthStart): Promise<void> {
    const login = this.oauth;
    const code = this.pasteCode.trim();
    if (login === null || login.mode !== 'auth-url' || !code || this.pending) return;
    const generation = this.generation;
    const cancellation = this.cancellation;
    if (cancellation === null) return;
    this.pending = true;
    this.error = '';
    this.pasteCode = '';
    const body: Record<string, Object> = {};
    body['loginId'] = login.loginId;
    body['code'] = code;
    try {
      await rpc('models/submitOAuthCode', body,
        { context: await this.context(input.spaceId), cancellation: cancellation, timeoutMs: 60_000 });
      await this.waitUntilReady(login, input.spaceId, generation, cancellation);
      await this.finish(login, input, generation, cancellation);
    } catch (err) {
      if (generation === this.generation) {
        this.pending = false;
        this.pasteCode = code;
        this.error = errorText(err instanceof RpcError ? err : null, t('Could not finish sign-in'));
      }
    }
  }

  private async pollAndFinish(login: ModelOAuthBeginView, input: ModelOAuthStart,
    generation: number, cancellation: RequestCancellation): Promise<void> {
    try {
      await this.waitUntilReady(login, input.spaceId, generation, cancellation);
      await this.finish(login, input, generation, cancellation);
    } catch (err) {
      if (generation === this.generation) {
        this.pending = false;
        this.error = errorText(err instanceof RpcError ? err : null, t('Could not finish sign-in'));
      }
    }
  }

  private async waitUntilReady(login: ModelOAuthBeginView, spaceId: string | undefined,
    generation: number, cancellation: RequestCancellation): Promise<void> {
    const deadline = Date.now() + login.expiresInSeconds * 1000 + 60_000;
    for (;;) {
      if (generation !== this.generation) throw new RpcError('REQUEST_CANCELLED');
      if (Date.now() >= deadline) throw new RpcError(t('This code expired. Start again.'));
      const body: Record<string, Object> = {};
      body['loginId'] = login.loginId;
      try {
        const result = decodeOAuthCompletion(await rpc('models/completeOAuth', body,
          { context: await this.context(spaceId), cancellation: cancellation, timeoutMs: 15_000 }));
        if (result === null) throw new RpcError('Unexpected response from the server');
        if (result.status === 'ready') return;
        if (result.status === 'error') throw new RpcError(result.error ?? t('Could not finish sign-in'));
      } catch (err) {
        if (generation !== this.generation) throw err as Error;
        const failure = err instanceof RpcError ? err : null;
        if (failure === null || !isServerUnreachable(failure)) throw err as Error;
        // A failed status read does not mean the provider sign-in itself failed.
      }
      if (!await this.pause()) throw new RpcError('REQUEST_CANCELLED');
    }
  }

  private async finish(login: ModelOAuthBeginView, input: ModelOAuthStart,
    generation: number, cancellation: RequestCancellation): Promise<void> {
    const body: Record<string, Object> = {};
    body['loginId'] = login.loginId;
    const saved = decodeModelCredential(await rpc('models/finishOAuth', body,
      { context: await this.context(input.spaceId), cancellation: cancellation, timeoutMs: 60_000 }));
    if (saved === null) throw new RpcError('Unexpected response from the server');
    if (generation !== this.generation) return;
    await input.onSaved(saved);
    if (generation !== this.generation) return;
    this.oauth = null;
    this.activeLoginId = '';
    this.activeSpaceId = '';
    this.cancellation = null;
    this.pending = false;
    this.pageOpen = false;
    this.pasteCode = '';
  }
}

export const modelOAuthStore: ModelOAuthStore = new ModelOAuthStore();
