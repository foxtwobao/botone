// Inline app_connect card. Managed apps use connections/*; built-in MCP presets use their own
// OAuth, device or install flows. Server terminal status always wins over the local bridge.
import { url } from '@kit.ArkTS';
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { ActionButton, ErrorText, Field } from '../../../uikit/controls';
import { t } from '../../../i18n/i18n';
import { app } from '../../../app/app-state';
import { foreground } from '../../../realtime/foreground';
import { asRecord } from '../../../contract/decode';
import {
  decodeConnections,
  decodeIntegrationServers,
  decodeSourcePresets,
} from '../../../contract/decode-integrations';
import type {
  ConnectionView,
  McpServerIntegrationView,
  McpSourcePresetView,
} from '../../../contract/decode-integrations';
import type { AppConnectBlockView } from '../../../thread/block-view';
import { ConnectorIcon, IntegrationCompactButton } from '../catalog/integration-controls';
import { integrationSender } from '../catalog/integration-transport';
import { ConnectionOAuthController } from './connection-oauth';
import type { ConnectionOAuthState } from './connection-oauth';
import {
  DeviceFlowController,
  appConnectAccountState,
  appConnectParentState,
  appConnectedInput,
  appConnectRequest,
  appPresetCardOnServer,
  appMcpConnectInput,
  mcpEndpointRequiresOAuthClient,
  mcpPresetFormState,
  mcpPresetInstallInput,
} from './app-connect-rules';
import type { DeviceFlowState, McpPresetFormState, AppConnectAccountRuleInput,
  AppConnectAccountRuleState, AppConnectParentState } from './app-connect-rules';
import { IntegrationOAuthSheet } from './oauth-web-sheet';
import { McpOAuthController, MCP_OAUTH_NOT_REQUESTED, decodeMcpServer, decodeMcpServers, mcpApprovalSetup, mcpOAuthClientUpdateInput } from '../../approvals/mcp-oauth-controller';
import type { McpOAuthClientValues, McpOAuthServerView, McpOAuthSetupResult, McpOAuthState } from '../../approvals/mcp-oauth-controller';
import { McpOAuthClientSetup } from '../../approvals/mcp-oauth-client-setup';
import { mcpOAuthBeginInput } from '../../approvals/mcp-approval-controller';
import { putClipboard } from '../../chat/bubble-clipboard';

@ComponentV2
export struct AppConnectCard {
  @Param card: AppConnectBlockView = {
    kind: 'app_connect', organizationConnectionId: '', accountParentId: '', accountServerId: '', connectorId: '',
    provider: '', name: '', description: '', logo: null, status: 'pending',
  };
  @Param botId: string = '';
  @Param threadId: string = '';
  @Param messageId: string = '';
  @Param readOnly: boolean = false;
  @Local revision: number = 0;
  @Local localStatus: string = 'pending';
  @Local preset: McpSourcePresetView | null = null;
  @Local endpointUrl: string = '';
  @Local token: string = '';
  @Local deviceCopied: boolean = false;
  @Local actionPending: boolean = false;
  @Local actionError: string = '';
  @Local accountError: string = '';
  @Local accountName: string = '';
  @Local addingAccount: boolean = false;
  @Local createdServerId: string = '';
  @Local setupServer: McpOAuthServerView | null = null;
  @Local setupReadOnly: boolean = false;
  @Local connections: ConnectionView[] = [];
  @Local accountServers: McpServerIntegrationView[] = [];
  @Local accountsLoaded: boolean = false;
  @Local accountsLoading: boolean = false;
  private connection: ConnectionOAuthController = new ConnectionOAuthController(integrationSender(''),
    async (authorizationUrl: string): Promise<boolean> => await app.openExternal(authorizationUrl),
    (read: () => void): (() => void) => foreground.subscribe((isForeground: boolean): void => {
      if (isForeground) read();
    }));
  private device: DeviceFlowController = new DeviceFlowController(
    (procedure: string, input: Record<string, Object>): Promise<Object> => integrationSender('')(procedure, input));
  private mcpOAuth: McpOAuthController = new McpOAuthController(
    (procedure: string, input: Record<string, Object>): Promise<Object> => integrationSender('')(procedure, input),
    async (): Promise<boolean> => await this.completeCard(),
    async (error: Object): Promise<McpOAuthSetupResult> => {
      const servers = decodeMcpServers(await integrationSender('')('mcp/servers/list', {}));
      const id = this.setupServer?.id ?? this.createdServerId;
      const endpoint = this.setupServer?.endpoint ?? this.formState().endpoint;
      return mcpApprovalSetup(error, id, endpoint, servers);
    });
  private active: boolean = false;
  private offConnection: (() => void) | null = null;
  private offDevice: (() => void) | null = null;
  private offMcp: (() => void) | null = null;
  private managedGeneration: number = 0;

