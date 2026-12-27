// Plugin details: preview, independent connector/skills parts, managed app connection, MCP OAuth,
// organization/Space scope and the last bot's connector assignment.
import { url } from '@kit.ArkTS';
import { appearance } from '../../../uikit/theme';
import { ActionButton, ErrorText } from '../../../uikit/controls';
import { t } from '../../../i18n/i18n';
import { app } from '../../../app/app-state';
import { currentApiBase } from '../../../net/server-store';
import { loadLastBotId } from '../../../net/last-bot';
import type { ThreadRoute } from '../../chat/thread-route';
import type {
  CapabilityInstallView,
  McpServerIntegrationView,
} from '../../../contract/decode-integrations';
import type { PluginMcpServerView, PluginSkillView } from '../../../contract/decode-plugins';
import { ModelPageHeader, ModelSecondaryText, ModelToggleRow } from '../../models/ui/model-controls';
import { IntegrationCompactButton, IntegrationNavigationRow, ConnectorIcon } from '../catalog/integration-controls';
import { integrationSender } from '../catalog/integration-transport';
import { notifyCatalogAppConnected } from '../catalog/connection-actions';
import { ConnectionOAuthController, connectionBeginInput } from '../oauth/connection-oauth';
import type { ConnectionOAuthState } from '../oauth/connection-oauth';
import { IntegrationOAuthSheet } from '../oauth/oauth-web-sheet';
import { SpaceAvailabilityPicker } from '../sources/availability-controls';
import {
  MCP_OAUTH_DENIED,
  MCP_OAUTH_INVALID,
  McpOAuthController,
  decodeMcpServers,
  mcpApprovalSetup,
  mcpOAuthClientUpdateInput,
} from '../../approvals/mcp-oauth-controller';
import type {
  McpOAuthClientValues,
  McpOAuthServerView,
  McpOAuthSetupResult,
  McpOAuthState,
} from '../../approvals/mcp-oauth-controller';
import { McpOAuthClientSetup } from '../../approvals/mcp-oauth-client-setup';
import { mcpServerOAuthBeginInput } from '../mcp/mcp-server-controller';
import { mcpOAuthServerView } from '../mcp/mcp-rules';
import { PluginController } from './plugin-controller';
import type { PluginState } from './plugin-controller';
import { pluginServerSetup, sourceHref } from './plugin-rules';
import type { PluginDetailsView, PluginOpenParams, PluginServerSetupView } from './plugin-rules';

