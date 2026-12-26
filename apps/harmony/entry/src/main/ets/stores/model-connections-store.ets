// Model catalog, saved connections and the full provider-connection form. All requests use the
// shared RPC client; form/probe sessions fence late answers and secrets never enter rendered views.
import { rpc, captureContext } from '../net/rpc';
import type { RpcContext } from '../net/rpc';
import { RpcError, errorText } from '../net/errors';
import { RequestCancellation } from '../net/request-cancellation';
import { decodeMe, decodeModelCatalog } from '../contract/decode';
import type { MeView, ModelCatalogEntryView, CompatibleEndpointPresetView } from '../contract/decode';
import { decodeCliProbe, decodeDisconnectPreview, decodeModelCredential, decodeModelCredentials, decodeModelProbe } from '../contract/decode-models';
import type { CliModelView, ModelCredentialView, ModelDisconnectPreviewView } from '../contract/decode-models';
import { queryCache } from '../query/query-cache';
import { connectionFormModelId, connectableProviders, modelLabelFor,
  OPENAI_COMPATIBLE_PROVIDER_ID } from '../features/models/model-providers';
import type { FormModelInput, ModelDefaults, ProviderChoice } from '../features/models/model-providers';
import { dataRetentionDirty, MODEL_CONNECT_TIMEOUT_MS, modelConnectRequest, modelRoutingDirty,
  modelRoutingReady } from '../features/models/model-connect-request';
import type { ConnectionFormDraft, ConnectRequestInputs, ModelConnectInput, ModelConnectRequest } from '../features/models/model-connect-request';
import type { ModelConnectionRequest } from '../features/models/model-navigation';
import { normalizeOpenAiCompatibleBaseUrl } from '../features/models/compatible-url';
import type { ModelHeaderRow } from '../features/models/connection/header-rows';
import { modelHeadersInput, sanitizeConnectionError, validHeaderRows } from '../features/models/connection/header-rows';
import { compatibleModelLabel, compatibleModelRows, filterCompatibleModels,
  sameCompatibleModelEndpoint, savedCompatibleModelIds, toggleEnabledModelId } from '../features/models/connection/compatible-models';
import { clampCatalogThinkingLevel } from '../features/models/settings/model-settings-form';
import { modelOAuthStore } from './model-oauth-store';
import type { ModelOAuthStart } from './model-oauth-store';
import { t } from '../i18n/i18n';

const EMPTY: Record<string, Object> = {};

@ObservedV2
export class ModelConnectionsStore {
  @Trace catalog: ModelCatalogEntryView[] = [];
  @Trace credentials: ModelCredentialView[] = [];
  @Trace me: MeView | null = null;
  @Trace loading: boolean = false;
  @Trace loaded: boolean = false;
  @Trace loadError: string = '';
  @Trace provider: string = '';
  @Trace credentialId: string | null = null;
  @Trace apiKey: string = '';
  @Trace baseUrl: string = '';
  @Trace modelId: string = '';
  @Trace enabledModelIds: string[] = [];
  @Trace apiProtocol: string = 'chat-completions';
  @Trace headerRows: ModelHeaderRow[] | null = null;
  @Trace thinkingLevel: string | null = null;
  @Trace accountId: string = '';
  @Trace gatewayId: string = '';
  @Trace projectId: string = '';
  @Trace region: string = 'global';
  @Trace zeroDataRetention: boolean = false;
  @Trace probeModels: string[] = [];
  @Trace probeLabels: Record<string, string> = {};
  @Trace modelSearch: string = '';
  @Trace manualModel: boolean = false;
  @Trace showAdvanced: boolean = false;
  @Trace showModelPicker: boolean = false;
  @Trace showApiKey: boolean = false;
  @Trace pending: string = '';
  @Trace error: string = '';
  @Trace savedNotice: string = '';
  @Trace cliModels: CliModelView[] = [];
  @Trace cliProbeError: string = '';
  @Trace completionPickerId: string = '';
  @Trace completionRevision: number = 0;
  @Trace returnOnSaved: boolean = false;
  private makeDefault: boolean = false;
  private scope: string = 'account';
  private spaceId: string = '';
  private defaults: ModelDefaults | null = null;
  private connectionRequest: ModelConnectionRequest | null = null;
  private oauthInput: ModelOAuthStart | null = null;
  private formActive: boolean = false;
  private revision: number = 0;
  private session: number = 0;
  private probeGeneration: number = 0;
  private probeCancellation: RequestCancellation | null = null;

