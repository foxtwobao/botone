// Full provider connection: catalog keys, OpenAI-compatible endpoints, OAuth/device codes, CLI,
// routing ids, ZDR, per-model settings and disconnect. The stores own every asynchronous operation.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText, Field } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { app } from '../../app/app-state';
import { settingsStore } from '../../stores/settings-store';
import { modelConnectionsStore, ModelConnectionsStore } from '../../stores/model-connections-store';
import { modelOAuthStore } from '../../stores/model-oauth-store';
import type { ModelCatalogEntryView } from '../../contract/decode';
import type { ModelCredentialView } from '../../contract/decode-models';
import { providerDisplayName } from './model-providers';
import type { ProviderChoice } from './model-providers';
import { closeModelConnection, modelConnectionRequest } from './model-navigation';
import type { ThreadRoute } from '../chat/thread-route';
import { putClipboard } from '../chat/bubble-clipboard';
import { url } from '@kit.ArkTS';
import { visibleHeaderRows } from './connection/header-rows';
import { isUnlistedCompatibleModel, offersFoundModels, sameCompatibleModelEndpoint } from './connection/compatible-models';
import { modelDisconnectWarning } from './connection/model-disconnect-warning';
import { connectionModels } from './settings/model-settings-form';
import type { ConnectionModelView } from './settings/model-settings-form';
import { HeaderRowsEditor } from './ui/header-rows-editor';
import { ModelMenuRow, ModelPageHeader, ModelSearchField, ModelSecondaryText, ModelSettingsRow,
  ModelToggleRow } from './ui/model-controls';
import type { ModelMenuChoice } from './ui/model-controls';
import { modelAccountStore } from '../../stores/model-account-store';
import { modelAccountGuardSpaceId } from './account/model-account-rules';
import type { ModelAccountTargetRequest } from './account/model-account-rules';