  aboutToAppear(): void {
    this.active = true;
    this.localStatus = this.card.status;
    if (this.offConnection === null) {
      this.offConnection = this.connection.subscribe((): void => { if (this.active) this.revision += 1; });
    }
    if (this.offDevice === null) {
      this.offDevice = this.device.subscribe((): void => { if (this.active) this.revision += 1; });
    }
    if (this.offMcp === null) {
      this.offMcp = this.mcpOAuth.subscribe((): void => {
        if (!this.active) return;
        this.revision += 1;
        if (this.mcpOAuth.snapshot().setup !== null || this.mcpOAuth.snapshot().setupReadOnly) {
          this.setupServer = this.mcpOAuth.snapshot().setup;
          this.setupReadOnly = this.mcpOAuth.snapshot().setupReadOnly;
        }
      });
    }
    void this.loadPreset();
    void this.loadConnections();
    void this.loadAccounts();
  }

  aboutToDisappear(): void {
    // A system authorization browser covers the card; its bounded connection flow must survive.
    const externalAuthorization = this.connectionState().pending && this.connectionState().authorizationUrl.length > 0;
    this.active = false;
    this.offConnection?.();
    this.offConnection = null;
    this.offDevice?.();
    this.offDevice = null;
    this.offMcp?.();
    this.offMcp = null;
    if (externalAuthorization) {
      this.device.cancel();
      this.mcpOAuth.cancel();
    } else {
      this.cancelAttempts();
    }
  }

  @Monitor('card')
  onCard(): void {
    if (this.card.status === 'connected') this.cancelAttempts();
    else this.localStatus = 'pending';
    void this.loadPreset();
    void this.loadConnections();
    void this.loadAccounts();
  }

  private cancelAttempts(): void {
    this.managedGeneration += 1;
    this.connection.cancel();
    this.device.cancel();
    this.mcpOAuth.cancel();
    this.actionPending = false;
  }

  private connectionState(): ConnectionOAuthState {
    void this.revision;
    return this.connection.snapshot();
  }

  private deviceState(): DeviceFlowState {
    void this.revision;
    return this.device.snapshot();
  }

  private mcpState(): McpOAuthState {
    void this.revision;
    return this.mcpOAuth.snapshot();
  }

  private async loadPreset(): Promise<void> {
    if (this.card.connectorId !== 'mcp_preset') return;
    try {
      const presets = decodeSourcePresets(await integrationSender('')('capabilities/sourcePresets', {}));
      const found = presets?.find((preset: McpSourcePresetView): boolean =>
        preset.id.toLowerCase() === this.card.provider.toLowerCase()) ?? null;
      if (found === null) throw new Error(t('Could not authorize this app'));
      this.preset = found;
      this.endpointUrl = found.defaultUrl;
    } catch (error) {
      this.actionError = error instanceof Error ? error.message : t('Could not authorize this app');
    }
  }

  private async loadConnections(): Promise<void> {
    if (!this.card.organizationConnectionId) return;
    try {
      this.connections = decodeConnections(await integrationSender('')('connections/list', {})) ?? [];
    } catch (error) {
      this.actionError = error instanceof Error ? error.message : t('Could not authorize this app');
    }
  }

  private async loadAccounts(): Promise<void> {
    if (!this.card.accountParentId && !this.card.accountServerId) return;
    this.accountError = '';
    this.accountsLoading = true;
    try {
      const decoded = decodeIntegrationServers(await integrationSender('')('mcp/servers/list', {}));
      if (decoded === null) throw new Error(t('Could not load MCP servers'));
      this.accountServers = decoded;
      this.accountsLoaded = true;
      if (this.card.accountServerId && this.createdServerId === this.card.accountServerId) this.createdServerId = '';
    } catch (error) {
      this.accountError = error instanceof Error ? error.message : t('Could not load MCP servers');
    } finally {
      this.accountsLoading = false;
    }
  }

