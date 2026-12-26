// Full MCP server detail: health, remote/stdio settings, OAuth, accounts, tools, bots and Spaces.
import { url } from '@kit.ArkTS';
import { appearance } from '../../../uikit/theme';
import { ActionButton, ErrorText, Field } from '../../../uikit/controls';
import { t } from '../../../i18n/i18n';
import { selectedSpaceId } from '../../../net/session';
import type { ThreadRoute } from '../../chat/thread-route';
import type { McpServerIntegrationView, NamedChoiceView, SpaceServerAvailabilityView } from '../../../contract/decode-integrations';
import { ModelMenuRow, ModelPageHeader, ModelSecondaryText, ModelSectionLabel, ModelSettingsRow, ModelToggleRow } from '../../models/ui/model-controls';
import type { ModelMenuChoice } from '../../models/ui/model-controls';
import { integrationSender } from '../catalog/integration-transport';
import { McpServerController, mcpServerOAuthBeginInput } from './mcp-server-controller';
import type { McpDetailState } from './mcp-server-controller';
import {
  mcpAdvancedInUse,
  mcpHeaderEditValid,
  mcpServerConnection,
  mcpServerNeedsSignIn,
  mcpServerTakesAccounts,
} from './mcp-rules';
import { remoteMcpServerChanged, remoteMcpServerEdit, sameMcpServerAccess, mcpDraftText, mcpDraftVerbatim, mcpAccessAll } from './mcp-rules';
import type { McpAccessDraft, McpServerDraft, McpToolDraft } from './mcp-rules';
import { McpOAuthClientGroup } from './McpOAuthClientGroup';
import { McpServerTools } from './McpServerTools';
import { SpaceAvailabilityPicker } from '../sources/availability-controls';
import { IntegrationOAuthSheet } from '../oauth/oauth-web-sheet';
import { McpOAuthController, decodeMcpServers, mcpApprovalSetup } from '../../approvals/mcp-oauth-controller';
import type { McpOAuthSetupResult, McpOAuthState } from '../../approvals/mcp-oauth-controller';
import { mcpOAuthSecretRequirement } from '../../approvals/mcp-oauth-issuers';