@ComponentV2
export struct PluginPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param request: PluginOpenParams = {
    source: '', installedSource: '', installId: '', organization: false, name: '', description: '', logo: '', site: '',
    managedConnectorId: '', managedSlug: '', skillsOnly: false,
  };
  @Param spaceId: string = '';
  @Param preferredBotId: string = '';
  @Local revision: number = 0;
  @Local allSkills: boolean = false;
  @Local noAuth: string[] = [];
  @Local editingOAuthId: string = '';
  private controller: PluginController = new PluginController(integrationSender(this.spaceId), this.request,
    this.spaceId, this.preferredBotId);
  private connection: ConnectionOAuthController = new ConnectionOAuthController(integrationSender(this.spaceId),
    async (authorizationUrl: string): Promise<boolean> => await app.openExternal(authorizationUrl));
  private oauth: McpOAuthController = new McpOAuthController(
    (procedure: string, input: Record<string, Object>): Promise<Object> => integrationSender(this.spaceId)(procedure, input),
    async (): Promise<boolean> => { await this.controller.load(); return true; },
    async (error: Object): Promise<McpOAuthSetupResult> => {
      const servers = decodeMcpServers(await integrationSender(this.spaceId)('mcp/servers/list', {}));
      const server = this.state().servers.find((item: McpServerIntegrationView): boolean => item.id === this.oauthServerId);
      return mcpApprovalSetup(error, this.oauthServerId, server?.endpoint ?? '', servers);
    });
  private oauthServerId: string = '';
  private active: boolean = false;
  private visit: number = 0;
  private off: (() => void) | null = null;
  private offConnection: (() => void) | null = null;
  private offOAuth: (() => void) | null = null;

  aboutToAppear(): void {
    this.active = true;
    this.visit += 1;
    if (this.off === null) {
      this.off = this.controller.subscribe((): void => { if (this.active) this.revision += 1; });
    }
    if (this.offConnection === null) {
      this.offConnection = this.connection.subscribe((): void => { if (this.active) this.revision += 1; });
    }
    if (this.offOAuth === null) {
      this.offOAuth = this.oauth.subscribe((): void => { if (this.active) this.revision += 1; });
    }
    void this.start(this.visit);
  }

  private async start(visit: number): Promise<void> {
    if (!this.preferredBotId) {
      const botId = await loadLastBotId(app.me?.userId ?? '', this.spaceId, currentApiBase()).catch((): string => '');
      if (!this.active || visit !== this.visit) return;
      this.controller.setBotId(botId);
    }
    await this.controller.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.visit += 1;
    this.off?.();
    this.off = null;
    this.offConnection?.();
    this.offConnection = null;
    this.offOAuth?.();
    this.offOAuth = null;
    this.controller.cancel();
    this.connection.cancel();
    this.oauth.cancel();
  }

  private state(): PluginState {
    void this.revision;
    return this.controller.snapshot();
  }

  private connectionState(): ConnectionOAuthState {
    void this.revision;
    return this.connection.snapshot();
  }

  private oauthState(): McpOAuthState {
    void this.revision;
    return this.oauth.snapshot();
  }

  private install(): CapabilityInstallView | null {
    void this.revision;
    return this.controller.install();
  }

  private details(): PluginDetailsView {
    void this.revision;
    return this.controller.details();
  }

  private managed(): boolean {
    return Boolean(this.request.managedConnectorId && this.request.managedSlug);
  }

  private busy(): boolean {
    return Boolean(this.state().busy) || this.connectionState().pending || this.oauthState().pending;
  }

  private skillPack(): boolean {
    return this.request.skillsOnly || (!this.managed() && this.details().detail?.mcpServers.length === 0
      && this.details().detail !== null);
  }

  private headerPart(): string {
    return this.skillPack() ? 'skills' : 'connector';
  }

  private headerOn(): boolean {
    return this.details().parts.includes(this.headerPart());
  }

  private ready(): boolean {
    return this.state().loaded && this.details().detail !== null
      && (this.install() !== null || this.state().preview !== null);
  }

  private working(): boolean {
    return this.state().busy === 'header' || (this.managed() && this.connectionState().pending);
  }

  private actionLabel(): string {
    if (this.controller.readOnly()) return '';
    if (this.managed()) {
      if (this.controller.managedConnected()) return t('Manage');
      return this.working() ? t('Connecting…') : t('Connect');
    }
    if (this.headerOn()) return this.working() ? t('Removing…') : t('Remove');
    if (this.working()) return this.skillPack() ? t('Adding…') : t('Connecting…');
    return this.skillPack() ? t('Add') : t('Connect');
  }

  private actionEnabled(): boolean {
    if (this.busy()) return false;
    return this.managed() ? this.controller.managedApp() !== null : this.ready();
  }

  private nameValues(name: string): Record<string, string | number> {
    const values: Record<string, string | number> = {};
    values['name'] = name;
    return values;
  }

  private countValues(count: number): Record<string, string | number> {
    const values: Record<string, string | number> = {};
    values['count'] = count;
    return values;
  }

  private everywhere(): boolean {
    const install = this.install();
    if (install?.organization) return true;
    const availability = install?.availability;
    return this.state().spaces.length > 1
      && (availability?.allSpaces === true || (availability?.spaceIds.length ?? 0) > 1);
  }

  private confirmParts(key: string, part: string, on: boolean, title: string): void {
    this.getUIContext().showAlertDialog({
      title: this.everywhere() ? t('Remove from every space?') : title, message: '', autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Remove'), fontColor: appearance.tokens().destructive, action: (): void => {
          void this.controller.setParts(key, part, on);
        } },
      ],
    });
  }

  private openManaged(): void {
    const item = this.controller.managedApp();
    if (item === null) return;
    const route: ThreadRoute = {
      botId: this.preferredBotId, groupId: '', title: '', spaceId: this.spaceId || undefined,
      app: `${item.connectorId}:${item.slug}`,
    };
    this.stack.pushPathByName('integrations', route);
  }

  private async connectManaged(): Promise<void> {
    const item = this.controller.managedApp();
    if (item === null) return;
    const visit = this.visit;
    const started = await this.connection.begin('connections/begin',
      connectionBeginInput(item.connectorId, item.slug, item.name));
    if (!started || !this.active || visit !== this.visit) return;
    const connected = await this.connection.settled();
    if (!this.active || visit !== this.visit) return;
    await this.controller.load();
    if (connected) {
      void notifyCatalogAppConnected(integrationSender(this.spaceId),
        async (): Promise<string> => this.preferredBotId || await loadLastBotId(app.me?.userId ?? '', this.spaceId, currentApiBase()),
        item, '', (): boolean => this.active && visit === this.visit, (): boolean => this.active && visit === this.visit);
    } else if (this.connectionState().status === 'pending') {
      this.getUIContext().showAlertDialog({
        title: t('Connection pending'), message: t('Finish connecting in the browser, then refresh this page.'),
        confirm: { value: t('OK'), action: (): void => {} },
      });
    }
  }

  private headerAction(): void {
    if (this.managed()) {
      if (this.controller.managedConnected() || this.controller.organizationName()) this.openManaged();
      else void this.connectManaged();
      return;
    }
    if (this.headerOn()) {
      this.confirmParts('header', this.headerPart(), false, t('Remove {name}?', this.nameValues(this.request.name)));
    } else {
      void this.controller.setParts('header', this.headerPart(), true);
    }
  }

  private async signIn(server: McpServerIntegrationView): Promise<void> {
    this.oauthServerId = server.id;
    const started = await this.oauth.begin(mcpServerOAuthBeginInput(server), 'ignore');
    if (started && !this.oauthState().open) {
      if (!this.noAuth.includes(server.id)) this.noAuth = [...this.noAuth, server.id];
      await this.controller.load();
    }
  }

  private setup(server: McpServerIntegrationView): PluginServerSetupView {
    void this.revision;
    return pluginServerSetup(server, this.details().detail, this.editingOAuthId, this.noAuth);
  }

  private oauthServer(server: McpServerIntegrationView): McpOAuthServerView {
    const view = mcpOAuthServerView(server);
    view.oauthAuthorizationServer = this.setup(server).authorizationServer;
    return view;
  }

  private async saveOAuth(server: McpServerIntegrationView, values: McpOAuthClientValues): Promise<boolean> {
    this.oauthServerId = server.id;
    const saved = await this.oauth.saveAndBegin(mcpOAuthClientUpdateInput(this.oauthServer(server), values),
      mcpServerOAuthBeginInput(server), 'ignore');
    if (saved) {
      this.editingOAuthId = '';
      if (!this.oauthState().open && !this.noAuth.includes(server.id)) this.noAuth = [...this.noAuth, server.id];
      await this.controller.load();
    }
    return saved;
  }

  private serverName(server: McpServerIntegrationView): string {
    const prefix = `${this.details().detail?.name ?? ''}: `;
    return server.name.startsWith(prefix) ? server.name.slice(prefix.length) : server.name;
  }

  private description(): string {
    return this.details().detail?.description || this.request.description;
  }

  private sourceLink(): string {
    return sourceHref(this.request.installedSource, this.details().detail?.resolvedSha ?? '');
  }

  private shownSkills(): PluginSkillView[] {
    const skills = this.details().detail?.skills ?? [];
    return this.allSkills ? skills : skills.slice(0, 5);
  }

  private moreSkills(): number {
    return (this.details().detail?.skills.length ?? 0) - this.shownSkills().length;
  }

  private notAdded(): string {
    const detail = this.details().detail;
    if (detail === null) return '';
    const names = detail.skipped.filter((entry): boolean => entry.kind !== 'unsupported_field')
      .map((entry): string => entry.name);
    for (const name of detail.builtinNames) {
      const values: Record<string, string | number> = {};
      values['name'] = name;
      names.push(t('{name} (same name as a built-in skill)', values));
    }
    if (!names.length) return '';
    const values: Record<string, string | number> = {};
    values['list'] = names.join(', ');
    return t('Not added: {list}', values);
  }

  private connectionFailure(): string {
    const failure = this.connectionState().error;
    if (failure === 'oauth_denied') return t('Authorization was denied');
    if (failure === 'oauth_invalid' || failure === 'oauth_open_failed') return t('Could not sign in');
    return failure;
  }

  private oauthFailure(): string {
    const failure = this.oauthState().error;
    if (failure === MCP_OAUTH_DENIED) return t('Authorization was denied');
    if (failure === MCP_OAUTH_INVALID) return t('Could not sign in');
    return failure;
  }

  @Builder
  oauthSheet() {
    IntegrationOAuthSheet({
      authorizationUrl: this.oauthState().authorizationUrl,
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
      Column({ space: 14 }) {
        ModelPageHeader({
          title: this.request.name, actionLabel: this.actionLabel(), actionBusy: this.working(),
          actionEnabled: this.actionEnabled(), actionDestructive: !this.managed() && this.headerOn(),
          onBack: (): void => { this.stack.pop(); }, onAction: (): void => { this.headerAction(); },
        })
        Scroll() {
          Column({ space: 16 }) {
            Row({ space: 14 }) {
              ConnectorIcon({ logo: this.request.logo, name: this.request.name, dimension: 56 })
              Column({ space: 4 }) {
                Text(this.request.name)
                  .fontSize(22)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(appearance.tokens().foreground)
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                if (this.sourceLink()) {
                  Text(t('View source'))
                    .fontSize(13)
                    .fontColor(appearance.tokens().link)
                    .accessibilityText(t('View source'))
                    .onClick((): void => { void app.openExternal(this.sourceLink()); })
                }
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')
            if (this.description()) ModelSecondaryText({ text: this.description() })
            if (!this.managed() && this.controller.canShare() && !this.request.installId) {
              ModelToggleRow({
                label: t('Install for organization'), value: this.state().forOrganization, disabled: this.busy(),
                onChange: (value: boolean): void => { void this.controller.setForOrganization(value); },
              })
            }
            if (this.install()?.organization && this.request.installId) ModelSecondaryText({ text: t('Organization') })
            if (this.install() !== null && !this.install()!.organization) {
              SpaceAvailabilityPicker({
                availability: this.install()!.availability ?? { allSpaces: true, spaceIds: [this.spaceId] },
                spaces: this.state().spaces, disabled: this.busy() || !this.install()!.manageable,
                onSave: (all: boolean, ids: string[]): void => { void this.controller.setAvailability(all, ids); },
              })
            }
            if (this.state().error) {
              ErrorText({ message: this.state().error })
              if (this.state().loaded && this.install() === null && this.state().preview === null && !this.state().previewLoading) {
                ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.controller.load(); } })
              }
            }
            if (this.connectionFailure()) ErrorText({ message: this.connectionFailure() })
            if (this.oauthFailure()) ErrorText({ message: this.oauthFailure() })
            if (this.state().loading || this.state().previewLoading) ModelSecondaryText({ text: t('Loading…') })

            if (!this.request.skillsOnly && (this.managed() || (this.details().detail?.mcpServers.length ?? 0) > 0)) {
              ModelSecondaryText({ text: `${t('Apps')} ${this.managed() ? 1 : this.details().detail?.mcpServers.length ?? 0}` })
              if (this.managed()) {
                IntegrationNavigationRow({
                  title: this.request.name, detail: t('Connector'),
                  value: this.controller.managedConnected() ? t('Connected') : '', chevron: false, clickable: false,
                })
              } else if (this.details().servers.length) {
                ForEach(this.details().servers, (server: McpServerIntegrationView): void => {
                  Column({ space: 8 }) {
                    IntegrationNavigationRow({
                      title: this.serverName(server), detail: server.endpoint,
                      value: this.setup(server).state === 'connected' ? t('Connected') : '', chevron: false, clickable: false,
                    })
                    Row({ space: 8 }) {
                      if (this.setup(server).showSignIn) {
                        IntegrationCompactButton({
                          label: server.oauthStatus === 'reconnect' ? t('Reconnect') : t('Sign in'),
                          busy: this.oauthState().pending && this.oauthServerId === server.id, disabled: this.busy(),
                          onTap: (): void => { void this.signIn(server); },
                        })
                        if (server.oauthClientId && !this.setup(server).showSetup) {
                          IntegrationCompactButton({
                            label: t('Edit OAuth client'), disabled: this.busy(),
                            onTap: (): void => { this.editingOAuthId = server.id; },
                          })
                        }
                      }
                      if (this.controller.hasBot() && !server.organization) {
                        if (this.controller.assigned(server.id)) {
                          Text(t('In this bot')).fontSize(13).fontColor(appearance.tokens().mutedForeground)
                        } else {
                          IntegrationCompactButton({
                            label: t('Use in this bot'), disabled: this.busy(),
                            onTap: (): void => { void this.controller.enable(server.id); },
                          })
                        }
                      }
                    }
                    .width('100%')
                    .padding({ left: 20 })
                    if (this.setup(server).showSetup) {
                      McpOAuthClientSetup({
                        server: this.oauthServer(server), busy: this.oauthState().pending, cancellable: !this.setup(server).needsClient,
                        onSave: (values: McpOAuthClientValues): Promise<boolean> => this.saveOAuth(server, values),
                        onCancel: (): void => { this.editingOAuthId = ''; this.oauth.clearSetup(); },
                      })
                    }
                  }
                  .width('100%')
                  .alignItems(HorizontalAlign.Start)
                }, (server: McpServerIntegrationView): string => server.id)
              } else {
                ForEach(this.details().detail?.mcpServers ?? [], (server: PluginMcpServerView): void => {
                  IntegrationNavigationRow({ title: server.name, detail: server.endpoint, chevron: false, clickable: false })
                }, (server: PluginMcpServerView): string => server.name)
              }
            }

            if ((this.details().detail?.skills.length ?? 0) > 0) {
              Row() {
                Text(`${t('Skills')} ${this.details().detail?.skills.length ?? 0}`)
                  .fontSize(13)
                  .fontColor(appearance.tokens().mutedForeground)
                  .layoutWeight(1)
                if (!this.skillPack() && !this.controller.readOnly()) {
                  IntegrationCompactButton({
                    label: this.details().parts.includes('skills') ? t('Remove skills') : t('Add skills'),
                    busy: this.state().busy === 'skills', disabled: this.busy() || !this.ready(),
                    destructive: this.details().parts.includes('skills'),
                    onTap: (): void => {
                      if (this.details().parts.includes('skills')) {
                        this.confirmParts('skills', 'skills', false, t('Remove skills'));
                      } else {
                        void this.controller.setParts('skills', 'skills', true);
                      }
                    },
                  })
                }
              }
              .width('100%')
              ForEach(this.shownSkills(), (skill: PluginSkillView): void => {
                IntegrationNavigationRow({ title: skill.name, detail: skill.description, skill: true, chevron: false, clickable: false })
              }, (skill: PluginSkillView): string => skill.name)
              if (this.moreSkills() > 0) {
                IntegrationCompactButton({
                  label: t('{count} more', this.countValues(this.moreSkills())),
                  onTap: (): void => { this.allSkills = true; },
                })
              }
            }
            if (this.notAdded()) ModelSecondaryText({ text: this.notAdded() })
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