  private sharedConnection(): ConnectionView | null {
    return this.connections.find((row: ConnectionView): boolean => row.id === this.card.organizationConnectionId) ?? null;
  }

  private canAuthorize(): boolean {
    return !this.card.organizationConnectionId || this.sharedConnection()?.manageable === true;
  }

  private status(): string {
    if (this.card.status === 'connected' || this.sharedConnection()?.status === 'connected'
      || this.connectionState().status === 'connected') return 'connected';
    return this.localStatus;
  }

  private formState(): McpPresetFormState {
    return mcpPresetFormState(this.preset, this.endpointUrl, this.token);
  }

  private boundAccountId(): string {
    return this.createdServerId || this.card.accountServerId;
  }

  private savedAccount(): McpServerIntegrationView | null {
    const id = this.boundAccountId();
    return this.accountServers.find((server: McpServerIntegrationView): boolean => server.id === id) ?? null;
  }

  private missingAccount(): boolean {
    return this.accountsLoaded && Boolean(this.boundAccountId()) && this.savedAccount() === null;
  }

  private parentState(): AppConnectParentState {
    return appConnectParentState({
      parentId: this.card.accountParentId,
      boundAccountId: this.boundAccountId(),
      accountsLoaded: this.accountsLoaded,
      accountsLoading: this.accountsLoading,
    });
  }

  private needsParent(): boolean {
    return this.parentState().needsParent;
  }

  private loadingParent(): boolean {
    return this.parentState().loadingParent;
  }

  private retryParent(): boolean {
    return this.parentState().retryParent;
  }

  private accountId(): string {
    return this.missingAccount() ? '' : this.boundAccountId();
  }

  private family(): McpServerIntegrationView[] {
    if (!this.card.accountParentId || this.boundAccountId()) return [];
    return this.accountServers.filter((server: McpServerIntegrationView): boolean =>
      server.id === this.card.accountParentId || server.accountOfId === this.card.accountParentId);
  }

  private connectedAccounts(): McpServerIntegrationView[] {
    return this.family().filter((server: McpServerIntegrationView): boolean => server.enabled && server.oauthStatus === 'connected');
  }

  private existingAccount(): McpServerIntegrationView | null {
    return this.connectedAccounts().find((server: McpServerIntegrationView): boolean => server.id === this.card.accountParentId) ?? null;
  }

  private accountTitle(): string {
    return this.savedAccount()?.name ?? '';
  }

  private accountRules(editClient: boolean = false, useExisting: boolean = false): AppConnectAccountRuleState {
    const input: AppConnectAccountRuleInput = {
      parentId: this.card.accountParentId, accountId: this.accountId(), missingAccount: this.missingAccount(),
      explicitAdding: this.addingAccount, existing: this.existingAccount() !== null, accountName: this.accountName,
      editClient: editClient, useExisting: useExisting,
    };
    return appConnectAccountState(input);
  }

  private showAccountName(): boolean {
    return this.accountRules().adding;
  }

  private missingAccountName(): boolean {
    return this.accountRules().missingName;
  }

  private canEditOAuth(): boolean {
    return this.setupServer === null && Boolean(this.card.accountParentId || this.accountId()) && !this.missingAccount()
      && (!this.showAccountName() || this.existingAccount() !== null)
      && mcpEndpointRequiresOAuthClient(this.formState().endpoint);
  }

  private busy(): boolean {
    return ((this.actionPending || this.connectionState().pending) && !this.connectionState().slow)
      || this.deviceState().pending || this.mcpState().pending;
  }

  private presetCardOnServer(): boolean {
    return appPresetCardOnServer(this.card, this.preset, this.botId, this.threadId, this.messageId);
  }

  private async completeCard(): Promise<boolean> {
    if (this.readOnly) return false;
    // Every caller has server proof: already_connected, a cardError-free OAuth completion, or a
    // successful device/token install. Fixed preset OAuth has already marked this card on server.
    if (!this.presetCardOnServer()) {
      await integrationSender('')('onboarding/appConnected', appConnectedInput(this.botId, this.threadId, this.card, this.messageId));
    }
    this.token = '';
    this.localStatus = 'connected';
    return true;
  }