@ComponentV2
export struct ModelConnectionPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param requestId: string = '';
  @Local ownKeyOpen: boolean = false;
  @Local connectionSearch: string = '';
  @Local connectionStore: ModelConnectionsStore = modelConnectionsStore;
  @Local guardReady: boolean = false;
  @Local guardFailed: boolean = false;
  private active: boolean = false;
  private boundRequestId: string = '';
  private guardAttempt: number = 0;
  private connectionLoadStarted: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    void this.checkAccountPolicy();
  }

  private loadConnection(): void {
    if (this.connectionLoadStarted) return;
    this.connectionLoadStarted = true;
    const request = modelConnectionRequest(this.requestId);
    if (request === undefined) {
      modelConnectionsStore.loadError = t('Could not load model settings');
      return;
    }
    if (this.boundRequestId !== this.requestId) {
      this.boundRequestId = this.requestId;
      this.ownKeyOpen = request.auth === 'key';
      modelConnectionsStore.beginRequest(request);
    }
    void modelConnectionsStore.load().then((): void => {
      if (this.active && modelConnectionsStore.isCli && modelConnectionsStore.cliModels.length === 0) {
        void modelConnectionsStore.probeCli();
      }
    });
  }

  private async checkAccountPolicy(): Promise<void> {
    const attempt = ++this.guardAttempt;
    const request = modelConnectionRequest(this.requestId);
    const target: ModelAccountTargetRequest = { scope: request?.scope ?? 'account' };
    if (request?.spaceId !== undefined) target.spaceId = request.spaceId;
    const spaceId = modelAccountGuardSpaceId(undefined, target);
    const cached = modelAccountStore.cachedConfig(spaceId);
    if (cached !== null && cached.modelAccountOnly !== true) {
      this.guardReady = true;
      this.loadConnection();
    }
    const decision = await modelAccountStore.guard(spaceId);
    if (!this.active || attempt !== this.guardAttempt) return;
    if (decision.kind === 'redirect') {
      this.guardReady = false;
      this.closeRequest();
      modelConnectionsStore.cancelInFlight();
      const route: ThreadRoute = { botId: '', groupId: '', title: '', spaceId: decision.spaceId };
      this.stack.replacePathByName('modelAccount', route);
      return;
    }
    this.guardFailed = decision.kind === 'failed';
    this.guardReady = decision.kind === 'children';
    if (this.guardReady) this.loadConnection();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.guardAttempt += 1;
    modelConnectionsStore.cancelInFlight();
  }

  @Monitor('connectionStore.completionRevision')
  onCompleted(): void {
    if (!this.active || !modelConnectionsStore.returnOnSaved) return;
    const pickerId = modelConnectionsStore.completionPickerId;
    modelConnectionsStore.returnOnSaved = false;
    modelConnectionsStore.completionPickerId = '';
    closeModelConnection(this.requestId);
    this.stack.pop();
    if (pickerId) {
      const route: ThreadRoute = { botId: '', groupId: '', title: '', requestId: pickerId };
      this.stack.pushPathByName('modelPicker', route);
    }
  }

  private recoverStarterCredits(): void {
    this.stack.clear();
  }

  private closeRequest(): void {
    closeModelConnection(this.requestId);
  }

  private back(): void {
    if (!modelConnectionsStore.busy) {
      this.closeRequest();
      this.stack.pop();
    }
  }

  private headerTitle(): string {
    const preset = modelConnectionsStore.endpointPreset;
    if (preset !== undefined) return preset.name;
    const credential = modelConnectionsStore.credential;
    const entry = modelConnectionsStore.providerEntry;
    if (credential !== null && entry !== undefined) {
      const provider = providerDisplayName(entry, credential.authKind);
      const label = credential.label.trim();
      if (label && label.toLowerCase() !== provider.toLowerCase()) {
        return label.startsWith(provider) ? label : `${provider} (${label})`;
      }
    }
    return entry !== undefined ? providerDisplayName(entry) : t('Add provider');
  }

  private providerValue(): string {
    const entry = modelConnectionsStore.providerEntry;
    return entry !== undefined ? providerDisplayName(entry) : t('Choose a provider');
  }

  private keyLabel(): string {
    return !modelConnectionsStore.credential && modelConnectionsStore.subscriptionSignIn
      ? t('Or connect an API key') : t('API key');
  }

  private protocolChoices(): ModelMenuChoice[] {
    return [
      { key: 'chat-completions', label: t('Chat Completions') },
      { key: 'responses', label: t('Responses') },
      { key: 'anthropic-messages', label: t('Anthropic Messages') },
    ];
  }

  private protocolLabel(): string {
    return this.protocolChoices().find((choice: ModelMenuChoice): boolean =>
      choice.key === modelConnectionsStore.apiProtocol)?.label ?? t('Chat Completions');
  }

  private catalogChoices(): ModelMenuChoice[] {
    return modelConnectionsStore.providerModels.map((entry: ModelCatalogEntryView): ModelMenuChoice => ({
      key: entry.id, label: entry.label,
    }));
  }

  private catalogModelValue(): string {
    return modelConnectionsStore.providerModels.find((entry: ModelCatalogEntryView): boolean =>
      entry.id === modelConnectionsStore.modelId)?.label ?? t('Choose a model');
  }

  private showFoundModels(): boolean {
    return offersFoundModels(modelConnectionsStore.compatibleRows, modelConnectionsStore.modelId,
      modelConnectionsStore.manualModel);
  }

  private foundModelValue(): string {
    return modelConnectionsStore.modelId
      ? modelConnectionsStore.modelDisplayLabel(modelConnectionsStore.modelId) : t('Choose a model');
  }

  private headers() {
    return visibleHeaderRows(modelConnectionsStore.headerRows, modelConnectionsStore.credential?.headerNames ?? [],
      modelConnectionsStore.credential !== null
      && sameCompatibleModelEndpoint(modelConnectionsStore.credential?.baseUrl ?? '',
        modelConnectionsStore.baseUrl));
  }

  private async submit(): Promise<void> {
    if (await modelConnectionsStore.connect()) {
      void app.loadMe();
      void settingsStore.load();
    }
  }

  private async openPage(target: string, failure: string): Promise<boolean> {
    const opened = await app.openExternal(target);
    if (!opened) modelOAuthStore.error = failure;
    return opened;
  }

  private async startSignIn(): Promise<void> {
    if (await modelConnectionsStore.startOAuth() && modelOAuthStore.oauth?.mode === 'auth-url') {
      await this.openPage(modelOAuthStore.oauth.verificationUri, t('Could not open the sign-in page. Try again.'));
    }
  }

  private async openSignInPage(): Promise<void> {
    const oauth = modelOAuthStore.oauth;
    if (oauth === null) return;
    if (oauth.mode === 'device-code') {
      const copied = await putClipboard(oauth.userCode ?? '');
      if (!copied) {
        modelOAuthStore.error = t('Could not copy the code. Try again.');
        return;
      }
      if (modelOAuthStore.pageOpen) return;
    }
    const opened = await this.openPage(oauth.verificationUri, t('Could not open the sign-in page. Try again.'));
    modelOAuthStore.markPageOpen(opened);
  }

  private oauthHost(): string {
    const target = modelOAuthStore.oauth?.verificationUri ?? '';
    try {
      return url.URL.parseURL(target).host;
    } catch (err) {
      return '';
    }
  }

  private needsSignInControl(): boolean {
    const credential = modelConnectionsStore.credential;
    return credential?.authKind !== 'oauth' || credential.reconnectRequired === true
      || credential.signInExpiresAt !== undefined;
  }

  private signInButtonLabel(): string {
    if (modelOAuthStore.pending) return t('Starting…');
    if (modelConnectionsStore.credential?.authKind === 'oauth') return t('Sign in again');
    if (modelConnectionsStore.selectedModel?.signInSetup !== undefined) return t('2. Get a sign-in code');
    return modelConnectionsStore.selectedModel?.oauthLabel ?? t('Sign in');
  }

  private expiryDaysText(days: number): string {
    const values: Record<string, string | number> = {};
    values['days'] = days;
    return t('Your sign-in ends in {days} days.', values);
  }

  private disconnectTitle(name: string): string {
    const values: Record<string, string | number> = {};
    values['name'] = name;
    return t('Disconnect {name}?', values);
  }

  private signInHostText(): string {
    const values: Record<string, string | number> = {};
    values['host'] = this.oauthHost();
    return t('Sign in at {host}, then paste the code it shows you here.', values);
  }

  private openHostLabel(): string {
    const values: Record<string, string | number> = {};
    values['host'] = this.oauthHost();
    return t('Open {host}', values);
  }

  private codeHostLabel(): string {
    const values: Record<string, string | number> = {};
    values['host'] = this.oauthHost();
    return t('Code from {host}', values);
  }

  private waitingCodeText(): string {
    const values: Record<string, string | number> = {};
    values['minutes'] = Math.ceil((modelOAuthStore.oauth?.expiresInSeconds ?? 0) / 60);
    return t('Waiting for you to sign in. The code expires in about {minutes} minutes.', values);
  }

  private serverCredentialsNote(): string {
    const values: Record<string, string | number> = {};
    values['source'] = modelConnectionsStore.me?.hostCredentialSource ?? '';
    values['provider'] = modelConnectionsStore.selectedModel?.providerName ?? modelConnectionsStore.provider;
    return t("Uses this server's own {source} credentials to access {provider}.", values);
  }

  private expiryWarning(): string {
    const expiresAt = modelConnectionsStore.credential?.signInExpiresAt;
    if (expiresAt === undefined || modelConnectionsStore.credential?.reconnectRequired === true) return '';
    const target = Date.parse(expiresAt);
    const days = !Number.isFinite(target) || target <= Date.now() ? 0
      : Math.floor((target - Date.now()) / (24 * 60 * 60 * 1000));
    if (days <= 0) return t('Your sign-in ends today.');
    if (days === 1) return t('Your sign-in ends tomorrow.');
    return this.expiryDaysText(days);
  }

  private connectionModels(): ConnectionModelView[] {
    const credential = modelConnectionsStore.credential;
    return credential === null ? [] : connectionModels(credential, modelConnectionsStore.catalog);
  }

  private visibleConnectionModels(): ConnectionModelView[] {
    const query = this.connectionSearch.trim().toLowerCase();
    return this.connectionModels().filter((model: ConnectionModelView): boolean =>
      !query || `${model.label} ${model.id}`.toLowerCase().includes(query));
  }

  private openModelSettings(modelId: string): void {
    const credential = modelConnectionsStore.credential;
    if (credential === null) return;
    const route: ThreadRoute = {
      botId: '', groupId: '', title: '', credentialId: credential.id, modelId: modelId,
      spaceId: modelConnectionRequest(this.requestId)?.spaceId,
    };
    this.stack.pushPathByName('modelSettings', route);
  }

  private async confirmDisconnect(): Promise<void> {
    const credential = modelConnectionsStore.credential;
    if (credential === null) return;
    const preview = await modelConnectionsStore.disconnectPreview();
    const warning = modelDisconnectWarning(preview);
    const name = this.headerTitle();
    const buttons: AlertDialogButtonOptions[] = [
      { value: t('Cancel'), action: (): void => {} },
      { value: t('Disconnect'), fontColor: appearance.tokens().destructive,
        action: (): void => {
          void modelConnectionsStore.disconnect().then((done: boolean): void => {
            if (done && this.active) {
              this.closeRequest();
              this.stack.pop();
            }
          });
        } },
    ];
    this.getUIContext().showAlertDialog({
      title: this.disconnectTitle(name),
      message: [t('This removes the connection from every space.'), warning]
        .filter((part: string): boolean => !!part).join('\n\n'),
      autoCancel: true,
      buttons: buttons,
    });
  }

  @Builder
  providerMenu() {
    Menu() {
      ForEach(modelConnectionsStore.providers, (provider: ProviderChoice): void => {
        MenuItem({ content: provider.name }).onClick((): void => {
          modelConnectionsStore.chooseProvider(provider.id, provider.baseUrl ?? '');
        })
      }, (provider: ProviderChoice): string => `${provider.id}:${provider.baseUrl ?? ''}`)
    }
  }

  @Builder
  compatibleForm() {
    Column({ space: 14 }) {
      if (modelConnectionsStore.endpointPreset === undefined) {
        Field({ label: t('Server URL'), placeholder: 'http://127.0.0.1:8000/v1',
          value: modelConnectionsStore.baseUrl, disabled: modelConnectionsStore.busy,
          onChange: (value: string): void => { modelConnectionsStore.edit('baseUrl', value); } })
      }
      if (modelConnectionsStore.acceptsKey) {
        if (!modelConnectionsStore.compatibleKeyRequired) {
          ModelSettingsRow({ title: t('API key'), chevron: true,
            onTap: (): void => { modelConnectionsStore.showApiKey = !modelConnectionsStore.showApiKey; } })
        }
        if (modelConnectionsStore.compatibleKeyRequired || modelConnectionsStore.showApiKey) {
          Field({ label: t('API key'),
            placeholder: modelConnectionsStore.credential?.hasKey === true ? t('Paste a replacement key')
              : modelConnectionsStore.compatibleKeyRequired ? '' : t('Optional'),
            value: modelConnectionsStore.apiKey, secure: true, disabled: modelConnectionsStore.busy,
            onChange: (value: string): void => { modelConnectionsStore.edit('apiKey', value); } })
        }
      }
      ActionButton({ label: modelConnectionsStore.pending === 'probe' ? t('Finding…') : t('Test connection'),
        kind: 'secondary', busy: modelConnectionsStore.pending === 'probe',
        disabled: !modelConnectionsStore.probeReady,
        onTap: (): void => { void modelConnectionsStore.probe(); } })
      if (modelConnectionsStore.compatibleRows.length > 0) {
        ModelSettingsRow({ title: t('Model'),
          value: this.showFoundModels() ? this.foundModelValue() : '', chevron: true,
          onTap: (): void => {
            modelConnectionsStore.showModelPicker = !modelConnectionsStore.showModelPicker;
          } })
        if (modelConnectionsStore.showModelPicker) {
          if (modelConnectionsStore.compatibleRows.length >= 6) {
            ModelSearchField({ value: modelConnectionsStore.modelSearch,
              onChange: (value: string): void => { modelConnectionsStore.edit('modelSearch', value); } })
          }
          Column() {
            ForEach(modelConnectionsStore.visibleCompatibleModels, (id: string): void => {
              Row() {
                ModelSettingsRow({ title: modelConnectionsStore.modelDisplayLabel(id),
                  selected: id === modelConnectionsStore.modelId, disabled: modelConnectionsStore.busy,
                  onTap: (): void => {
                    modelConnectionsStore.chooseModel(id);
                    modelConnectionsStore.showModelPicker = false;
                  } }).layoutWeight(1)
                Toggle({ type: ToggleType.Switch,
                  isOn: id === modelConnectionsStore.modelId
                    || modelConnectionsStore.enabledModelIds.includes(id) })
                  .selectedColor(appearance.tokens().primary)
                  .enabled(!modelConnectionsStore.busy && id !== modelConnectionsStore.modelId)
                  .accessibilityText(modelConnectionsStore.modelDisplayLabel(id))
                  .onChange((enabled: boolean): void => {
                    modelConnectionsStore.toggleModelEnabled(id, enabled);
                  })
                  .padding({ right: 16 })
              }.width('100%').backgroundColor(appearance.tokens().card)
            }, (id: string): string => id)
            ModelSettingsRow({ title: t('Other model…'), disabled: modelConnectionsStore.busy,
              onTap: (): void => { modelConnectionsStore.chooseManualModel(); } })
          }.width('100%').clip(true).borderRadius(12)
        }
      }
      if (!this.showFoundModels()) {
        Field({ label: t('Model id'), placeholder: 'exact-model-id', value: modelConnectionsStore.modelId,
          disabled: modelConnectionsStore.busy,
          onChange: (value: string): void => { modelConnectionsStore.edit('modelId', value); } })
        if (modelConnectionsStore.compatibleRows.length > 0) {
          ModelSettingsRow({ title: t('Use a found model'), tinted: true,
            onTap: (): void => { modelConnectionsStore.useFoundModel(); } })
        }
      }
      if (isUnlistedCompatibleModel(modelConnectionsStore.modelId, modelConnectionsStore.probeModels)) {
        ModelSecondaryText({ text: t('The server didn’t list this model.') })
      }
      ModelSettingsRow({ title: t('Advanced'), chevron: true,
        onTap: (): void => { modelConnectionsStore.showAdvanced = !modelConnectionsStore.showAdvanced; } })
      if (modelConnectionsStore.showAdvanced) {
        ModelMenuRow({ label: t('Protocol'), value: this.protocolLabel(), choices: this.protocolChoices(),
          selected: modelConnectionsStore.apiProtocol, disabled: modelConnectionsStore.busy,
          onSelect: (value: string): void => { modelConnectionsStore.edit('apiProtocol', value); } })
        HeaderRowsEditor({ rows: this.headers(), savedNames: modelConnectionsStore.credential?.headerNames ?? [],
          endpointMatches: modelConnectionsStore.credential !== null
            && sameCompatibleModelEndpoint(modelConnectionsStore.credential?.baseUrl ?? '',
              modelConnectionsStore.baseUrl),
          disabled: modelConnectionsStore.busy,
          onChange: (rows): void => { modelConnectionsStore.setHeaderRows(rows); } })
      }
      ActionButton({ label: modelConnectionsStore.pending === 'connect' ? t('Saving…') : t('Save'),
        busy: modelConnectionsStore.pending === 'connect', disabled: !modelConnectionsStore.connectReady,
        onTap: (): void => { void this.submit(); } })
    }.width('100%')
  }

  @Builder
  oauthControls() {
    Column({ space: 12 }) {
      if (modelConnectionsStore.selectedModel?.signInSetup !== undefined
        && (modelOAuthStore.oauth !== null || this.needsSignInControl())) {
        ModelSettingsRow({ title: `1. ${modelConnectionsStore.selectedModel.signInSetup.label}`,
          detail: modelConnectionsStore.selectedModel.signInSetup.note ?? '', chevron: true,
          onTap: (): void => {
            void this.openPage(modelConnectionsStore.selectedModel!.signInSetup!.url,
              t('Could not open security settings. Try again.'));
          } })
      }
      if (modelOAuthStore.oauth !== null) {
        if (modelOAuthStore.oauth.mode === 'auth-url') {
          ModelSecondaryText({ text: this.signInHostText() })
          ActionButton({ label: this.openHostLabel(), kind: 'secondary',
            onTap: (): void => { void this.openSignInPage(); } })
          Field({ label: this.codeHostLabel(), placeholder: t('Paste code'),
            value: modelOAuthStore.pasteCode, disabled: modelOAuthStore.pending,
            onChange: (value: string): void => { modelOAuthStore.pasteCode = value; } })
          ActionButton({ label: t('Submit'), kind: 'secondary', busy: modelOAuthStore.pending,
            disabled: !modelOAuthStore.pasteCode.trim(),
            onTap: (): void => { void modelConnectionsStore.submitOAuthCode(); } })
        } else {
          ModelSecondaryText({ text: t('In your browser, sign in and paste this code when asked. Then return to Rakazo.') })
          Text(modelOAuthStore.oauth.userCode ?? '')
            .fontSize(typeScale.title.fontSize).fontColor(appearance.tokens().foreground)
            .textAlign(TextAlign.Center).width('100%').padding(12)
          ActionButton({ label: modelOAuthStore.pageOpen ? t('Copy code') : t('Copy code and open'),
            onTap: (): void => { void this.openSignInPage(); } })
          ModelSecondaryText({ text: this.waitingCodeText() })
        }
        ActionButton({ label: modelOAuthStore.oauth.mode === 'device-code' ? t('Get a new code') : t('Start over'),
          kind: 'secondary', onTap: (): void => { void this.startSignIn(); } })
      } else if (this.needsSignInControl()) {
        if (this.expiryWarning()) ModelSecondaryText({ text: this.expiryWarning(), warning: true })
        ActionButton({ label: this.signInButtonLabel(), kind: 'secondary', busy: modelOAuthStore.pending,
          onTap: (): void => { void this.startSignIn(); } })
      }
    }.width('100%')
  }

  @Builder
  cliControls() {
    Column({ space: 12 }) {
      ErrorText({ message: modelConnectionsStore.cliProbeError })
      if (modelConnectionsStore.cliProbeError && modelConnectionsStore.selectedModel?.cliSignInCommand) {
        ModelSecondaryText({ text: t('Self-hosting setup: install the CLI on the computer running Rakazo, run this command to sign in, then select Verify.') })
        ModelSettingsRow({ title: modelConnectionsStore.selectedModel.cliSignInCommand,
          onTap: (): void => {
            void putClipboard(modelConnectionsStore.selectedModel!.cliSignInCommand!);
          } })
      }
      if (modelConnectionsStore.pending === 'cli' && modelConnectionsStore.cliModels.length === 0) {
        LoadingProgress().width(26).height(26).color(appearance.tokens().foreground)
      }
      if (modelConnectionsStore.cliModels.length > 0) {
        if (modelConnectionsStore.credential === null) {
          ModelMenuRow({ label: t('Model'), value: this.cliModelValue(),
            choices: modelConnectionsStore.cliModels.map((model): ModelMenuChoice => ({
              key: model.id, label: model.label,
            })), selected: modelConnectionsStore.modelId, disabled: modelConnectionsStore.busy,
            onSelect: (id: string): void => { modelConnectionsStore.chooseModel(id); } })
        }
        ActionButton({ label: modelConnectionsStore.pending === 'connect' ? t('Saving…')
          : modelConnectionsStore.credential !== null ? t('Save') : t('Connect'),
          busy: modelConnectionsStore.pending === 'connect', disabled: !modelConnectionsStore.connectReady,
          onTap: (): void => { void this.submit(); } })
        ActionButton({ label: modelConnectionsStore.pending === 'cli' ? t('Checking…') : t('Refresh models'),
          kind: 'secondary', disabled: modelConnectionsStore.busy,
          onTap: (): void => { void modelConnectionsStore.probeCli(); } })
      } else if (modelConnectionsStore.pending !== 'cli') {
        ActionButton({ label: t('Verify'), kind: 'secondary', disabled: modelConnectionsStore.busy,
          onTap: (): void => { void modelConnectionsStore.probeCli(); } })
      }
    }.width('100%')
  }

  private cliModelValue(): string {
    return modelConnectionsStore.cliModels.find((model): boolean =>
      model.id === modelConnectionsStore.modelId)?.label ?? t('Choose a model');
  }

  @Builder
  catalogForm() {
    Column({ space: 14 }) {
      if (modelConnectionsStore.provider === modelConnectionsStore.me?.hostCredentialProvider) {
        ModelSecondaryText({ text: this.serverCredentialsNote() })
        if (!this.ownKeyOpen && modelConnectionsStore.credential === null) {
          ModelSettingsRow({ title: t('Use your own key'), chevron: true,
            onTap: (): void => { this.ownKeyOpen = true; } })
        }
      }
      if (modelConnectionsStore.credential !== null || this.ownKeyOpen
        || modelConnectionsStore.provider !== modelConnectionsStore.me?.hostCredentialProvider) {
        if (modelConnectionsStore.subscriptionSignIn) this.oauthControls()
        if (modelConnectionsStore.acceptsKey || modelConnectionsStore.needsRouting) {
          if (modelConnectionsStore.needsRouting) {
            Field({ label: modelConnectionsStore.needsProject ? t('Project ID') : t('Account ID'),
              value: modelConnectionsStore.needsProject ? modelConnectionsStore.projectId
                : modelConnectionsStore.accountId, disabled: modelConnectionsStore.busy,
              onChange: (value: string): void => {
                modelConnectionsStore.edit(modelConnectionsStore.needsProject ? 'projectId' : 'accountId', value);
              } })
            if (modelConnectionsStore.needsGateway || modelConnectionsStore.needsProject) {
              Field({ label: modelConnectionsStore.needsProject ? t('Region') : t('Gateway ID'),
                value: modelConnectionsStore.needsProject ? modelConnectionsStore.region
                  : modelConnectionsStore.gatewayId, disabled: modelConnectionsStore.busy,
                onChange: (value: string): void => {
                  modelConnectionsStore.edit(modelConnectionsStore.needsProject ? 'region' : 'gatewayId', value);
                } })
            }
          }
          if (modelConnectionsStore.acceptsKey) {
            Field({ label: this.keyLabel(),
              placeholder: modelConnectionsStore.credential?.hasKey === true ? t('Paste a replacement key')
                : modelConnectionsStore.selectedModel?.keyPlaceholder ?? t('sk-…'),
              value: modelConnectionsStore.apiKey, secure: true, disabled: modelConnectionsStore.busy,
              onChange: (value: string): void => { modelConnectionsStore.edit('apiKey', value); } })
            if (modelConnectionsStore.credential === null && modelConnectionsStore.providerModels.length > 0) {
              ModelMenuRow({ label: t('Model'), value: this.catalogModelValue(), choices: this.catalogChoices(),
                selected: modelConnectionsStore.modelId, disabled: modelConnectionsStore.busy,
                onSelect: (id: string): void => { modelConnectionsStore.chooseModel(id); } })
            }
          }
          if (modelConnectionsStore.selectedModel?.dataRetentionControl === true) {
            ModelToggleRow({ label: t('Zero data retention'), value: modelConnectionsStore.zeroDataRetention,
              disabled: modelConnectionsStore.busy,
              onChange: (value: boolean): void => { modelConnectionsStore.setZeroDataRetention(value); } })
          }
          ActionButton({ label: modelConnectionsStore.pending === 'connect' ? t('Saving…')
            : modelConnectionsStore.gatewayOnlySave ? t('Save')
              : modelConnectionsStore.credential !== null ? t('Replace API key') : t('Connect API key'),
            kind: modelConnectionsStore.credential !== null ? 'secondary' : 'primary',
            busy: modelConnectionsStore.pending === 'connect', disabled: !modelConnectionsStore.connectReady,
            onTap: (): void => { void this.submit(); } })
        }
        if (modelConnectionsStore.isCli) this.cliControls()
        if (modelConnectionsStore.selectedModel?.auth === 'oauth'
          && !modelConnectionsStore.subscriptionSignIn) {
          ModelSecondaryText({ text: t('This subscription sign-in is not available in Rakazo yet. Use a deployment credential or choose another provider.') })
        }
      }
    }.width('100%')
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 18 }) {
          ModelPageHeader({ title: this.headerTitle(), onBack: (): void => { this.back(); } })
          if (this.guardFailed) {
            ErrorText({ message: t('Could not load model settings') })
            ActionButton({ label: t('Retry'), kind: 'secondary',
              onTap: (): void => { this.guardFailed = false; void this.checkAccountPolicy(); } })
          }
          if (!this.guardReady && !this.guardFailed) {
            Row() { LoadingProgress().width(28).height(28).color(appearance.tokens().foreground) }
              .width('100%').justifyContent(FlexAlign.Center).padding(30)
          }
          if (this.guardReady && modelConnectionsStore.loading && !modelConnectionsStore.loaded) {
            Row() { LoadingProgress().width(28).height(28).color(appearance.tokens().foreground) }
              .width('100%').justifyContent(FlexAlign.Center).padding(30)
          }
          if (this.guardReady) ErrorText({ message: modelConnectionsStore.loadError })
          if (this.guardReady && modelConnectionsStore.loadError) {
            ActionButton({ label: t('Retry'), kind: 'secondary',
              onTap: (): void => { void modelConnectionsStore.load(); } })
          }
          if (this.guardReady && modelConnectionsStore.loaded) {
            if (!modelConnectionsStore.provider) {
              ModelSettingsRow({ title: t('Provider'), value: this.providerValue(), chevron: true, interactive: false })
                .bindMenu(this.providerMenu)
            } else if (modelConnectionsStore.isCompatible) {
              this.compatibleForm()
            } else {
              this.catalogForm()
            }
            ErrorText({ message: modelConnectionsStore.error || modelOAuthStore.error })
            if (modelConnectionsStore.savedNotice && !modelConnectionsStore.error) {
              ModelSecondaryText({ text: modelConnectionsStore.savedNotice })
            }
            if (modelConnectionsStore.starterRecoveryAvailable) {
              ActionButton({ label: t('Try with Rakazo credits'), kind: 'secondary',
                onTap: (): void => { this.recoverStarterCredits(); } })
            }
            if (modelConnectionsStore.credential !== null) {
              if (this.connectionModels().length >= 6) {
                ModelSearchField({ value: this.connectionSearch,
                  onChange: (value: string): void => { this.connectionSearch = value; } })
              }
              if (this.connectionModels().length > 0) {
                Column({ space: 6 }) {
                  Text(t('Models')).fontSize(typeScale.secondary.fontSize)
                    .fontColor(appearance.tokens().mutedForeground).width('100%').padding({ left: 4 })
                  Column() {
                    ForEach(this.visibleConnectionModels(), (model: ConnectionModelView): void => {
                      ModelSettingsRow({ title: model.label, chevron: true,
                        onTap: (): void => { this.openModelSettings(model.id); } })
                    }, (model: ConnectionModelView): string => model.id)
                    if (this.visibleConnectionModels().length === 0) {
                      ModelSettingsRow({ title: t('No matching models'), disabled: true })
                    }
                  }.width('100%').clip(true).borderRadius(12)
                }
              }
              ActionButton({ label: modelConnectionsStore.pending === 'disconnect'
                ? t('Disconnecting…') : t('Disconnect'), kind: 'destructive',
                busy: modelConnectionsStore.pending === 'disconnect', disabled: modelConnectionsStore.busy,
                onTap: (): void => { void this.confirmDisconnect(); } })
            }
          }
        }.width('100%').padding(20)
      }
      .width('100%').height('100%').align(Alignment.Top).backgroundColor(appearance.tokens().background)
      .scrollBar(BarState.Off)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
    .onBackPressed((): boolean => {
      if (modelConnectionsStore.busy) return true;
      this.closeRequest();
      return false;
    })
  }
}