  get providers(): ProviderChoice[] {
    return connectableProviders(this.catalog);
  }

  get isCompatible(): boolean {
    return this.provider === OPENAI_COMPATIBLE_PROVIDER_ID;
  }

  get isCli(): boolean {
    return this.selectedModel?.auth === 'cli';
  }

  get credential(): ModelCredentialView | null {
    return this.credentials.find((entry: ModelCredentialView): boolean => entry.id === this.credentialId)
      ?? null;
  }

  get providerEntry(): ModelCatalogEntryView | undefined {
    return this.catalog.find((entry: ModelCatalogEntryView): boolean => entry.provider === this.provider);
  }

  get providerModels(): ModelCatalogEntryView[] {
    return this.catalog.filter((entry: ModelCatalogEntryView): boolean =>
      entry.provider === this.provider && !entry.placeholder);
  }

  get selectedModel(): ModelCatalogEntryView | undefined {
    if (this.isCompatible || this.providerEntry?.auth === 'cli') return this.providerEntry;
    const models = this.providerModels;
    return models.find((entry: ModelCatalogEntryView): boolean => entry.id === this.modelId) ?? models[0];
  }

  get acceptsKey(): boolean {
    const selected = this.selectedModel;
    return selected !== undefined && selected.auth !== 'oauth' && selected.auth !== 'cli'
      && (this.credential !== null || this.connectionRequest?.auth !== 'sign-in');
  }

  get subscriptionSignIn(): boolean {
    return this.selectedModel?.signIn !== undefined
      && (this.credential !== null || this.connectionRequest?.auth !== 'key');
  }

  get endpointPresets(): CompatibleEndpointPresetView[] {
    const result: CompatibleEndpointPresetView[] = [];
    for (const entry of this.catalog) {
      if (entry.provider === OPENAI_COMPATIBLE_PROVIDER_ID) {
        for (const preset of entry.endpointPresets ?? []) result.push(preset);
      }
    }
    return result;
  }

  get endpointPreset(): CompatibleEndpointPresetView | undefined {
    return this.matchPreset(this.connectionRequest?.baseUrl ?? this.credential?.baseUrl ?? '');
  }

  get matchedEndpoint(): CompatibleEndpointPresetView | undefined {
    return this.matchPreset(this.baseUrl);
  }

  get compatibleKeyRequired(): boolean {
    return this.matchedEndpoint !== undefined;
  }

  get needsRouting(): boolean {
    return (this.selectedModel?.routingFields?.length ?? 0) > 0;
  }

  get needsGateway(): boolean {
    return this.selectedModel?.routingFields?.includes('gatewayId') === true;
  }

  get needsProject(): boolean {
    return this.selectedModel?.routingFields?.includes('projectId') === true;
  }

  get routingReady(): boolean {
    return modelRoutingReady(this.selectedModel?.routingFields, this.form, this.credential);
  }

  get retentionDirty(): boolean {
    return this.selectedModel !== undefined
      && dataRetentionDirty(this.selectedModel, this.zeroDataRetention, this.credential);
  }

  get gatewayDirty(): boolean {
    return modelRoutingDirty(this.form, this.credential) || this.retentionDirty;
  }

  get gatewayOnlySave(): boolean {
    return (this.needsRouting || this.retentionDirty) && this.credential !== null && !this.apiKey.trim();
  }

  get form(): ConnectionFormDraft {
    return {
      enabledModelIds: [...this.enabledModelIds], baseUrl: this.baseUrl, modelId: this.modelId,
      apiKey: this.apiKey, apiProtocol: this.apiProtocol, headerRows: this.headerRows,
      thinkingLevel: this.thinkingLevel, accountId: this.accountId, gatewayId: this.gatewayId,
      projectId: this.projectId, region: this.region, zeroDataRetention: this.zeroDataRetention,
    };
  }

  get request(): ModelConnectRequest {
    const selected = this.selectedModel;
    if (selected === undefined) return { status: 'incomplete' };
    const inputs: ConnectRequestInputs = {
      form: this.form, selected: selected, credential: this.credential,
      credentialId: this.credentialId, makeDefault: this.makeDefault, scope: this.scope,
    };
    return modelConnectRequest(inputs);
  }

