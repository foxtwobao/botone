// Loading and account/source mutations for the Integrations screen. Optional organization and
// plugin-category reads degrade independently; connection writes succeed only after the RPC does.
import type { IntegrationSend } from './integration-transport';
import {
  decodeActiveOrganizationId,
  decodeBotChoices,
  decodeCapabilityInstalls,
  decodeCatalogSearch,
  decodeConnectionCatalog,
  decodeConnections,
  decodeIntegrationServers,
  decodeMarketplaceCatalog,
  decodeMcpSpaceAccess,
  decodeOrganizations,
  decodeSourcePresets,
  decodeSpaceChoices,
} from '../../../contract/decode-integrations';
import type {
  CatalogMcpServerView,
} from './catalog-rules';
import { catalogMcpServers, catalogWithOrganizationConnections } from './catalog-rules';
import type {
  CapabilityInstallView,
  ConnectionCatalogItemView,
  ConnectionView,
  McpServerIntegrationView,
  McpSourcePresetView,
  McpSpaceAccessView,
  NamedChoiceView,
  OrganizationView,
  PluginEntryView,
} from '../../../contract/decode-integrations';
import { sourceCreateRequest } from '../sources/source-form-rules';
import type { SourceFormState } from '../sources/source-form-rules';
import { connectionLabelFrom, nextCatalogAccountLabel } from './catalog-rules';

export interface IntegrationState {
  loading: boolean;
  loaded: boolean;
  error: string;
  busy: string;
  catalog: ConnectionCatalogItemView[];
  connections: ConnectionView[];
  servers: McpServerIntegrationView[];
  installs: CapabilityInstallView[];
  presets: McpSourcePresetView[];
  bots: NamedChoiceView[];
  spaces: NamedChoiceView[];
  organizations: OrganizationView[];
  activeOrganizationId: string;
  entries: PluginEntryView[];
  unavailableRegistries: string[];
  spaceAccess: McpSpaceAccessView | null;
  publicServers: CatalogMcpServerView[];
  searching: boolean;
  searchError: string;
}

export interface SourceCreateResult {
  ok: boolean;
  oauthServerId: string;
}

function failure(error: Object): string {
  return error instanceof Error ? error.message : 'Could not load integrations';
}

export class IntegrationController {
  private send: IntegrationSend;
  private actingSpaceId: string;
  private generation: number = 0;
  private searchGeneration: number = 0;
  private listeners: Set<() => void> = new Set<() => void>();
  private state: IntegrationState = {
    loading: false, loaded: false, error: '', busy: '', catalog: [], connections: [], servers: [], installs: [],
    presets: [], bots: [], spaces: [], organizations: [], activeOrganizationId: '', entries: [],
    unavailableRegistries: [], spaceAccess: null, publicServers: [], searching: false, searchError: '',
  };

  constructor(send: IntegrationSend, actingSpaceId: string) {
    this.send = send;
    this.actingSpaceId = actingSpaceId;
  }

