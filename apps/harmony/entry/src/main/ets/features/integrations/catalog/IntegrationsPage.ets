// Integrations home: installed apps, managed catalog, custom sources and inline app detail.
import { url } from '@kit.ArkTS';
import { appearance } from '../../../uikit/theme';
import { ActionButton, ErrorText } from '../../../uikit/controls';
import { t } from '../../../i18n/i18n';
import { MARKET_CATEGORY_SALES } from '../../../i18n/harmony-strings';
import { currentApiBase } from '../../../net/server-store';
import { loadLastBotId } from '../../../net/last-bot';
import { currentSessionGeneration, currentSpaceSelectionGeneration, selectedSpaceId } from '../../../net/session';
import { app } from '../../../app/app-state';
import type { ThreadRoute } from '../../chat/thread-route';
import { asRecord } from '../../../contract/decode';
import { decodeAppPermissionTools } from '../../../contract/decode-integrations';
import type {
  AppPermissionToolView,
  ConnectionCatalogItemView,
  ConnectionView,
  McpServerIntegrationView,
  McpSourcePresetView,
  NamedChoiceView,
  CapabilityInstallView,
  PluginEntryView,
} from '../../../contract/decode-integrations';
import { ModelMenuRow, ModelPageHeader, ModelSearchField, ModelSecondaryText } from '../../models/ui/model-controls';
import type { ModelMenuChoice } from '../../models/ui/model-controls';
import { integrationSender } from './integration-transport';
import { IntegrationController } from './integration-controller';
import type { IntegrationState } from './integration-controller';
import {
  CONNECTION_CATALOG_PAGE_SIZE,
  PUBLIC_MCP_SEARCH_DEBOUNCE_MS,
  addedMcpEndpoints,
  addMenuPresets,
  browseMcpPresets,
  buildFeaturedConnectorTiles,
  catalogItemAccounts,
  filterConnectionCatalogItems,
  filterPluginBrands,
  matchesWordPrefixes,
  pluginBrands,
  presetsOutsideCatalog,
  publicMcpCatalogQuery,
} from './catalog-rules';
import type { CatalogMcpServerView, FeaturedCatalogTile, PluginBrandView } from './catalog-rules';
import { ConnectionOAuthController } from '../oauth/connection-oauth';
import type { ConnectionOAuthState } from '../oauth/connection-oauth';
import { IntegrationOAuthSheet } from '../oauth/oauth-web-sheet';
import { InstalledAppsSection } from './InstalledAppsSection';
import { ConnectionCatalogSection } from './ConnectionCatalogSection';
import { PluginCatalogSection } from './PluginCatalogSection';
import {
  browsablePlugins,
  filterPlugins,
  installedPluginParams,
  managedPluginParams,
  pluginCatalogCategories,
  pluginEntryParams,
  PLUGIN_PAGE_SIZE,
} from '../plugins/plugin-rules';
import { pluginThreadRoute } from '../plugins/plugin-navigation';
import { IntegrationDetail } from '../detail/IntegrationDetail';
import { SourceForm } from '../sources/SourceForm';
import { beginSourceForm } from '../sources/source-form-rules';
import type { SourceFormState } from '../sources/source-form-rules';
import { IntegrationNavigationRow, IntegrationCompactButton } from './integration-controls';
import { notifyCatalogAppConnected } from './connection-actions';
import { McpOAuthController, decodeMcpServers, mcpApprovalSetup } from '../../approvals/mcp-oauth-controller';
import type { McpOAuthSetupResult, McpOAuthState } from '../../approvals/mcp-oauth-controller';
import { mcpServerOAuthBeginInput } from '../mcp/mcp-server-controller';
import { availabilitySetInput } from '../sources/source-form-rules';