  get connectReady(): boolean {
    if (this.pending !== '' || modelOAuthStore.pending || this.request.status !== 'ready') return false;
    if (this.isCli) return !!this.modelId.trim();
    if (this.isCompatible) {
      const sameEndpoint = this.credential !== null
        && sameCompatibleModelEndpoint(this.credential.baseUrl ?? '', this.baseUrl);
      const storedKey = this.credential?.hasKey === true && sameEndpoint;
      if (this.compatibleKeyRequired && !this.apiKey.trim() && !storedKey) return false;
      return this.headerRows === null || validHeaderRows(this.headerRows);
    }
    if (this.gatewayOnlySave) return this.gatewayDirty;
    return !!this.apiKey.trim();
  }

  get probeReady(): boolean {
    return this.isCompatible && this.pending === ''
      && normalizeOpenAiCompatibleBaseUrl(this.baseUrl).ok;
  }

  get compatibleRows(): string[] {
    return compatibleModelRows(savedCompatibleModelIds(this.credential, this.baseUrl),
      this.enabledModelIds, this.probeModels);
  }

  get visibleCompatibleModels(): string[] {
    return filterCompatibleModels(this.compatibleRows, this.allProbeLabels, this.modelSearch);
  }

  get allProbeLabels(): Record<string, string> {
    const labels: Record<string, string> = {};
    const saved = this.credential?.modelLabels;
    if (saved !== undefined && sameCompatibleModelEndpoint(this.credential?.baseUrl ?? '', this.baseUrl)) {
      for (const key of Object.keys(saved)) labels[key] = saved[key];
    }
    for (const key of Object.keys(this.probeLabels)) labels[key] = this.probeLabels[key];
    return labels;
  }

  get busy(): boolean {
    return this.pending !== '' || modelOAuthStore.pending;
  }

  get starterRecoveryAvailable(): boolean {
    return this.me?.starterCredits === true && this.scope === 'account' && this.makeDefault
      && this.credentialId === null && !this.busy && !!this.error;
  }

  matchPreset(baseUrl: string): CompatibleEndpointPresetView | undefined {
    if (!baseUrl.trim()) return undefined;
    return this.endpointPresets.find((preset: CompatibleEndpointPresetView): boolean =>
      sameCompatibleModelEndpoint(preset.baseUrl, baseUrl));
  }

  reset(spaceId: string = ''): void {
    this.cancelInFlight();
    this.revision += 1;
    this.catalog = [];
    this.credentials = [];
    this.me = null;
    this.loading = false;
    this.loaded = false;
    this.loadError = '';
    this.spaceId = spaceId;
    this.formActive = false;
    this.clearForm();
  }

  private clearForm(): void {
    this.provider = '';
    this.credentialId = null;
    this.apiKey = '';
    this.baseUrl = '';
    this.modelId = '';
    this.enabledModelIds = [];
    this.apiProtocol = 'chat-completions';
    this.headerRows = null;
    this.thinkingLevel = null;
    this.accountId = '';
    this.gatewayId = '';
    this.projectId = '';
    this.region = 'global';
    this.zeroDataRetention = false;
    this.probeModels = [];
    this.probeLabels = {};
    this.modelSearch = '';
    this.manualModel = false;
    this.showAdvanced = false;
    this.showModelPicker = false;
    this.showApiKey = false;
    this.pending = '';
    this.error = '';
    this.savedNotice = '';
    this.cliModels = [];
    this.cliProbeError = '';
    this.completionPickerId = '';
    this.returnOnSaved = false;
    this.makeDefault = false;
    this.scope = 'account';
    this.defaults = null;
    this.connectionRequest = null;
    this.oauthInput = null;
  }

  /** Legacy M9 entry point, still used by device port tests. */
  begin(makeDefault: boolean, defaults: ModelDefaults | null): void {
    this.cancelInFlight();
    this.formActive = true;
    this.makeDefault = makeDefault;
    this.defaults = defaults;
    this.provider = '';
    this.credentialId = null;
    this.apiKey = '';
    this.baseUrl = '';
    this.modelId = '';
    this.enabledModelIds = [];
    this.apiProtocol = 'chat-completions';
    this.headerRows = null;
    this.thinkingLevel = null;
    this.probeModels = [];
    this.pending = '';
    this.error = '';
    this.savedNotice = '';
    this.connectionRequest = null;
  }

