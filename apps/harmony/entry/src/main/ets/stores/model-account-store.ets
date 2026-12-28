// Model-account screen and route-policy state. Deployment config is cached per server/session like
// Expo's query key; every guard and foreground showing revalidates it. Status and balance never poll.
import { t } from '../i18n/i18n';
import { currentApiBase } from '../net/server-store';
import { currentSessionGeneration, selectedSpaceId } from '../net/session';
import { ModelAccountConfigCache, KeyedSingleFlight } from '../features/models/account/model-account-cache';
import type { ModelAccountConfigListener } from '../features/models/account/model-account-cache';
import { continueWithSsoLink } from '../net/sso';
import type { ModelCredentialView } from '../contract/decode-models';
import { modelAccountClient, ModelAccountClientError } from '../features/models/account/model-account-client';
import { modelAccountRouteGuard, modelAccountSetupStatus, modelAuthorizationError,
  accountLimitDraft, accountLimitsForDraft } from '../features/models/account/model-account-rules';
import type { AccountLimitDraft, ModelAccountGuardDecision } from '../features/models/account/model-account-rules';
import type { ModelAccountConfigView, ModelAccountLimitsView,
  ModelAccountStatusView } from '../features/models/account/model-account-protocol';
import { modelAccountProtocolStatus } from '../features/models/account/model-account-rules';

export type ModelAccountOpenSso = (url: string, stateCookie: string) => Promise<string | null>;
export type ModelAccountStatusListener = (status: ModelAccountStatusView) => void;

@ObservedV2
export class ModelAccountStore {
  @Trace config: ModelAccountConfigView | null = null;
  @Trace status: ModelAccountStatusView | null = null;
  @Trace balance: string = '';
  @Trace error: string = '';
  @Trace identityError: string = '';
  @Trace rejected: boolean = false;
  @Trace busy: boolean = false;
  @Trace loading: boolean = false;
  @Trace loaded: boolean = false;
  @Trace authorizationUrl: string = '';
  @Trace limitDraft: AccountLimitDraft | null = null;
  @Trace limitSaving: boolean = false;
  @Trace limitError: string = '';
  @Trace revision: number = 0;
  private generation: number = 0;
  private spaceId: string = '';
  private configCache: ModelAccountConfigCache = new ModelAccountConfigCache();
  private statusReads: KeyedSingleFlight<ModelAccountStatusView> = new KeyedSingleFlight<ModelAccountStatusView>();
  private statusListeners: Set<ModelAccountStatusListener> = new Set<ModelAccountStatusListener>();

  private key(): string {
    return `${currentApiBase()}:${currentSessionGeneration()}`;
  }

  cachedConfig(_spaceId: string): ModelAccountConfigView | null {
    return this.configCache.cached(this.key());
  }

  /** The global recovery prompt and failed-run rows share cached, single-flight config reads. */
  loadConfigIfNeeded(spaceId: string): Promise<ModelAccountConfigView> {
    return this.readConfig(spaceId, false);
  }

  authorizationConfig(spaceId: string): Promise<ModelAccountConfigView> {
    return this.loadConfigIfNeeded(spaceId);
  }

  subscribeConfig(listener: ModelAccountConfigListener): () => void {
    return this.configCache.subscribe(listener);
  }

  requestStatus(spaceId: string): Promise<ModelAccountStatusView> {
    const scope = spaceId || selectedSpaceId();
    return this.statusReads.run(`${this.key()}:${scope}`, () => modelAccountClient(scope).status());
  }

  subscribeStatus(listener: ModelAccountStatusListener): () => void {
    this.statusListeners.add(listener);
    return (): void => { this.statusListeners.delete(listener); };
  }

  private publishStatus(status: ModelAccountStatusView): void {
    for (const listener of this.statusListeners) listener(status);
  }

  private readConfig(spaceId: string, force: boolean): Promise<ModelAccountConfigView> {
    return this.configCache.read(this.key(), force, () => modelAccountClient(spaceId).config());
  }

  /** Revalidates every entry; cached data is only a fallback when that read fails. */
  async guard(spaceId: string): Promise<ModelAccountGuardDecision> {
    const cached = this.cachedConfig(spaceId);
    try {
      const config = await this.readConfig(spaceId, true);
      return modelAccountRouteGuard(true, false, config, spaceId);
    } catch (err) {
      return modelAccountRouteGuard(true, true, cached, spaceId);
    }
  }