  snapshot(): IntegrationState {
    return this.state;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  private publish(): void {
    for (const listener of this.listeners) listener();
  }

  mergedCatalog(): ConnectionCatalogItemView[] {
    return catalogWithOrganizationConnections(this.state.catalog, this.state.connections);
  }

  activeOrganization(): OrganizationView | null {
    return this.state.organizations.find((org: OrganizationView): boolean => org.spaceIds.includes(this.actingSpaceId))
      ?? this.state.organizations.find((org: OrganizationView): boolean => org.id === this.state.activeOrganizationId)
      ?? null;
  }

  organizationName(): string {
    const organization = this.activeOrganization();
    return organization !== null && organization.role !== 'member' && organization.memberCount > 1
      ? organization.name : '';
  }

  async load(): Promise<boolean> {
    const generation = ++this.generation;
    this.state.loading = true;
    this.state.error = '';
    this.publish();
    try {
      const catalog = decodeConnectionCatalog(await this.send('connections/catalog', {}));
      if (catalog === null) throw new Error('Could not load integrations');
      const values = await Promise.all([
        this.send('connections/list', {}), this.send('mcp/servers/list', {}),
        this.send('capabilities/list', {}), this.send('capabilities/sourcePresets', {}),
        this.send('bots/list', {}), this.send('spaces/list', {}),
      ]);
      const connections = decodeConnections(values[0]);
      const servers = decodeIntegrationServers(values[1]);
      const installs = decodeCapabilityInstalls(values[2]);
      const presets = decodeSourcePresets(values[3]);
      const bots = decodeBotChoices(values[4]);
      const spaces = decodeSpaceChoices(values[5]);
      if (connections === null || servers === null || installs === null || presets === null || bots === null || spaces === null) {
        throw new Error('Could not load integrations');
      }
      let organizations: OrganizationView[] = [];
      let activeOrganizationId = '';
      let entries: PluginEntryView[] = this.state.entries;
      let unavailableRegistries: string[] = this.state.unavailableRegistries;
      let spaceAccess: McpSpaceAccessView | null = null;
      try {
        const raw = await this.send('organizations/list', {});
        organizations = decodeOrganizations(raw) ?? [];
        activeOrganizationId = decodeActiveOrganizationId(raw);
      } catch (error) {
        // Servers without organizations hide the owner picker rather than failing the app catalog.
      }
      try {
        const input: Record<string, Object> = {};
        input['query'] = '';
        const marketplace = decodeMarketplaceCatalog(await this.send('marketplace/catalog', input));
        if (marketplace !== null) {
          entries = marketplace.entries;
          unavailableRegistries = marketplace.unavailableRegistries;
        } else if (unavailableRegistries.length === 0) {
          unavailableRegistries = ['unavailable'];
        }
      } catch (error) {
        // Keep last seen entries on refresh failure, but surface the failure flag for Retry.
        if (unavailableRegistries.length === 0) unavailableRegistries = ['unavailable'];
      }
      try {
        spaceAccess = decodeMcpSpaceAccess(await this.send('mcp/servers/spaceAccess', {}));
      } catch (error) {
        spaceAccess = null;
      }
      if (generation !== this.generation) return false;
      this.state.catalog = catalog;
      this.state.connections = connections;
      this.state.servers = servers;
      this.state.installs = installs;
      this.state.presets = presets;
      this.state.bots = bots;
      this.state.spaces = spaces;
      this.state.organizations = organizations;
      this.state.activeOrganizationId = activeOrganizationId;
      this.state.entries = entries;
      this.state.unavailableRegistries = unavailableRegistries;
      this.state.spaceAccess = spaceAccess;
      this.state.loading = false;
      this.state.loaded = true;
      this.publish();
      return true;
    } catch (error) {
      if (generation !== this.generation) return false;
      this.state.loading = false;
      this.state.error = failure(error as Object);
      this.publish();
      return false;
    }
  }

  private async mutate(key: string, work: () => Promise<void>): Promise<boolean> {
    if (this.state.busy) return false;
    this.state.busy = key;
    this.state.error = '';
    this.publish();
    try {
      await work();
      const loaded = await this.load();
      this.state.busy = '';
      this.publish();
      return loaded;
    } catch (error) {
      this.state.busy = '';
      this.state.error = failure(error as Object);
      this.publish();
      return false;
    }
  }

  async rename(row: ConnectionView, displayName: string): Promise<boolean> {
    const trimmed = displayName.trim();
    if (!trimmed || trimmed.length > 80 || trimmed === row.displayName) return true;
    return this.mutate(`rename:${row.id}`, async (): Promise<void> => {
      const input: Record<string, Object> = {};
      input['connectionId'] = row.id;
      input['displayName'] = trimmed;
      await this.send('connections/rename', input);
    });
  }

  async revoke(row: ConnectionView): Promise<boolean> {
    return this.mutate(row.id, async (): Promise<void> => {
      const input: Record<string, Object> = {};
      input['connectionId'] = row.id;
      await this.send('connections/revoke', input);
    });
  }

  async uninstall(item: ConnectionCatalogItemView, accounts: ConnectionView[]): Promise<boolean> {
    return this.mutate(`uninstall:${item.connectorId}:${item.slug}`, async (): Promise<void> => {
      for (const row of accounts) {
        if (!row.manageable) continue;
        const input: Record<string, Object> = {};
        input['connectionId'] = row.id;
        await this.send('connections/revoke', input);
      }
    });
  }

  connectionBegin(item: ConnectionCatalogItemView, target: string, reconnectId: string): Record<string, Object> {
    if (reconnectId) {
      const input: Record<string, Object> = {};
      input['connectionId'] = reconnectId;
      return input;
    }
    const input: Record<string, Object> = {};
    input['connectorId'] = item.connectorId;
    input['provider'] = item.slug;
    input['displayName'] = target === 'organization' ? connectionLabelFrom(item.name, item.slug) : nextCatalogAccountLabel(this.state.connections, item);
    return input;
  }

  connectionProcedure(target: string, reconnectId: string): string {
    if (reconnectId) return 'connections/reconnectOrganization';
    return target === 'organization' ? 'connections/beginForOrganization' : 'connections/begin';
  }

  async createSource(form: SourceFormState): Promise<SourceCreateResult> {
    const request = sourceCreateRequest(form, this.organizationName());
    let oauthServerId = '';
    const ok = await this.mutate('source', async (): Promise<void> => {
      const created = await this.send(request.procedure, request.input);
      if (request.oauth) {
        const rows = decodeIntegrationServers([created]);
        oauthServerId = rows?.[0]?.id ?? '';
        if (!oauthServerId) throw new Error('Could not add source');
      }
    });
    return { ok: ok, oauthServerId: ok ? oauthServerId : '' };
  }

  async searchPublic(query: string): Promise<boolean> {
    const generation = ++this.searchGeneration;
    this.state.searching = true;
    this.state.searchError = '';
    this.publish();
    try {
      const input: Record<string, Object> = {};
      input['query'] = query;
      input['usePublicCatalog'] = true;
      const results = decodeCatalogSearch(await this.send('capabilities/catalogSearch', input));
      if (results === null) throw new Error('Could not connect');
      if (generation !== this.searchGeneration) return false;
      this.state.publicServers = catalogMcpServers(results,
        this.mergedCatalog().map((item: ConnectionCatalogItemView): string => item.name));
      this.state.searching = false;
      this.publish();
      return true;
    } catch (error) {
      if (generation !== this.searchGeneration) return false;
      this.state.searching = false;
      this.state.searchError = failure(error as Object);
      this.publish();
      return false;
    }
  }

  cancel(): void {
    this.generation += 1;
    this.searchGeneration += 1;
    this.state.loading = false;
    this.state.searching = false;
    this.publish();
  }
}