  beginRequest(request: ModelConnectionRequest): void {
    this.cancelInFlight();
    this.formActive = true;
    this.connectionRequest = request;
    this.makeDefault = request.makeDefault;
    this.scope = request.scope;
    this.spaceId = request.spaceId ?? '';
    this.provider = request.provider;
    this.credentialId = request.credentialId;
    this.apiKey = '';
    this.baseUrl = request.baseUrl ?? '';
    this.modelId = '';
    this.enabledModelIds = [];
    this.apiProtocol = 'chat-completions';
    this.headerRows = null;
    this.thinkingLevel = null;
    this.accountId = '';
    this.gatewayId = '';
    this.projectId = '';
    this.region = 'global';
    this.zeroDataRetention = false;
    this.probeModels = [];
    this.probeLabels = {};
    this.manualModel = false;
    this.showAdvanced = false;
    this.showModelPicker = false;
    this.showApiKey = false;
    this.pending = '';
    this.error = '';
    this.savedNotice = '';
    this.completionPickerId = '';
    this.returnOnSaved = false;
    this.cliModels = [];
    this.cliProbeError = '';
  }

  private async context(): Promise<RpcContext> {
    return captureContext(this.spaceId ? this.spaceId : null);
  }

  async load(preferredModelId?: string): Promise<void> {
    const revision = ++this.revision;
    this.loading = true;
    this.loadError = '';
    try {
      const context = await this.context();
      const values = await Promise.all([
        rpc('models/list', EMPTY, { context: context }),
        rpc('models/credentials', EMPTY, { context: context }),
        rpc('me', EMPTY, { context: context }),
      ]);
      const catalog = decodeModelCatalog(values[0]);
      const credentials = decodeModelCredentials(values[1]);
      const me = decodeMe(values[2]);
      if (catalog === null || credentials === null || me === null) {
        throw new RpcError('Unexpected response from the server');
      }
      if (revision !== this.revision) return;
      this.catalog = catalog;
      this.credentials = credentials;
      this.me = me;
      this.defaults = { defaultProvider: me.defaultProvider, defaultModel: me.defaultModel };
      if (this.formActive && this.provider) {
        const formInput: FormModelInput = {
          catalog: catalog, provider: this.provider, credential: this.credential,
          defaults: this.defaults, current: preferredModelId ?? this.modelId,
        };
        const nextModel = connectionFormModelId(formInput);
        this.applySavedFields(nextModel);
      }
      this.loaded = true;
    } catch (err) {
      if (revision === this.revision) {
        this.loadError = errorText(err instanceof RpcError ? err : null, t('Could not load model settings'));
      }
    } finally {
      if (revision === this.revision) this.loading = false;
    }
  }

  private applySavedFields(modelId: string): void {
    const credential = this.credential;
    this.modelId = modelId;
    this.enabledModelIds = [...(credential?.enabledModelIds ?? [])];
    this.baseUrl = this.isCompatible ? credential?.baseUrl ?? this.connectionRequest?.baseUrl ?? '' : '';
    const preset = this.matchPreset(this.connectionRequest?.baseUrl ?? this.baseUrl);
    this.apiProtocol = credential?.apiProtocol ?? preset?.apiProtocol ?? 'chat-completions';
    const selected = this.selectedModel;
    const storedLevel = credential?.modelId === modelId ? credential.thinkingLevel : null;
    this.thinkingLevel = this.isCompatible ? null
      : clampCatalogThinkingLevel(storedLevel, selected?.thinkingLevels);
    this.accountId = credential?.accountId ?? '';
    this.gatewayId = credential?.gatewayId ?? '';
    this.projectId = credential?.projectId ?? '';
    this.region = credential?.region ?? 'global';
    this.zeroDataRetention = credential?.zeroDataRetention === true;
    this.headerRows = null;
    this.resetProbe();
  }

  chooseProvider(id: string, presetBaseUrl: string = ''): void {
    if (this.busy || (this.provider === id && this.baseUrl === presetBaseUrl)) return;
    this.provider = id;
    this.credentialId = null;
    this.apiKey = '';
    this.baseUrl = presetBaseUrl;
    this.enabledModelIds = [];
    this.headerRows = null;
    this.thinkingLevel = null;
    this.accountId = '';
    this.gatewayId = '';
    this.projectId = '';
    this.region = 'global';
    this.zeroDataRetention = false;
    this.error = '';
    this.savedNotice = '';
    const formInput: FormModelInput = {
      catalog: this.catalog, provider: id, credential: null, defaults: this.defaults, current: '',
    };
    this.modelId = connectionFormModelId(formInput);
    this.apiProtocol = this.matchPreset(presetBaseUrl)?.apiProtocol ?? 'chat-completions';
    this.resetProbe();
  }