  private async startManaged(): Promise<void> {
    if (this.readOnly || this.busy() || !this.threadId || !this.canAuthorize() || this.needsParent()) return;
    const generation = ++this.managedGeneration;
    this.actionPending = true;
    this.actionError = '';
    try {
      const request = appConnectRequest(this.card);
      if (await this.connection.begin(request.procedure, request.input, true)
        && generation === this.managedGeneration
        && await this.connection.settled()
        && generation === this.managedGeneration
        && this.connectionState().status === 'connected') {
        await this.completeCard();
      }
    } catch (error) {
      if (generation === this.managedGeneration) {
        this.actionError = error instanceof Error ? error.message : t('Could not authorize this app');
      }
    } finally {
      if (generation === this.managedGeneration) this.actionPending = false;
    }
  }

  private async startDevice(): Promise<void> {
    const preset = this.preset;
    if (preset === null || this.readOnly || this.busy()) return;
    this.actionPending = true;
    this.actionError = '';
    this.deviceCopied = false;
    try {
      if (await this.device.begin(preset.id)) {
        const prompt = this.deviceState();
        await putClipboard(prompt.userCode);
        await app.openExternal(prompt.verificationUri);
        if (await this.device.settled() && this.deviceState().connected) await this.completeCard();
        else if (this.deviceState().error === 'expired') this.actionError = t('Sign-in expired. Try again.');
        else if (this.deviceState().error === 'denied') this.actionError = t('Sign-in cancelled. Try again.');
      }
    } catch (error) {
      this.actionError = error instanceof Error ? error.message : t('Could not authorize this app');
    } finally {
      this.actionPending = false;
    }
  }

  private appCard(): Record<string, Object> {
    const card: Record<string, Object> = {};
    card['botId'] = this.botId;
    card['threadId'] = this.threadId;
    card['messageId'] = this.messageId;
    card['appProvider'] = this.card.provider;
    return card;
  }

  private async startMcpOAuth(editClient: boolean, useExisting: boolean): Promise<void> {
    const preset = this.preset;
    if (preset === null || this.readOnly || this.busy() || !this.threadId || !this.messageId || this.missingAccountName() || this.needsParent()) return;
    this.actionPending = true;
    this.actionError = '';
    try {
      const account = this.accountRules(editClient, useExisting);
      const input = appMcpConnectInput(preset, this.formState().endpoint, this.card, this.botId, this.threadId,
        this.messageId, account.requestAccountId, account.createAccount ? this.accountName.trim() : '',
        editClient, true, account.createAccount);
      const result = asRecord(await integrationSender('')('mcp/servers/connect', input));
      const server = decodeMcpServer(result?.['server']);
      if (server !== null) {
        this.createdServerId = server.id;
        this.accountsLoaded = false;
        if (result?.['setupRequired'] === true) {
          this.setupServer = server.manageable ? server : null;
          this.setupReadOnly = !server.manageable;
          return;
        }
      }
      const signIn = asRecord(result?.['signIn']);
      const status = signIn?.['status'];
      if (signIn !== null && status === 'authorization_required' && typeof signIn['sessionId'] === 'string'
        && typeof signIn['authorizationUrl'] === 'string') {
        this.mcpOAuth.adopt(signIn['sessionId'] as string, signIn['authorizationUrl'] as string);
      } else if (status === 'already_connected') await this.completeCard();
      else if (status === 'authorization_not_requested') {
        this.actionError = t('This server did not request browser authorization.');
      } else if (status !== 'authorization_required') throw new Error(t('Could not authorize this app'));
    } catch (error) {
      this.actionError = error instanceof Error ? error.message : t('Could not authorize this app');
    } finally {
      this.actionPending = false;
    }
  }

  private async saveSetup(values: McpOAuthClientValues): Promise<boolean> {
    const server = this.setupServer;
    if (this.readOnly || server === null) return false;
    const update = mcpOAuthClientUpdateInput(server, values);
    update['card'] = this.appCard();
    const begin = mcpOAuthBeginInput(this.botId, server.id, this.threadId, this.messageId, server.endpoint);
    const card = asRecord(begin['card']);
    if (card !== null) card['appProvider'] = this.card.provider;
    return await this.mcpOAuth.saveAndBegin(update, begin, 'error');
  }