  begin(spaceId: string, modelAccountError: string = ''): void {
    this.generation += 1;
    this.spaceId = spaceId;
    this.config = this.cachedConfig(spaceId);
    this.status = null;
    this.balance = '';
    this.error = modelAccountError;
    this.identityError = '';
    this.rejected = modelAccountError === 'authorization_required';
    this.busy = false;
    this.loading = false;
    this.loaded = false;
    this.authorizationUrl = '';
    this.limitDraft = null;
    this.limitSaving = false;
    this.limitError = '';
    this.revision += 1;
  }

  end(): void {
    this.generation += 1;
    this.authorizationUrl = '';
    this.busy = false;
  }

  reset(): void {
    this.end();
    this.configCache.clear();
    this.statusReads.clear();
    this.begin('');
  }

  viewStatus(): ModelAccountStatusView | null {
    void this.revision;
    return modelAccountSetupStatus(this.status, this.rejected);
  }

  private code(err: Object): string {
    return err instanceof ModelAccountClientError ? err.code : 'unavailable';
  }

  async load(): Promise<boolean> {
    const generation = this.generation;
    this.loading = true;
    this.error = '';
    this.identityError = '';
    try {
      const config = await this.readConfig(this.spaceId, true);
      if (generation !== this.generation) return false;
      this.config = config;
      if (!config.enabled) {
        this.status = null;
        this.loaded = true;
        this.loading = false;
        this.revision += 1;
        return true;
      }
      const ok = await this.readStatus(generation, true);
      if (generation === this.generation) {
        this.loaded = true;
        this.loading = false;
        this.revision += 1;
      }
      return ok;
    } catch (err) {
      if (generation === this.generation) {
        this.error = this.code(err as Object);
        this.loaded = true;
        this.loading = false;
        this.revision += 1;
      }
      return false;
    }
  }

  private async readStatus(generation: number, includeBalance: boolean): Promise<boolean> {
    const client = modelAccountClient(this.spaceId);
    try {
      const latest = await this.requestStatus(this.spaceId);
      if (generation !== this.generation) return false;
      this.status = latest;
      if (latest.linked === true) this.identityError = '';
      if (latest.recovery !== 'authorization_unknown' && latest.recovery !== 'revocation_unknown'
        && this.error === 'result_unknown') this.error = '';
      if (latest.linked === false || !latest.connected || latest.recovery !== undefined) {
        this.balance = '';
        this.revision += 1;
        this.publishStatus(latest);
        return true;
      }
      if (!includeBalance) {
        this.revision += 1;
        this.publishStatus(latest);
        return true;
      }
      try {
        const funds = await client.balance();
        if (generation === this.generation) this.balance = `${funds.amount} ${funds.unit}`;
      } catch (err) {
        if (generation === this.generation) this.balance = t('Balance unavailable');
      }
      this.revision += 1;
      this.publishStatus(latest);
      return true;
    } catch (err) {
      if (generation === this.generation) {
        this.error = this.code(err as Object);
        this.revision += 1;
      }
      return false;
    }
  }

  async connect(): Promise<string> {
    if (this.busy) return '';
    const generation = this.generation;
    this.busy = true;
    this.rejected = true;
    this.error = '';
    this.identityError = '';
    try {
      const result = await modelAccountClient(this.spaceId).connect();
      if (generation !== this.generation) return '';
      if (result.url !== undefined) {
        this.authorizationUrl = result.url;
        return result.url;
      }
      await this.readStatus(generation, true);
      if (generation === this.generation) this.rejected = false;
      return '';
    } catch (err) {
      if (generation === this.generation) this.error = this.code(err as Object);
      await this.readStatus(generation, true);
      return '';
    } finally {
      if (generation === this.generation) this.busy = false;
    }
  }

  async completeAuthorization(target: string): Promise<boolean> {
    if (this.busy) return false;
    const generation = this.generation;
    this.authorizationUrl = '';
    const callbackError = modelAuthorizationError(target);
    this.error = callbackError;
    this.busy = true;
    const ok = await this.readStatus(generation, true);
    if (generation === this.generation) {
      if (!callbackError && ok) this.rejected = false;
      this.busy = false;
    }
    return ok && !callbackError;
  }

  cancelAuthorization(): void {
    this.authorizationUrl = '';
    this.rejected = true;
    this.error = 'authorization_required';
    this.busy = false;
    this.revision += 1;
  }