  clearFeedback(): void {
    this.error = '';
    this.savedNotice = '';
    modelOAuthStore.clearError();
  }

  private modelForEndpoint(): string {
    const input: FormModelInput = {
      catalog: this.catalog, provider: this.provider, credential: this.credential,
      defaults: this.defaults, current: '',
    };
    return connectionFormModelId(input);
  }

  edit(field: string, value: string): void {
    this.clearFeedback();
    if (field === 'apiKey') {
      this.apiKey = value;
      if (this.matchedEndpoint?.publicModels !== true) this.resetProbe();
    } else if (field === 'baseUrl') {
      const previous = this.baseUrl;
      if (sameCompatibleModelEndpoint(previous, value)) {
        this.baseUrl = value;
        return;
      }
      this.baseUrl = value;
      if (previous.trim()) this.apiKey = '';
      this.headerRows = null;
      this.enabledModelIds = savedCompatibleModelIds(this.credential, value);
      this.modelId = this.credential !== null
        && sameCompatibleModelEndpoint(this.credential.baseUrl ?? '', value)
        ? this.modelForEndpoint() : '';
      this.manualModel = false;
      this.resetProbe();
    } else if (field === 'modelId') {
      this.modelId = value;
      this.manualModel = true;
    } else if (field === 'apiProtocol') {
      this.apiProtocol = value;
      this.resetProbe();
    } else if (field === 'accountId') this.accountId = value;
    else if (field === 'gatewayId') this.gatewayId = value;
    else if (field === 'projectId') this.projectId = value;
    else if (field === 'region') this.region = value;
    else if (field === 'modelSearch') this.modelSearch = value;
  }

  setZeroDataRetention(value: boolean): void {
    this.zeroDataRetention = value;
    this.clearFeedback();
  }

  chooseModel(id: string): void {
    this.clearFeedback();
    this.modelId = id;
    this.manualModel = false;
    if (!this.isCompatible) this.thinkingLevel = null;
  }

  chooseManualModel(): void {
    if (this.compatibleRows.includes(this.modelId)) this.modelId = '';
    this.manualModel = true;
    this.showModelPicker = false;
  }

  useFoundModel(): void {
    this.manualModel = false;
    this.modelId = '';
  }

  toggleModelEnabled(id: string, enabled: boolean): void {
    if (id === this.modelId) return;
    this.enabledModelIds = toggleEnabledModelId(this.enabledModelIds, id, enabled);
  }

  setHeaderRows(rows: ModelHeaderRow[]): void {
    this.headerRows = rows;
    this.clearFeedback();
    this.resetProbe();
  }

  private resetProbe(): void {
    ++this.probeGeneration;
    this.probeCancellation?.cancel();
    this.probeCancellation = null;
    this.probeModels = [];
    this.probeLabels = {};
    if (this.pending === 'probe') this.pending = '';
  }

  cancelInFlight(): void {
    this.session += 1;
    this.resetProbe();
    modelOAuthStore.cancel('left');
  }

  async probe(): Promise<void> {
    if (!this.probeReady) return;
    const address = normalizeOpenAiCompatibleBaseUrl(this.baseUrl);
    if (!address.ok) return;
    const session = this.session;
    const generation = ++this.probeGeneration;
    const cancellation = new RequestCancellation();
    this.probeCancellation = cancellation;
    this.pending = 'probe';
    this.clearFeedback();
    this.probeModels = [];
    try {
      const body: Record<string, Object> = {};
      body['baseUrl'] = address.url;
      body['apiProtocol'] = this.apiProtocol;
      if (this.apiKey.trim()) body['apiKey'] = this.apiKey.trim();
      if (this.credentialId !== null) body['credentialId'] = this.credentialId;
      const headers = modelHeadersInput(this.headerRows);
      if (headers !== null) body['headers'] = headers;
      const result = decodeModelProbe(await rpc('models/probeOpenAiCompatible', body,
        { context: await this.context(), timeoutMs: MODEL_CONNECT_TIMEOUT_MS,
          cancellation: cancellation }));
      if (result === null) throw new RpcError('Unexpected response from the server');
      if (session !== this.session || generation !== this.probeGeneration) return;
      this.probeModels = result.models;
      this.probeLabels = result.modelLabels ?? {};
    } catch (err) {
      if (session === this.session && generation === this.probeGeneration) {
        this.error = sanitizeConnectionError(errorText(err instanceof RpcError ? err : null,
          t('Could not reach this model server')), t('Could not reach this model server'),
          this.apiKey, this.headerRows);
      }
    } finally {
      if (session === this.session && generation === this.probeGeneration) {
        this.pending = '';
        this.probeCancellation = null;
      }
    }
  }