  private async installPreset(): Promise<void> {
    const preset = this.preset;
    if (preset === null || this.readOnly || this.busy() || !this.formState().canSubmit) return;
    this.actionPending = true;
    this.actionError = '';
    try {
      await integrationSender('')('capabilities/install', mcpPresetInstallInput(preset,
        this.formState().endpoint, this.formState().needsToken ? this.formState().token : ''));
      await this.completeCard();
    } catch (error) {
      this.actionError = error instanceof Error ? error.message : t('Could not authorize this app');
    } finally {
      this.actionPending = false;
    }
  }

  private authorize(): void {
    if (this.readOnly || this.busy() || this.status() === 'connected' || !this.threadId || !this.canAuthorize() || this.missingAccountName() || this.needsParent()) return;
    if (this.card.connectorId !== 'mcp_preset') {
      void this.startManaged();
      return;
    }
    if (this.preset === null || !this.formState().canSubmit) return;
    if (this.formState().hasDeviceFlow) void this.startDevice();
    else if (this.formState().authMode === 'oauth') void this.startMcpOAuth(false, false);
    else void this.installPreset();
  }

  private failure(): string {
    const failure = this.actionError || this.connectionState().error || this.mcpState().error || this.deviceState().error;
    if (failure === 'oauth_denied') return t('Authorization was denied');
    if (failure === MCP_OAUTH_NOT_REQUESTED) return t('This server did not request browser authorization.');
    if (failure === 'oauth_open_failed') return t('Could not sign in');
    if (failure === 'oauth_invalid') return t('Could not sign in');
    if (failure === 'denied') return t('Sign-in cancelled. Try again.');
    if (failure === 'expired') return t('Sign-in expired. Try again.');
    return failure;
  }

  private async copyDeviceCode(): Promise<void> {
    this.deviceCopied = await putClipboard(this.deviceState().userCode);
  }

