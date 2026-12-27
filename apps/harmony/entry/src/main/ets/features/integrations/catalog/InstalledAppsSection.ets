// Installed apps and connector plugins, standalone MCP servers and custom tool sources.
import { t } from '../../../i18n/i18n';
import type {
  CapabilityInstallView,
  ConnectionCatalogItemView,
  ConnectionView,
  McpServerIntegrationView,
  McpSpaceAccessView,
  PluginEntryView,
  SpaceServerAvailabilityView,
} from '../../../contract/decode-integrations';
import { catalogItemAccounts, isCatalogItemConnected } from './catalog-rules';
import { IntegrationNavigationRow } from './integration-controls';
import { ModelSectionLabel } from '../../models/ui/model-controls';
import { mcpServerConnection, mcpServerNeedsSignIn } from '../mcp/mcp-rules';
import { installedPluginParams, installedPluginParts } from '../plugins/plugin-rules';
import type { PluginOpenParams } from '../plugins/plugin-rules';
import { SpaceAvailabilityPicker } from '../sources/availability-controls';

@ComponentV2
export struct InstalledAppsSection {
  @Param catalog: ConnectionCatalogItemView[] = [];
  @Param connections: ConnectionView[] = [];
  @Param servers: McpServerIntegrationView[] = [];
  @Param installs: CapabilityInstallView[] = [];
  @Param entries: PluginEntryView[] = [];
  @Param spaceAccess: McpSpaceAccessView | null = null;
  @Param disabled: boolean = false;
  @Event onOpenApp: (item: ConnectionCatalogItemView) => void = (_item: ConnectionCatalogItemView): void => {};
  @Event onOpenServer: (id: string) => void = (_id: string): void => {};
  @Event onOpenSource: (id: string) => void = (_id: string): void => {};
  @Event onOpenPlugin: (install: CapabilityInstallView) => void = (_install: CapabilityInstallView): void => {};
  @Event onAvailability: (id: string, all: boolean, ids: string[]) => void =
    (_id: string, _all: boolean, _ids: string[]): void => {};

  private connected(): ConnectionCatalogItemView[] {
    return this.catalog.filter((item: ConnectionCatalogItemView): boolean => isCatalogItemConnected(this.connections, item));
  }

  private standalone(): McpServerIntegrationView[] {
    const ids = new Set<string>();
    for (const server of this.servers) ids.add(server.id);
    return this.servers.filter((server: McpServerIntegrationView): boolean => !server.installId
      && !(server.accountOfId && ids.has(server.accountOfId)));
  }

  private sources(): CapabilityInstallView[] {
    return this.installs.filter((item: CapabilityInstallView): boolean => item.kind === 'mcp'
      || item.kind === 'api' || item.kind === 'graphql');
  }

  private plugins(): CapabilityInstallView[] {
    return this.installs.filter((item: CapabilityInstallView): boolean => item.kind === 'plugin'
      && installedPluginParts(item).includes('connector'));
  }

  private pluginParams(install: CapabilityInstallView): PluginOpenParams {
    return installedPluginParams(install, this.entries);
  }

  private pluginDetail(install: CapabilityInstallView): string {
    if (install.organization) return t('Organization');
    const count = this.servers.filter((server: McpServerIntegrationView): boolean => server.installId === install.id).length;
    if (count === 1) return t('1 connector');
    const values: Record<string, string | number> = {};
    values['count'] = count;
    return t('{count} connectors', values);
  }

  private pluginNeedsSignIn(install: CapabilityInstallView): boolean {
    return install.manageable && this.servers.some((server: McpServerIntegrationView): boolean =>
      server.installId === install.id && mcpServerNeedsSignIn(server));
  }

  private status(server: McpServerIntegrationView): string {
    const state = mcpServerConnection(server);
    if (state === 'disabled') return t('Disabled');
    if (state === 'needs_client') return t('Needs an OAuth client ID');
    if (state === 'needs_sign_in') return t('Needs sign-in');
    if (state === 'not_working') return t('Not working');
    if (state === 'connected') return t('Connected');
    return t('Not connected');
  }

  private appDetail(item: ConnectionCatalogItemView): string {
    const accounts = catalogItemAccounts(this.connections, item);
    if (accounts.some((row: ConnectionView): boolean => row.organization)) return t('Organization');
    const values: Record<string, string | number> = {};
    values['count'] = accounts.length;
    return accounts.length === 1 ? t('1 account') : t('{count} accounts', values);
  }

  private sourceKind(kind: string): string {
    return kind === 'api' ? 'OpenAPI' : kind === 'graphql' ? 'GraphQL' : 'MCP';
  }

  build() {
    if (this.connected().length || this.plugins().length || this.standalone().length || this.sources().length) {
      Column({ space: 6 }) {
        ModelSectionLabel({ label: t('Apps') })
        ForEach(this.connected(), (item: ConnectionCatalogItemView): void => {
          IntegrationNavigationRow({
            title: item.name, detail: this.appDetail(item), logo: item.logo ?? '', value: t('Connected'),
            disabled: this.disabled, onTap: (): void => { this.onOpenApp(item); },
          })
        }, (item: ConnectionCatalogItemView): string => `${item.connectorId}:${item.slug}`)
        ForEach(this.plugins(), (install: CapabilityInstallView): void => {
          IntegrationNavigationRow({
            title: this.pluginParams(install).name, detail: this.pluginDetail(install), logo: this.pluginParams(install).logo,
            value: this.pluginNeedsSignIn(install) ? t('Sign in') : '', chevron: !this.pluginNeedsSignIn(install),
            disabled: this.disabled, onTap: (): void => { this.onOpenPlugin(install); },
          })
        }, (install: CapabilityInstallView): string => install.id)
        ForEach(this.standalone(), (server: McpServerIntegrationView): void => {
          IntegrationNavigationRow({
            title: server.name, detail: server.organization ? t('Organization') : server.description,
            logo: server.logo, value: this.status(server), disabled: this.disabled,
            onTap: (): void => { this.onOpenServer(server.id); },
          })
        }, (server: McpServerIntegrationView): string => server.id)
        ForEach(this.sources(), (source: CapabilityInstallView): void => {
          IntegrationNavigationRow({
            title: source.name, detail: this.sourceKind(source.kind), disabled: this.disabled,
            onTap: (): void => { this.onOpenSource(source.id); },
          })
        }, (source: CapabilityInstallView): string => source.id)
        if (this.spaceAccess !== null) {
          ForEach(this.spaceAccess!.servers.filter((shared: SpaceServerAvailabilityView): boolean => !this.servers.some((server: McpServerIntegrationView): boolean => server.id === shared.id)),
            (shared: SpaceServerAvailabilityView): void => {
              ModelSectionLabel({ label: shared.name })
              SpaceAvailabilityPicker({
                availability: shared.availability, spaces: this.spaceAccess?.spaces ?? [], disabled: this.disabled,
                onSave: (all: boolean, ids: string[]): void => { this.onAvailability(shared.id, all, ids); },
              })
            }, (shared: SpaceServerAvailabilityView): string => shared.id)
        }
      }
      .width('100%')
    }
  }
}