@ComponentV2
export struct IntegrationsPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param routeApp: string = '';
  @Param spaceId: string = '';
  @Param preferredBotId: string = '';
  @Local revision: number = 0;
  @Local query: string = '';
  @Local category: string = '';
  @Local visibleCount: number = CONNECTION_CATALOG_PAGE_SIZE;
  @Local pluginCount: number = PLUGIN_PAGE_SIZE;
  @Local openAppKey: string = '';
  @Local adding: boolean = false;
  @Local form: SourceFormState = beginSourceForm('mcp');
  @Local tools: AppPermissionToolView[] = [];
  @Local toolsLoading: boolean = false;
  @Local toolsError: string = '';
  @Local connectingKey: string = '';
  @Local searchRequested: string = '';
  @Local actionError: string = '';
  private actingSpaceId: string = '';
  private controller: IntegrationController = new IntegrationController(integrationSender(this.spaceId), this.spaceId);
  private connection: ConnectionOAuthController = new ConnectionOAuthController(integrationSender(this.spaceId),
    async (authorizationUrl: string): Promise<boolean> => await app.openExternal(authorizationUrl));
  private mcpOAuth: McpOAuthController = new McpOAuthController(
    (procedure: string, input: Record<string, Object>): Promise<Object> => integrationSender(this.spaceId)(procedure, input),
    async (): Promise<boolean> => await this.controller.load(),
    async (error: Object): Promise<McpOAuthSetupResult> => {
      const servers = decodeMcpServers(await integrationSender(this.spaceId)('mcp/servers/list', {}));
      const server = this.controller.snapshot().servers.find((item: McpServerIntegrationView): boolean => item.id === this.mcpServerId);
      return mcpApprovalSetup(error, this.mcpServerId, server?.endpoint ?? '', servers);
    });
  private mcpServerId: string = '';
  private toolsGeneration: number = 0;
  private searchTimer: number = -1;
  private routeConsumed: boolean = false;
  private visitGeneration: number = 0;
  private connectionGeneration: number = 0;
  private active: boolean = false;
  private off: (() => void) | null = null;
  private offConnection: (() => void) | null = null;
  private offMcp: (() => void) | null = null;

  aboutToAppear(): void {
    this.active = true;
    this.visitGeneration += 1;
    this.actingSpaceId = this.spaceId || selectedSpaceId();
    if (this.off === null) {
      this.off = this.controller.subscribe((): void => {
        if (!this.active) return;
        this.revision += 1;
        this.openRouteApp();
      });
    }
    if (this.offConnection === null) {
      this.offConnection = this.connection.subscribe((): void => { if (this.active) this.revision += 1; });
    }
    if (this.offMcp === null) {
      this.offMcp = this.mcpOAuth.subscribe((): void => {
        if (!this.active) return;
        this.revision += 1;
        if (this.mcpOAuth.snapshot().setup !== null) {
          const id = this.mcpOAuth.snapshot().setup!.id;
          this.mcpOAuth.clearSetup();
          this.openServer(id);
        }
      });
    }
    void this.controller.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.visitGeneration += 1;
    this.connectionGeneration += 1;
    this.off?.();
    this.off = null;
    this.offConnection?.();
    this.offConnection = null;
    this.offMcp?.();
    this.offMcp = null;
    this.controller.cancel();
    this.connection.cancel();
    this.mcpOAuth.cancel();
    this.toolsGeneration += 1;
    if (this.searchTimer >= 0) clearTimeout(this.searchTimer);
    this.searchTimer = -1;
  }

  private state(): IntegrationState {
    void this.revision;
    return this.controller.snapshot();
  }

  private connectionState(): ConnectionOAuthState {
    void this.revision;
    return this.connection.snapshot();
  }

  private mcpState(): McpOAuthState {
    void this.revision;
    return this.mcpOAuth.snapshot();
  }

  private openRouteApp(): void {
    if (this.routeConsumed || !this.routeApp || !this.state().loaded) return;
    const item = this.controller.mergedCatalog().find((candidate: ConnectionCatalogItemView): boolean =>
      `${candidate.connectorId}:${candidate.slug}` === this.routeApp);
    this.routeConsumed = true;
    if (item !== undefined) this.openDetail(item);
  }

  private detailItem(): ConnectionCatalogItemView | null {
    void this.revision;
    return this.controller.mergedCatalog().find((item: ConnectionCatalogItemView): boolean =>
      `${item.connectorId}:${item.slug}` === this.openAppKey) ?? null;
  }

  private accounts(item: ConnectionCatalogItemView): ConnectionView[] {
    return catalogItemAccounts(this.state().connections, item);
  }

  private openDetail(item: ConnectionCatalogItemView): void {
    this.openAppKey = `${item.connectorId}:${item.slug}`;
    this.adding = false;
    void this.loadTools(item);
  }

  private closeDetail(): void {
    this.openAppKey = '';
    this.toolsGeneration += 1;
    this.tools = [];
    this.toolsError = '';
    this.connectionGeneration += 1;
    this.connection.cancel();
    this.connectingKey = '';
  }

  private async loadTools(item: ConnectionCatalogItemView): Promise<void> {
    const generation = ++this.toolsGeneration;
    this.toolsLoading = true;
    this.toolsError = '';
    try {
      const input: Record<string, Object> = {};
      input['connectorId'] = item.connectorId;
      input['provider'] = item.slug;
      const tools = decodeAppPermissionTools(await integrationSender(this.spaceId)('connections/tools', input));
      if (tools === null) throw new Error(t('Could not load permissions'));
      if (generation !== this.toolsGeneration) return;
      this.tools = tools;
      this.toolsLoading = false;
    } catch (error) {
      if (generation !== this.toolsGeneration) return;
      this.toolsLoading = false;
      this.toolsError = error instanceof Error ? error.message : t('Could not load permissions');
    }
  }

  private async finishConnection(item: ConnectionCatalogItemView, target: string,
    isCurrent: () => boolean, focused: () => boolean): Promise<void> {
    const connected = await this.connection.settled();
    if (!isCurrent()) return;
    this.connectingKey = '';
    const connectionId = this.connectionState().connectionId;
    await this.controller.load();
    if (!isCurrent()) return;
    if (connected) {
      void notifyCatalogAppConnected(integrationSender(this.spaceId), async (): Promise<string> =>
        this.preferredBotId || await loadLastBotId(app.me?.userId ?? '', this.actingSpaceId, currentApiBase()),
      item, target !== 'me' ? connectionId : '', isCurrent, focused);
    } else if (this.connectionState().status === 'pending' && focused()) {
      this.getUIContext().showAlertDialog({
        title: t('Connection pending'),
        message: target === 'me' ? t('Finish connecting in the browser, then refresh this page.')
          : t('Finish connecting in the browser. If the connection stays pending, select Reconnect.'),
        confirm: { value: t('OK'), action: (): void => {} },
      });
    }
  }

  private async connect(item: ConnectionCatalogItemView, target: string, reconnectId: string): Promise<void> {
    if (this.connectingKey || this.connectionState().pending) this.connection.cancel();
    const generation = ++this.connectionGeneration;
    const visit = this.visitGeneration;
    const session = currentSessionGeneration();
    const spaceSelection = currentSpaceSelectionGeneration();
    const focused = (): boolean => this.active && visit === this.visitGeneration;
    const isCurrent = (): boolean => generation === this.connectionGeneration && focused()
      && session === currentSessionGeneration() && spaceSelection === currentSpaceSelectionGeneration();
    this.connectingKey = `${item.connectorId}:${item.slug}`;
    this.actionError = '';
    const procedure = this.controller.connectionProcedure(target, reconnectId);
    const input = this.controller.connectionBegin(item, target, reconnectId);
    const started = await this.connection.begin(procedure, input);
    if (!started) {
      if (isCurrent()) this.connectingKey = '';
      return;
    }
    await this.finishConnection(item, target, isCurrent, focused);
  }

  private nameValues(name: string): Record<string, string | number> {
    const values: Record<string, string | number> = {};
    values['name'] = name;
    return values;
  }

  private confirmRevoke(row: ConnectionView): void {
    this.getUIContext().showAlertDialog({
      title: t('Remove {name}?', this.nameValues(row.displayName)), message: '', autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Remove'), fontColor: appearance.tokens().destructive, action: (): void => { void this.controller.revoke(row); } },
      ],
    });
  }

  private confirmUninstall(): void {
    const item = this.detailItem();
    if (item === null) return;
    this.getUIContext().showAlertDialog({
      title: t('Uninstall {name}?', this.nameValues(item.name)), message: '', autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Uninstall'), fontColor: appearance.tokens().destructive, action: (): void => {
          void this.controller.uninstall(item, this.accounts(item)).then((ok: boolean): void => { if (ok) this.closeDetail(); });
        } },
      ],
    });
  }

  private categoryLabel(category: string): string {
    if (category === 'productivity') return t('Productivity');
    if (category === 'communication') return t('Communication');
    if (category === 'sales') return MARKET_CATEGORY_SALES;
    if (category === 'marketing') return t('Marketing');
    if (category === 'finance') return t('Finance');
    if (category === 'people') return t('People');
    if (category === 'design') return t('Design');
    if (category === 'code') return t('Code');
    if (category === 'data') return t('Data');
    if (category === 'ops') return t('Ops');
    return category;
  }

  private pluginEntries(): PluginEntryView[] {
    return browsablePlugins(this.state().entries, this.controller.mergedCatalog()).plugins;
  }

  private brands(): PluginBrandView[] {
    return pluginBrands(this.controller.mergedCatalog(), this.state().entries);
  }

  private pluginMatches(): PluginEntryView[] {
    return filterPlugins(this.pluginEntries(), this.query, this.category,
      (category: string): string => this.categoryLabel(category));
  }

  private brandMatches(): PluginBrandView[] {
    return filterPluginBrands(this.brands(), this.query, this.category, this.categoryLabel(this.category));
  }

  private installedSources(): string[] {
    return this.state().installs.filter((item: CapabilityInstallView): boolean => item.kind === 'plugin')
      .map((item: CapabilityInstallView): string => item.source);
  }

  private connectedBrands(): string[] {
    return this.brands().filter((brand: PluginBrandView): boolean => brand.item.connected
      || catalogItemAccounts(this.state().connections, brand.item)
        .some((row: ConnectionView): boolean => row.organization || row.status === 'connected'))
      .map((brand: PluginBrandView): string => `${brand.item.connectorId}:${brand.item.slug}`);
  }

  private openInstalledApp(item: ConnectionCatalogItemView): void {
    const brand = this.brands().find((candidate: PluginBrandView): boolean =>
      candidate.item.connectorId === item.connectorId && candidate.item.slug === item.slug);
    if (brand !== undefined) this.openBrand(brand);
    else this.openDetail(item);
  }

  private categoryChoices(): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [{ key: '', label: t('All') }];
    const brands = this.brands();
    const entries = [...this.pluginEntries(), ...brands.map((brand: PluginBrandView): PluginEntryView => brand.entry)];
    for (const category of pluginCatalogCategories(entries)) choices.push({ key: category, label: this.categoryLabel(category) });
    return choices;
  }

  private openPlugin(entry: PluginEntryView): void {
    this.stack.pushPathByName('plugin',
      pluginThreadRoute(pluginEntryParams(entry), this.actingSpaceId || this.spaceId || selectedSpaceId(), this.preferredBotId));
  }

  private openBrand(brand: PluginBrandView): void {
    this.stack.pushPathByName('plugin',
      pluginThreadRoute(managedPluginParams(brand.entry, brand.item),
        this.actingSpaceId || this.spaceId || selectedSpaceId(), this.preferredBotId));
  }

  private openInstalledPlugin(install: CapabilityInstallView): void {
    this.stack.pushPathByName('plugin',
      pluginThreadRoute(installedPluginParams(install, this.state().entries),
        this.actingSpaceId || this.spaceId || selectedSpaceId(), this.preferredBotId));
  }

  private filteredApps(): ConnectionCatalogItemView[] {
    const catalog = this.controller.mergedCatalog();
    const matches = filterConnectionCatalogItems(catalog, this.query);
    if (this.category) return [];
    if (this.query.trim()) return matches;
    const connected = new Set<string>();
    for (const item of catalog) {
      if (item.connected || catalogItemAccounts(this.state().connections, item)
        .some((row: ConnectionView): boolean => row.organization || row.status === 'connected')) {
        connected.add(`${item.connectorId}:${item.slug}`);
      }
    }
    const featured = buildFeaturedConnectorTiles(catalog)
      .filter((tile: FeaturedCatalogTile): boolean => tile.item !== null && !connected.has(`${tile.item!.connectorId}:${tile.item!.slug}`))
      .map((tile: FeaturedCatalogTile): ConnectionCatalogItemView => tile.item!);
    const rest = matches.filter((item: ConnectionCatalogItemView): boolean => !connected.has(`${item.connectorId}:${item.slug}`));
    return [...featured, ...rest];
  }

  private visibleApps(): ConnectionCatalogItemView[] {
    return this.filteredApps().slice(0, this.visibleCount);
  }

  private directPresets(): McpSourcePresetView[] {
    if (this.category) return [];
    const outside = presetsOutsideCatalog(this.state().presets, this.controller.mergedCatalog());
    return browseMcpPresets(outside, this.query, this.state().loaded && this.controller.mergedCatalog().length === 0);
  }

  private addedEndpoints(): string[] {
    const sources = this.state().installs.filter((item: CapabilityInstallView): boolean => item.kind === 'mcp' || item.kind === 'api' || item.kind === 'graphql');
    return Array.from(addedMcpEndpoints(sources, this.state().servers));
  }

  private noLocalMatch(): boolean {
    if (!this.query.trim() && !this.category) return false;
    const serverMatch = !this.category && this.state().servers.some((server: McpServerIntegrationView): boolean =>
      matchesWordPrefixes(`${server.name} ${server.description}`, this.query));
    return this.filteredApps().length === 0 && this.directPresets().length === 0 && !serverMatch
      && this.pluginMatches().length === 0 && this.brandMatches().length === 0;
  }

  private showPublicSearch(): boolean {
    const query = this.query.trim();
    if (this.category || !publicMcpCatalogQuery(query, '').eligible) return false;
    return this.searchRequested !== query || this.state().searching || Boolean(this.state().searchError);
  }

  private changeQuery(value: string): void {
    this.query = value;
    this.visibleCount = CONNECTION_CATALOG_PAGE_SIZE;
    this.pluginCount = PLUGIN_PAGE_SIZE;
    this.closeDetail();
    this.searchRequested = '';
    if (this.searchTimer >= 0) clearTimeout(this.searchTimer);
    this.searchTimer = -1;
    if (!publicMcpCatalogQuery(value, '').eligible) return;
    this.searchTimer = setTimeout((): void => {
      if (this.noLocalMatch()) void this.searchPublic(value);
    }, PUBLIC_MCP_SEARCH_DEBOUNCE_MS) as number;
  }

  private async searchPublic(value: string): Promise<void> {
    const query = value.trim();
    this.searchRequested = query;
    await this.controller.searchPublic(query);
  }

  private publicServers(): CatalogMcpServerView[] {
    return this.searchRequested === this.query.trim() ? this.state().publicServers : [];
  }

  private startAdding(id: string): void {
    this.closeDetail();
    if (id.startsWith('preset:')) {
      const preset = this.state().presets.find((item: McpSourcePresetView): boolean => `preset:${item.id}` === id);
      if (preset !== undefined) this.form = beginSourceForm('mcp', preset);
    } else this.form = beginSourceForm(id);
    this.adding = true;
  }

  private startCatalogMcp(server: CatalogMcpServerView): void {
    this.form = beginSourceForm('mcp');
    this.form.name = server.name;
    this.form.url = server.source;
    this.form.auth = server.authType || 'none';
    this.form.authHeader = server.headerName || 'x-api-key';
    this.adding = true;
  }

  private async createSource(): Promise<void> {
    const result = await this.controller.createSource(this.form);
    if (!result.ok) return;
    this.adding = false;
    if (result.oauthServerId) await this.authorizeMcp(result.oauthServerId);
  }

  private async authorizeMcp(serverId: string): Promise<void> {
    const server = this.state().servers.find((item: McpServerIntegrationView): boolean => item.id === serverId);
    if (server === undefined) return;
    this.mcpServerId = serverId;
    await this.mcpOAuth.begin(mcpServerOAuthBeginInput(server));
  }

  private async connectPublicMcp(server: CatalogMcpServerView): Promise<void> {
    this.actionError = '';
    if (server.authType !== 'oauth') {
      this.startCatalogMcp(server);
      return;
    }
    const input: Record<string, Object> = {};
    input['name'] = server.name;
    input['endpoint'] = server.source;
    input['client'] = 'mobile';
    try {
      const result = asRecord(await integrationSender(this.spaceId)('mcp/servers/connect', input));
      const signIn = asRecord(result?.['signIn']);
      this.mcpServerId = typeof asRecord(result?.['server'])?.['id'] === 'string'
        ? asRecord(result?.['server'])!['id'] as string : '';
      await this.controller.load();
      if (signIn?.['status'] === 'authorization_required' && typeof signIn['sessionId'] === 'string'
        && typeof signIn['authorizationUrl'] === 'string') {
        this.mcpOAuth.adopt(signIn['sessionId'] as string, signIn['authorizationUrl'] as string);
      }
    } catch (error) {
      this.actionError = error instanceof Error ? error.message : t('Could not connect');
      await this.controller.load();
    }
  }

  private openServer(id: string): void {
    const route: ThreadRoute = { botId: '', groupId: '', title: '', serverId: id, spaceId: this.spaceId || undefined };
    this.stack.pushPathByName('mcpServer', route);
  }

  private openSource(id: string): void {
    const route: ThreadRoute = { botId: '', groupId: '', title: '', sourceId: id, spaceId: this.spaceId || undefined };
    this.stack.pushPathByName('toolSource', route);
  }

  private chatBot(): NamedChoiceView | null {
    const active = this.state().bots.filter((bot: NamedChoiceView): boolean => !bot.archived);
    return active.find((bot: NamedChoiceView): boolean => bot.id === this.preferredBotId) ?? active[0] ?? null;
  }

  private openChatApp(): void {
    const bot = this.chatBot();
    if (bot === null) return;
    const route: ThreadRoute = { botId: bot.id, groupId: '', title: bot.name, spaceId: this.actingSpaceId || undefined };
    this.stack.pushPathByName('chat', route);
  }

  private async changeAvailability(id: string, all: boolean, ids: string[]): Promise<void> {
    this.actionError = '';
    try {
      await integrationSender(this.spaceId)('availability/set', availabilitySetInput('mcpServer', id, all, ids));
      await this.controller.load();
    } catch (error) {
      this.actionError = error instanceof Error ? error.message : t('Could not change where this is available');
    }
  }

  private connectionFailure(): string {
    const failure = this.connectionState().error;
    if (failure === 'oauth_denied') return t('Authorization was denied');
    if (failure === 'oauth_invalid' || failure === 'oauth_open_failed') return t('Could not sign in');
    return failure;
  }

  private mcpFailure(): string {
    const failure = this.mcpState().error;
    if (failure === 'oauth_denied') return t('Authorization was denied');
    if (failure === 'oauth_invalid') return t('Could not sign in');
    return failure;
  }

  @Builder
  addMenu() {
    Menu() {
      MenuItem({ content: t('MCP server') }).onClick((): void => { this.startAdding('mcp'); })
      MenuItem({ content: 'OpenAPI' }).onClick((): void => { this.startAdding('api'); })
      MenuItem({ content: 'GraphQL' }).onClick((): void => { this.startAdding('graphql'); })
      ForEach(addMenuPresets(presetsOutsideCatalog(this.state().presets, this.controller.mergedCatalog())),
        (preset: McpSourcePresetView): void => {
          MenuItem({ content: preset.name }).onClick((): void => { this.startAdding(`preset:${preset.id}`); })
        }, (preset: McpSourcePresetView): string => preset.id)
    }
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
    NavDestination() {
      Column({ space: 14 }) {
        if (this.adding) {
          Scroll() {
            SourceForm({
              form: this.form, spaces: this.state().spaces, bots: this.state().bots, currentSpaceId: this.actingSpaceId,
              organizationName: this.controller.organizationName(), busy: this.state().busy === 'source', error: this.state().error,
              onChange: (form: SourceFormState): void => { this.form = form; },
              onAdd: (): void => { void this.createSource(); },
              onBack: (): void => { this.adding = false; },
            })
          }
          .layoutWeight(1)
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
        } else {
          if (this.detailItem() === null) {
            ModelPageHeader({ title: t('Integrations'), actionLabel: t('Add custom'), onBack: (): void => { this.stack.pop(); } })
              .bindMenu(this.addMenu)
            ModelSearchField({ value: this.query, placeholder: t('Search apps'), onChange: (value: string): void => { this.changeQuery(value); } })
          }
          Scroll() {
            Column({ space: 16 }) {
              if (this.detailItem() !== null) {
                IntegrationDetail({
                  item: this.detailItem()!, accounts: this.accounts(this.detailItem()!),
                  organizationName: this.controller.organizationName(), tools: this.tools, toolsLoading: this.toolsLoading,
                  toolsFailed: this.toolsError, busy: Boolean(this.state().busy) || this.connectionState().pending,
                  chatBotAvailable: this.chatBot() !== null, spaceId: this.spaceId,
                  onBack: (): void => { this.closeDetail(); },
                  onConnect: (target: string, reconnect: string): void => { void this.connect(this.detailItem()!, target, reconnect); },
                  onRename: (row: ConnectionView, label: string): void => { void this.controller.rename(row, label); },
                  onRemove: (row: ConnectionView): void => { this.confirmRevoke(row); },
                  onUninstall: (): void => { this.confirmUninstall(); },
                  onRetryTools: (): void => { void this.loadTools(this.detailItem()!); },
                  onOpenChatApp: (): void => { this.openChatApp(); },
                })
              } else {
                if (this.categoryChoices().length > 2 || this.category) {
                  ModelMenuRow({
                    label: t('Category'), value: this.category ? this.categoryLabel(this.category) : t('All'),
                    choices: this.categoryChoices(), selected: this.category,
                    onSelect: (key: string): void => {
                      this.category = key;
                      this.visibleCount = CONNECTION_CATALOG_PAGE_SIZE;
                      this.pluginCount = PLUGIN_PAGE_SIZE;
                    },
                  })
                }
                if (!this.query.trim() && !this.category) {
                  InstalledAppsSection({
                    catalog: this.controller.mergedCatalog(), connections: this.state().connections, servers: this.state().servers,
                    installs: this.state().installs, entries: this.state().entries, spaceAccess: this.state().spaceAccess, disabled: Boolean(this.state().busy),
                    onOpenApp: (item: ConnectionCatalogItemView): void => { this.openInstalledApp(item); },
                    onOpenServer: (id: string): void => { this.openServer(id); },
                    onOpenSource: (id: string): void => { this.openSource(id); },
                    onOpenPlugin: (install: CapabilityInstallView): void => { this.openInstalledPlugin(install); },
                    onAvailability: (id: string, all: boolean, ids: string[]): void => { void this.changeAvailability(id, all, ids); },
                  })
                }
                if (!this.query.trim() && !this.category) {
                  IntegrationNavigationRow({ title: t('Templates'), skill: true,
                    onTap: (): void => {
                      const route: ThreadRoute = {
                        botId: '', groupId: '', title: t('Bot templates'), spaceId: this.spaceId || selectedSpaceId(),
                      };
                      this.stack.pushPathByName('botTemplates', route);
                    } })
                }
                if (this.query.trim() && !this.category) {
                  ForEach(this.state().servers.filter((server: McpServerIntegrationView): boolean => matchesWordPrefixes(`${server.name} ${server.description}`, this.query)),
                    (server: McpServerIntegrationView): void => {
                      IntegrationNavigationRow({ title: server.name, detail: server.description, onTap: (): void => { this.openServer(server.id); } })
                    }, (server: McpServerIntegrationView): string => server.id)
                }
                ConnectionCatalogSection({
                  apps: this.visibleApps(), presets: this.directPresets(), addedEndpoints: this.addedEndpoints(),
                  busyKey: this.connectingKey, hasMore: this.filteredApps().length > this.visibleApps().length,
                  onConnect: (item: ConnectionCatalogItemView): void => {
                    if (this.controller.organizationName()) this.openDetail(item);
                    else void this.connect(item, 'me', '');
                  },
                  onPreset: (preset: McpSourcePresetView): void => {
                    this.form = beginSourceForm('mcp', preset);
                    this.adding = true;
                  },
                  onShowMore: (): void => { this.visibleCount += CONNECTION_CATALOG_PAGE_SIZE; },
                })
                PluginCatalogSection({
                  loading: this.state().loading && this.state().loaded, failed: this.state().unavailableRegistries.length > 0,
                  filtering: Boolean(this.query.trim() || this.category), pluginMatches: this.pluginMatches(),
                  brandMatches: this.brandMatches(), pluginCount: this.pluginCount, plugins: this.pluginEntries(),
                  categories: this.categoryChoices().slice(1).map((choice: ModelMenuChoice): string => choice.key),
                  installedSources: this.installedSources(), connectedBrands: this.connectedBrands(),
                  categoryText: (category: string): string => this.categoryLabel(category),
                  onRetry: (): void => { void this.controller.load(); },
                  onShowMore: (): void => { this.pluginCount += PLUGIN_PAGE_SIZE; },
                  onViewCategory: (category: string): void => { this.category = category; this.pluginCount = PLUGIN_PAGE_SIZE; },
                  onOpenPlugin: (entry: PluginEntryView): void => { this.openPlugin(entry); },
                  onOpenBrand: (brand: PluginBrandView): void => { this.openBrand(brand); },
                })
                if (this.showPublicSearch()) {
                  IntegrationCompactButton({ label: t('Search public MCP directory'), disabled: this.state().searching,
                    onTap: (): void => {
                      if (!this.state().searching) void this.searchPublic(this.query);
                    } })
                }
                if (this.noLocalMatch() && !this.state().searching && this.publicServers().length === 0) {
                  ModelSecondaryText({ text: t('No apps match your search.') })
                }
                if (this.state().searching) ModelSecondaryText({ text: t('Loading…') })
                ForEach(this.publicServers(), (server: CatalogMcpServerView): void => {
                  IntegrationNavigationRow({
                    title: server.name, detail: server.source,
                    value: this.addedEndpoints().includes(server.source) ? t('Added') : '',
                    chevron: !this.addedEndpoints().includes(server.source), clickable: !this.addedEndpoints().includes(server.source),
                    onTap: (): void => { if (!this.addedEndpoints().includes(server.source)) void this.connectPublicMcp(server); },
                  })
                }, (server: CatalogMcpServerView): string => server.source)
                if (this.state().searchError) ErrorText({ message: this.state().searchError })
              }
              if (this.state().loading && !this.state().loaded) ModelSecondaryText({ text: t('Loading…') })
              if (this.state().error) {
                ErrorText({ message: this.state().error })
                ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.controller.load(); } })
              }
              if (this.actionError) ErrorText({ message: this.actionError })
              if (this.connectionFailure()) ErrorText({ message: this.connectionFailure() })
              if (this.mcpFailure()) ErrorText({ message: this.mcpFailure() })
              if (this.connectionState().status === 'pending') {
                ModelSecondaryText({ text: t('Connection pending') })
              }
            }
            .width('100%')
            .padding({ bottom: 32 })
          }
          .layoutWeight(1)
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20, top: 12 })
      .backgroundColor(appearance.tokens().background)
      .bindSheet(this.mcpState().open, this.mcpSheet(), {
        height: SheetSize.LARGE, showClose: true,
        onWillDismiss: (action: DismissSheetAction): void => {
        if (this.mcpState().open) this.mcpOAuth.cancel();
        action.dismiss();
      },
      })
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