  async refresh(): Promise<boolean> {
    if (this.busy) return false;
    const generation = this.generation;
    this.busy = true;
    this.error = '';
    this.identityError = '';
    const ok = await this.readStatus(generation, true);
    if (generation === this.generation) {
      if (ok) this.rejected = false;
      this.busy = false;
    }
    return ok;
  }

  async refreshModels(): Promise<boolean> {
    if (this.busy) return false;
    const generation = this.generation;
    this.busy = true;
    this.error = '';
    try {
      await modelAccountClient(this.spaceId).refreshModels();
      const ok = await this.readStatus(generation, false);
      return ok;
    } catch (err) {
      if (generation === this.generation) this.error = this.code(err as Object);
      await this.readStatus(generation, false);
      return false;
    } finally {
      if (generation === this.generation) this.busy = false;
    }
  }

  async setProtocol(protocol: string): Promise<boolean> {
    const current = this.status;
    if (this.busy || current === null || !current.connected
      || (protocol !== 'chat-completions' && protocol !== 'responses')) return false;
    const previous = current.apiProtocol ?? 'chat-completions';
    if (previous === protocol) return true;
    const generation = this.generation;
    this.busy = true;
    this.error = '';
    this.status = modelAccountProtocolStatus(current, protocol);
    try {
      await modelAccountClient(this.spaceId).settings(protocol);
      const ok = await this.readStatus(generation, false);
      return ok;
    } catch (err) {
      if (generation === this.generation) {
        this.status = modelAccountProtocolStatus(current, previous);
        this.error = this.code(err as Object);
      }
      await this.readStatus(generation, false);
      return false;
    } finally {
      if (generation === this.generation) this.busy = false;
    }
  }

  async revoke(): Promise<boolean> {
    if (this.busy) return false;
    const generation = this.generation;
    this.busy = true;
    this.error = '';
    try {
      await modelAccountClient(this.spaceId).revoke();
      const ok = await this.readStatus(generation, false);
      if (generation === this.generation) this.limitDraft = null;
      return ok;
    } catch (err) {
      if (generation === this.generation) this.error = this.code(err as Object);
      await this.readStatus(generation, false);
      return false;
    } finally {
      if (generation === this.generation) this.busy = false;
    }
  }

  async identity(openSession: ModelAccountOpenSso): Promise<boolean> {
    if (this.busy) return false;
    const generation = this.generation;
    this.busy = true;
    this.error = '';
    this.identityError = '';
    try {
      const linked = await continueWithSsoLink(openSession);
      if (!linked) return false;
      return await this.readStatus(generation, true);
    } catch (err) {
      if (generation === this.generation) {
        this.identityError = err instanceof Error ? err.message : t('Could not continue');
      }
      return false;
    } finally {
      if (generation === this.generation) this.busy = false;
    }
  }

  selectLimitModel(credential: ModelCredentialView, id: string): void {
    this.limitDraft = accountLimitDraft(credential, id);
    this.limitError = '';
  }

  editLimit(field: string, value: string | null): void {
    const draft = this.limitDraft;
    if (draft === null) return;
    const next: AccountLimitDraft = {
      id: draft.id, context: draft.context, output: draft.output,
      thinkingLevel: draft.thinkingLevel, initialThinkingLevel: draft.initialThinkingLevel,
    };
    if (field === 'context' && typeof value === 'string') next.context = value;
    if (field === 'output' && typeof value === 'string') next.output = value;
    if (field === 'thinking') next.thinkingLevel = value;
    this.limitDraft = next;
    this.limitError = '';
  }

  async saveLimits(credential: ModelCredentialView, resetDefaults: boolean): Promise<boolean> {
    const draft = this.limitDraft;
    if (this.limitSaving || draft === null) return false;
    const parsed = accountLimitsForDraft(draft);
    if (!resetDefaults && parsed === null) {
      this.limitError = t('Enter positive whole numbers. Output must be below the context limit.');
      return false;
    }
    this.limitSaving = true;
    this.limitError = '';
    const generation = this.generation;
    const limits: ModelAccountLimitsView = resetDefaults ? { reasoning: null } : parsed!;
    try {
      await modelAccountClient(this.spaceId).saveLimits(credential.id, draft.id, limits);
      if (generation !== this.generation) return false;
      this.limitDraft = null;
      return true;
    } catch (err) {
      if (generation === this.generation) this.limitError = t('Could not save model settings');
      return false;
    } finally {
      if (generation === this.generation) this.limitSaving = false;
    }
  }
}

export const modelAccountStore: ModelAccountStore = new ModelAccountStore();