  async probeCli(): Promise<void> {
    if (!this.isCli || this.busy) return;
    const session = this.session;
    this.pending = 'cli';
    this.cliProbeError = '';
    const body: Record<string, Object> = {};
    body['provider'] = this.provider;
    try {
      const result = decodeCliProbe(await rpc('models/probeCli', body,
        { context: await this.context(), timeoutMs: MODEL_CONNECT_TIMEOUT_MS }));
      if (result === null) throw new RpcError('Unexpected response from the server');
      if (session !== this.session) return;
      this.cliModels = result.models;
      this.enabledModelIds = result.models.map((entry: CliModelView): string => entry.id);
      const ids = this.enabledModelIds;
      this.modelId = ids.includes(this.modelId.trim()) ? this.modelId.trim()
        : result.defaultModelId !== undefined && ids.includes(result.defaultModelId)
          ? result.defaultModelId : ids[0] ?? '';
    } catch (err) {
      if (session === this.session) {
        this.cliProbeError = errorText(err instanceof RpcError ? err : null, t('Could not verify local CLI'));
      }
    } finally {
      if (session === this.session) this.pending = '';
    }
  }

  async startOAuth(): Promise<boolean> {
    const selected = this.selectedModel;
    if (selected === undefined || this.busy) return false;
    const session = this.session;
    const input: ModelOAuthStart = {
      provider: selected.provider, modelId: selected.id, label: selected.providerName ?? selected.provider,
      thinkingLevel: this.thinkingLevel, thinkingLevels: selected.thinkingLevels,
      makeDefault: this.makeDefault, scope: this.scope, credentialId: this.credentialId,
      onSaved: async (saved: ModelCredentialView): Promise<void> => {
        if (session === this.session) await this.finishOAuth(saved);
      },
    };
    if (this.spaceId) input.spaceId = this.spaceId;
    this.oauthInput = input;
    return modelOAuthStore.start(input);
  }

  async submitOAuthCode(): Promise<void> {
    if (this.oauthInput !== null) await modelOAuthStore.submitCode(this.oauthInput);
  }

  private async finishOAuth(saved: ModelCredentialView): Promise<void> {
    this.adoptSavedCredential(saved);
    this.credentialId = saved.id;
    this.apiKey = '';
    this.headerRows = null;
    const activeModelId = saved.modelId ?? this.selectedModel?.id ?? this.modelId;
    await this.completeSaved(saved, activeModelId, t('Subscription connected.'));
  }

  async connect(): Promise<boolean> {
    const request = this.request;
    if (!this.connectReady || request.input === undefined) return false;
    const session = this.session;
    const input = request.input;
    this.pending = 'connect';
    this.clearFeedback();
    try {
      const saved = decodeModelCredential(await rpc('models/connect', connectBody(input),
        { context: await this.context(), timeoutMs: MODEL_CONNECT_TIMEOUT_MS }));
      if (saved === null) throw new RpcError('Unexpected response from the server');
      queryCache.invalidate('models/credentials');
      queryCache.invalidate('models/list');
      if (session !== this.session) return true;
      this.adoptSavedCredential(saved);
      this.credentialId = saved.id;
      this.apiKey = '';
      this.headerRows = null;
      await this.completeSaved(saved, request.activeModelId ?? this.modelId, t('Saved.'));
      return true;
    } catch (err) {
      if (session === this.session) {
        this.error = sanitizeConnectionError(errorText(err instanceof RpcError ? err : null,
          t('Could not connect this provider')), t('Could not connect this provider'),
          this.apiKey, this.headerRows);
      }
      return false;
    } finally {
      if (session === this.session) this.pending = '';
    }
  }