@ComponentV2
export struct McpServerPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param serverId: string = '';
  @Param spaceId: string = '';
  @Local revision: number = 0;
  @Local draft: McpServerDraft = {
    name: '', endpoint: '', token: '', transport: 'streamable_http', headerName: '', headerValue: '',
    oauthClientId: '', oauthClientSecret: '', oauthScope: '', oauthParams: '', verbatimResults: false,
  };
  @Local access: McpAccessDraft = { allBots: false, botIds: [] };
  @Local toolsOpen: boolean = false;
  @Local advancedOpen: boolean = false;
  @Local dirty: boolean = false;
  private actingSpaceId: string = '';
  private controller: McpServerController = new McpServerController(integrationSender(this.spaceId));
  private oauth: McpOAuthController = new McpOAuthController(
    (procedure: string, input: Record<string, Object>): Promise<Object> => integrationSender(this.spaceId)(procedure, input),
    async (): Promise<boolean> => await this.controller.load(),
    async (error: Object): Promise<McpOAuthSetupResult> => {
      const servers = decodeMcpServers(await integrationSender(this.spaceId)('mcp/servers/list', {}));
      const current = this.server();
      return mcpApprovalSetup(error, this.serverId, current?.endpoint ?? '', servers);
    });
  private active: boolean = false;
  private removing: boolean = false;
  private off: (() => void) | null = null;
  private offOAuth: (() => void) | null = null;

  aboutToAppear(): void {
    this.active = true;
    this.actingSpaceId = this.spaceId || selectedSpaceId();
    if (this.off === null) {
      this.off = this.controller.subscribe((): void => {
        if (!this.active) return;
        this.revision += 1;
        if (!this.dirty) this.syncDraft();
        if (this.controller.snapshot().loaded && !this.controller.snapshot().loading
          && this.controller.server(this.serverId) === null && !this.removing && this.stack.size() > 0) {
          this.stack.pop();
        }
      });
    }
    if (this.offOAuth === null) {
      this.offOAuth = this.oauth.subscribe((): void => {
        if (!this.active) return;
        this.revision += 1;
        if (this.oauth.snapshot().setup !== null) this.advancedOpen = true;
      });
    }
    this.syncDraft();
    void this.controller.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.off?.();
    this.off = null;
    this.offOAuth?.();
    this.offOAuth = null;
    this.controller.cancel();
    this.oauth.cancel();
  }

  private state(): McpDetailState {
    void this.revision;
    return this.controller.snapshot();
  }

  private server(): McpServerIntegrationView | null {
    void this.revision;
    return this.controller.server(this.serverId);
  }

  private oauthState(): McpOAuthState {
    void this.revision;
    return this.oauth.snapshot();
  }

  private syncDraft(): void {
    const server = this.controller.server(this.serverId);
    if (server === null) return;
    this.draft = remoteMcpServerEdit(server);
    this.access = this.controller.savedAccess(server.id);
  }

  private edit(draft: McpServerDraft): void {
    this.draft = draft;
    this.dirty = true;
  }

  private editAccess(access: McpAccessDraft): void {
    this.access = access;
    this.dirty = true;
  }

  private configChanged(): boolean {
    const server = this.server();
    return server !== null && server.transport !== 'stdio' && remoteMcpServerChanged(server, this.draft);
  }

  private accessChanged(): boolean {
    return this.server() !== null && !sameMcpServerAccess(this.access, this.controller.savedAccess(this.serverId));
  }

  private valid(): boolean {
    const server = this.server();
    if (server === null || !this.draft.name.trim()) return false;
    if (server.transport === 'stdio') return true;
    if (!this.draft.endpoint.trim() || !mcpHeaderEditValid(server.headerKeys, this.draft.headerName, this.draft.headerValue)) {
      return false;
    }
    return !mcpOAuthSecretRequirement(server.oauthAuthorizationServer, server.oauthClientId,
      this.draft.oauthClientId, this.draft.oauthClientSecret).missingSecret;
  }

  private connectionStatusLabel(status: string): string {
    if (status === 'disabled') return t('Disabled');
    if (status === 'needs_client') return t('Needs an OAuth client ID');
    if (status === 'needs_sign_in') return t('Needs sign-in');
    if (status === 'not_working') return t('Not working');
    if (status === 'connected') return t('Connected');
    return t('Not connected');
  }

  private statusLabel(): string {
    const server = this.server();
    if (server === null) return '';
    if (this.state().busy === 'test') return t('Checking…');
    return this.connectionStatusLabel(mcpServerConnection(server));
  }

  private showTools(): boolean {
    const server = this.server();
    if (server === null || !server.manageable) return false;
    return (server.healthStatus === 'ok' && server.toolCount > 0) || server.organizationTools !== undefined;
  }

  private async save(): Promise<void> {
    const server = this.server();
    if (server === null || !this.valid()) return;
    if (await this.controller.save(server, this.draft, this.access)) {
      this.dirty = false;
      this.syncDraft();
    }
  }

  private async remove(): Promise<void> {
    this.removing = true;
    const removed = await this.controller.remove(this.serverId);
    if (removed && this.stack.size() > 0) this.stack.pop();
    this.removing = false;
  }

  private nameValues(name: string): Record<string, string | number> {
    const values: Record<string, string | number> = {};
    values['name'] = name;
    return values;
  }

  private confirmDelete(): void {
    const server = this.server();
    if (server === null) return;
    this.getUIContext().showAlertDialog({
      title: t('Delete {name}?', this.nameValues(server.name)), message: '', autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Delete'), fontColor: appearance.tokens().destructive, action: (): void => { void this.remove(); } },
      ],
    });
  }

  private openAccount(id: string): void {
    const route: ThreadRoute = { botId: '', groupId: '', title: '', serverId: id, spaceId: this.spaceId || undefined };
    this.stack.pushPathByName('mcpServer', route);
  }

  private addAccount(): void {
    const route: ThreadRoute = { botId: '', groupId: '', title: '', accountOf: this.serverId, spaceId: this.spaceId || undefined };
    this.stack.pushPathByName('mcpServer', route);
  }

  private async beginOAuth(): Promise<void> {
    const server = this.server();
    if (server === null || this.configChanged()) return;
    await this.oauth.begin(mcpServerOAuthBeginInput(server));
  }

  private transportChoices(): ModelMenuChoice[] {
    return [{ key: 'streamable_http', label: 'HTTP' }, { key: 'sse', label: 'SSE' }];
  }

  private botChoices(): ModelMenuChoice[] {
    return [{ key: 'all', label: t('All bots') }, { key: 'chosen', label: t('Chosen bots') }];
  }

  private sharedAvailability(): SpaceServerAvailabilityView | null {
    const id = this.serverId;
    return this.state().spaceAccess?.servers.find((item: SpaceServerAvailabilityView): boolean => item.id === id) ?? null;
  }

  @Builder
  oauthSheet() {
    IntegrationOAuthSheet({
      authorizationUrl: this.oauthState().authorizationUrl, deepLinkHost: 'mcp-oauth',
      onCallback: (target: string): void => {
        const params = url.URL.parseURL(target).params;
        void this.oauth.callback(params.get('code') ?? '', params.get('state') ?? '',
          params.get('error') ?? '', params.get('error_description') ?? '');
      },
      onCancel: (): void => { this.oauth.cancel(); },
    })
  }

  build() {
    NavDestination() {
      Column({ space: 18 }) {
        ModelPageHeader({
          title: this.server()?.name ?? '',
          actionLabel: this.server()?.manageable ? t('Save') : '',
          actionEnabled: this.valid() && (this.configChanged() || this.accessChanged()) && !this.state().busy,
          actionBusy: Boolean(this.state().busy), onBack: (): void => { this.stack.pop(); },
          onAction: (): void => { void this.save(); },
        })
        Scroll() {
          Column({ space: 16 }) {
            if (this.state().loading && this.server() === null) {
              ModelSecondaryText({ text: t('Loading…') })
            }
            if (this.server() !== null) {
              ModelSectionLabel({ label: t('Status') })
              ModelSettingsRow({ title: this.statusLabel(), detail: this.server()!.healthMessage })
              if (this.showTools()) {
                ModelSettingsRow({ title: t('Tool permissions'), chevron: true, onTap: (): void => {
                  this.toolsOpen = !this.toolsOpen;
                  if (this.toolsOpen && this.server()!.healthStatus === 'ok') void this.controller.loadTools(this.serverId);
                } })
              }
              if (this.server()!.manageable && this.server()!.transport !== 'stdio'
                && mcpServerConnection(this.server()!) !== 'needs_client' && mcpServerNeedsSignIn(this.server()!)) {
                ModelSettingsRow({
                  title: this.server()!.oauthStatus === 'reconnect' ? t('Reconnect') : t('Connect'), tinted: true,
                  disabled: Boolean(this.state().busy) || this.configChanged(), onTap: (): void => { void this.beginOAuth(); },
                })
              }
              if (this.server()!.manageable) {
                ModelSettingsRow({
                  title: t('Test connection'), tinted: true,
                  disabled: Boolean(this.state().busy) || this.configChanged() || this.server()!.healthStatus === 'installing',
                  onTap: (): void => { void this.controller.test(this.serverId); },
                })
              }
              if (this.toolsOpen && this.showTools()) {
                McpServerTools({
                  server: this.server()!, tools: this.state().tools, loading: this.state().toolsLoading,
                  error: this.state().error, spaceId: this.spaceId,
                  onSaveOrganization: (draft: McpToolDraft): Promise<boolean> =>
                    this.controller.saveOrganizationTools(this.server()!, draft),
                  onRetry: (): void => { void this.controller.loadTools(this.serverId); },
                })
              }
              if (this.controller.accounts(this.serverId).length || mcpServerTakesAccounts(this.server()!, this.actingSpaceId)) {
                ModelSectionLabel({ label: t('Accounts') })
                ForEach(this.controller.accounts(this.serverId), (account: McpServerIntegrationView): void => {
                  ModelSettingsRow({ title: account.name, value: this.connectionStatusLabel(mcpServerConnection(account)), chevron: true,
                    onTap: (): void => { this.openAccount(account.id); } })
                }, (account: McpServerIntegrationView): string => account.id)
                if (mcpServerTakesAccounts(this.server()!, this.actingSpaceId)) {
                  ModelSettingsRow({ title: t('Add account'), tinted: true, onTap: (): void => { this.addAccount(); } })
                }
              }
              ModelSectionLabel({ label: t('Server') })
              if (!this.server()!.manageable || this.server()!.transport === 'stdio') {
                ModelSettingsRow({ title: this.server()!.endpoint || this.server()!.command || this.server()!.slug })
              } else {
                Field({ label: t('Name'), value: this.draft.name, maxLength: 120, disabled: Boolean(this.state().busy),
                  onChange: (name: string): void => { this.edit(mcpDraftText(this.draft, 'name', name)); } })
                if (this.server()!.accountOfId) {
                  ModelSettingsRow({ title: this.server()!.endpoint, detail: t('Set on its server.') })
                } else {
                  Field({ label: t('Server URL'), value: this.draft.endpoint, maxLength: 2048,
                    disabled: Boolean(this.state().busy),
                    onChange: (endpoint: string): void => { this.edit(mcpDraftText(this.draft, 'endpoint', endpoint)); } })
                }
                Field({
                  label: t('Bearer token'), placeholder: this.server()!.hasSecret ? t('New bearer token') : t('Bearer token (optional)'),
                  value: this.draft.token, secure: true, maxLength: 16384, disabled: Boolean(this.state().busy),
                  onChange: (token: string): void => { this.edit(mcpDraftText(this.draft, 'token', token)); },
                })
                ModelSettingsRow({
                  title: t('Advanced'), value: mcpAdvancedInUse(this.server()!) ? t('In use') : '', chevron: true,
                  onTap: (): void => { this.advancedOpen = !this.advancedOpen; },
                })
                if (this.advancedOpen) {
                  if (!this.server()!.accountOfId) {
                    ModelMenuRow({
                      label: t('Transport'), value: this.draft.transport === 'sse' ? 'SSE' : 'HTTP',
                      choices: this.transportChoices(), selected: this.draft.transport, disabled: Boolean(this.state().busy),
                      onSelect: (transport: string): void => { this.edit(mcpDraftText(this.draft, 'transport', transport)); },
                    })
                  }
                  Field({
                    label: t('Header name'), value: this.draft.headerName, disabled: Boolean(this.state().busy),
                    onChange: (headerName: string): void => { this.edit(mcpDraftText(this.draft, 'headerName', headerName)); },
                  })
                  Field({
                    label: t('Header value'), placeholder: this.server()!.headerKeys.length ? t('New header value') : t('Header value'),
                    value: this.draft.headerValue, secure: true, disabled: Boolean(this.state().busy),
                    onChange: (headerValue: string): void => { this.edit(mcpDraftText(this.draft, 'headerValue', headerValue)); },
                  })
                  McpOAuthClientGroup({
                    draft: this.draft, storedClientId: this.server()!.oauthClientId,
                    redirectUri: this.server()!.oauthRedirectUri, authorizationServer: this.server()!.oauthAuthorizationServer,
                    busy: Boolean(this.state().busy), onChange: (draft: McpServerDraft): void => { this.edit(draft); },
                  })
                  ModelToggleRow({
                    label: t('Keep tool results whole'), value: this.draft.verbatimResults, disabled: Boolean(this.state().busy),
                    onChange: (verbatimResults: boolean): void => { this.edit(mcpDraftVerbatim(this.draft, verbatimResults)); },
                  })
                }
              }
              if (this.server()!.organization && this.server()!.manageable && this.sharedAvailability() !== null) {
                SpaceAvailabilityPicker({
                  availability: this.sharedAvailability()!.availability, spaces: this.state().spaceAccess?.spaces ?? [],
                  disabled: Boolean(this.state().busy),
                  onSave: (all: boolean, ids: string[]): void => { void this.controller.setAvailability(this.serverId, all, ids); },
                })
              }
              if (!this.server()!.organization && this.server()!.manageable) {
                ModelSectionLabel({ label: t('Bots') })
                ModelMenuRow({
                  label: t('Bots'), value: this.access.allBots ? t('All bots') : t('Chosen bots'), choices: this.botChoices(),
                  selected: this.access.allBots ? 'all' : 'chosen', disabled: Boolean(this.state().busy),
                  onSelect: (key: string): void => { this.editAccess(mcpAccessAll(this.access, key === 'all')); },
                })
                if (!this.access.allBots) {
                  ForEach(this.state().bots.filter((bot: NamedChoiceView): boolean => !bot.archived), (bot: NamedChoiceView): void => {
                    ModelSettingsRow({
                      title: bot.name, selected: this.access.botIds.includes(bot.id), disabled: Boolean(this.state().busy),
                      onTap: (): void => {
                        this.editAccess({
                          allBots: false,
                          botIds: this.access.botIds.includes(bot.id)
                            ? this.access.botIds.filter((id: string): boolean => id !== bot.id) : [...this.access.botIds, bot.id],
                        });
                      },
                    })
                  }, (bot: NamedChoiceView): string => bot.id)
                }
              }
              if (this.server()!.manageable) {
                ActionButton({ label: t('Delete'), kind: 'destructive', busy: this.state().busy === 'remove',
                  disabled: Boolean(this.state().busy), onTap: (): void => { this.confirmDelete(); } })
              }
            }
            if (this.oauthState().error) ErrorText({ message: this.oauthState().error })
            if (this.state().error) {
              ErrorText({ message: this.state().error })
              ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.controller.load(); } })
            }
          }
          .width('100%')
          .padding({ bottom: 32 })
        }
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20, top: 12 })
      .backgroundColor(appearance.tokens().background)
      .bindSheet(this.oauthState().open, this.oauthSheet(), {
        height: SheetSize.LARGE, showClose: true,
        onWillDismiss: (action: DismissSheetAction): void => {
          if (this.oauthState().open) this.oauth.cancel();
          action.dismiss();
        },
      })
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