  @Builder
  mcpSheet() {
    IntegrationOAuthSheet({
      authorizationUrl: this.mcpState().authorizationUrl,
      onCallback: (target: string): void => {
        const params = url.URL.parseURL(target).params;
        void this.mcpOAuth.callback(params.get('code') ?? '', params.get('state') ?? '',
          params.get('error') ?? '', params.get('error_description') ?? '');
      },
      onCancel: (): void => { this.mcpOAuth.cancel(); },
    })
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 12 }) {
        ConnectorIcon({ logo: this.card.logo ?? '', name: this.card.name })
        Column({ space: 3 }) {
          Text(this.accountTitle() || this.card.name)
            .fontSize(typeScale.headline.fontSize)
            .fontWeight(FontWeight.Medium)
            .fontColor(appearance.tokens().foreground)
            .maxLines(2)
          Text(this.card.organizationConnectionId ? t('Organization') : this.card.description)
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .maxLines(2)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        if (this.status() === 'connected') {
          Text(t('Connected'))
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().success)
        } else if (this.card.organizationConnectionId && !this.canAuthorize()) {
          Text(t('Needs sign-in'))
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
        }
      }
      .width('100%')
      if (this.status() !== 'connected' && !this.readOnly && this.canAuthorize() && this.threadId) {
        if (this.setupServer === null) {
          if (this.retryParent()) {
            ErrorText({ message: this.accountError })
            ActionButton({
              label: t('Retry loading accounts'), kind: 'primary', busy: false, disabled: false,
              onTap: (): void => { void this.loadAccounts(); },
            })
          } else {
            if (this.formState().needsUrl) {
              Field({
                label: t('Server URL'), placeholder: this.preset?.urlPlaceholder || 'https://example.com/mcp',
                value: this.endpointUrl, disabled: this.busy(),
                onChange: (value: string): void => { this.endpointUrl = value; },
              })
            }
            if (this.formState().needsToken) {
              Field({
                label: this.preset?.credentialHelpUrl ? t('Personal access token') : t('Bearer token'),
                value: this.token, secure: true, disabled: this.busy(),
                onChange: (value: string): void => { this.token = value; },
              })
            }
            if (this.preset?.connectHint) {
              Text(this.preset!.connectHint)
                .fontSize(typeScale.secondary.fontSize)
                .fontColor(appearance.tokens().mutedForeground)
                .width('100%')
            }
            if (this.preset?.credentialHelpUrl && this.formState().needsToken) {
              IntegrationCompactButton({ label: t('Create a personal access token'), onTap: (): void => {
                void app.openExternal(this.preset!.credentialHelpUrl);
              } })
            }
            ActionButton({
              label: this.busy() ? t('Connecting…') : this.showAccountName() ? t('Add account')
                : this.card.organizationConnectionId ? t('Reconnect')
                : this.card.accountParentId ? t('Sign in') : t('Connect'),
              kind: 'primary', busy: this.busy(),
              disabled: this.loadingParent() || this.missingAccountName() || (this.card.connectorId === 'mcp_preset'
                && (!this.formState().canSubmit || this.preset === null)),
              onTap: (): void => { this.authorize(); },
            })
          }
        }
        if (!this.needsParent()) {
          if (this.accountError) {
            ErrorText({ message: this.accountError })
            IntegrationCompactButton({ label: t('Retry loading accounts'), onTap: (): void => { void this.loadAccounts(); } })
          }
          ForEach(this.connectedAccounts(), (account: McpServerIntegrationView): void => {
            Row({ space: 8 }) {
              Text(account.name)
                .fontSize(typeScale.secondary.fontSize)
                .fontColor(appearance.tokens().foreground)
                .layoutWeight(1)
              if (account.id === this.existingAccount()?.id) {
                IntegrationCompactButton({ label: t('Use existing'), disabled: this.busy(),
                  onTap: (): void => { void this.startMcpOAuth(false, true); } })
              } else {
                Text(t('Connected'))
                  .fontSize(typeScale.secondary.fontSize)
                  .fontColor(appearance.tokens().success)
              }
            }
            .width('100%')
          }, (account: McpServerIntegrationView): string => account.id)
          if (this.showAccountName()) {
            Field({
              label: t('Account name'), placeholder: this.existingAccount() !== null ? t('Account name (optional)') : t('Account name'),
              value: this.accountName, maxLength: 60, disabled: this.busy(),
              onChange: (name: string): void => { this.accountName = name; },
            })
          }
          if (this.canEditOAuth()) {
            IntegrationCompactButton({ label: t('Edit OAuth client'), disabled: this.busy(),
              onTap: (): void => { void this.startMcpOAuth(true, false); } })
          }
          if (this.deviceState().userCode) {
            Row({ space: 10 }) {
              Text(this.deviceState().userCode)
                .fontSize(typeScale.headline.fontSize)
                .fontColor(appearance.tokens().foreground)
                .layoutWeight(1)
              IntegrationCompactButton({ label: this.deviceCopied ? t('Copied') : t('Copy'),
                onTap: (): void => { void this.copyDeviceCode(); } })
              IntegrationCompactButton({ label: t('Open'), onTap: (): void => {
                void app.openExternal(this.deviceState().verificationUri);
              } })
            }
            .width('100%')
            .padding(10)
            .backgroundColor(appearance.tokens().secondary)
            .borderRadius(10)
          }
        }
        if (this.setupReadOnly) {
          Text(t('You do not have permission to manage this server.'))
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .width('100%')
        }
        if (this.setupServer !== null) {
          McpOAuthClientSetup({
            server: this.setupServer!, busy: this.busy(),
            onSave: (values: McpOAuthClientValues): Promise<boolean> => this.saveSetup(values),
            onCancel: (): void => { this.setupServer = null; this.mcpOAuth.clearSetup(); },
          })
        }
        if (!this.needsParent() && this.setupServer === null && !this.accountId() && this.existingAccount() === null) {
          IntegrationCompactButton({ label: this.addingAccount ? t('Cancel') : t('Add another'), disabled: this.busy(),
            onTap: (): void => {
              this.addingAccount = !this.addingAccount;
              if (!this.addingAccount) this.accountName = '';
            } })
        }
        if (this.connectionState().status === 'pending') {
          Text(t('Connection pending'))
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .width('100%')
        }
        if (this.failure()) ErrorText({ message: this.failure() })
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor(appearance.tokens().card)
    .borderRadius(16)
    .alignItems(HorizontalAlign.Start)
    .bindSheet(this.mcpState().open, this.mcpSheet(), {
      height: SheetSize.LARGE, showClose: true,
      onWillDismiss: (action: DismissSheetAction): void => {
        if (this.mcpState().open) this.mcpOAuth.cancel();
        action.dismiss();
      },
    })
  }
}