  private async completeSaved(saved: ModelCredentialView, activeModelId: string,
    notice: string): Promise<void> {
    const request = this.connectionRequest;
    if (request?.onConnected !== undefined && activeModelId) {
      this.completionPickerId = await request.onConnected({
        provider: saved.provider, modelId: activeModelId, credentialId: saved.id,
      });
      this.returnOnSaved = true;
      this.completionRevision += 1;
      return;
    }
    if (request?.returnOnSaved === true) {
      this.returnOnSaved = true;
      this.completionRevision += 1;
      return;
    }
    await this.load(activeModelId);
    this.savedNotice = notice;
  }

  private adoptSavedCredential(saved: ModelCredentialView): void {
    this.credentials = [...this.credentials.filter((entry: ModelCredentialView): boolean =>
      entry.id !== saved.id), saved];
  }

  async disconnectPreview(): Promise<ModelDisconnectPreviewView | null> {
    const credential = this.credential;
    if (credential === null) return null;
    const body: Record<string, Object> = {};
    body['provider'] = credential.provider;
    body['credentialId'] = credential.id;
    try {
      return decodeDisconnectPreview(await rpc('models/disconnectPreview', body,
        { context: await this.context() }));
    } catch (err) {
      return null;
    }
  }

  async disconnect(): Promise<boolean> {
    const credential = this.credential;
    if (credential === null || this.busy) return false;
    const session = this.session;
    const credentialId = credential.id;
    this.pending = 'disconnect';
    this.clearFeedback();
    const body: Record<string, Object> = {};
    body['provider'] = credential.provider;
    body['credentialId'] = credentialId;
    try {
      await rpc('models/disconnect', body, { context: await this.context() });
      queryCache.invalidate('models/credentials');
      queryCache.invalidate('models/list');
      return true;
    } catch (err) {
      if (session === this.session && this.credentialId === credentialId) {
        this.error = errorText(err instanceof RpcError ? err : null, t('Could not disconnect this provider'));
      }
      return false;
    } finally {
      if (session === this.session && this.credentialId === credentialId
        && this.pending === 'disconnect') this.pending = '';
    }
  }

  modelLabel(credential: ModelCredentialView): string {
    return credential.modelId !== null
      ? modelLabelFor(this.catalog, credential.provider, credential.modelId) : '';
  }

  modelDisplayLabel(id: string): string {
    return compatibleModelLabel(this.allProbeLabels, id);
  }
}

function nullField(key: string): Object {
  const nulls: Record<string, Object> = JSON.parse(`{"${key}":null}`) as Record<string, Object>;
  return nulls[key];
}

/** Convert the typed request to ArkTS's object map without dropping explicit nulls. */
export function connectBody(input: ModelConnectInput): Record<string, Object> {
  const body: Record<string, Object> = {};
  body['provider'] = input.provider;
  body['label'] = input.label;
  body['makeDefault'] = input.makeDefault;
  body['scope'] = input.scope;
  if (input.cli === true) body['cli'] = true;
  if (input.apiKey !== undefined) body['apiKey'] = input.apiKey;
  if (input.accountId !== undefined) body['accountId'] = input.accountId;
  if (input.gatewayId !== undefined) body['gatewayId'] = input.gatewayId;
  if (input.projectId !== undefined) body['projectId'] = input.projectId;
  if (input.region !== undefined) body['region'] = input.region;
  if (input.zeroDataRetention !== undefined) body['zeroDataRetention'] = input.zeroDataRetention;
  if (input.headers !== undefined) body['headers'] = input.headers;
  if (input.baseUrl !== undefined) body['baseUrl'] = input.baseUrl;
  if (input.apiProtocol !== undefined) body['apiProtocol'] = input.apiProtocol;
  if (input.modelId !== undefined) body['modelId'] = input.modelId;
  if (input.enabledModelIds !== undefined) body['enabledModelIds'] = input.enabledModelIds;
  if (input.thinkingLevel !== undefined) {
    body['thinkingLevel'] = input.thinkingLevel === null ? nullField('thinkingLevel') : input.thinkingLevel;
  }
  body['credentialId'] = input.credentialId === null ? nullField('credentialId') : input.credentialId;
  return body;
}

export const modelConnectionsStore: ModelConnectionsStore = new ModelConnectionsStore();
