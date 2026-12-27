// Plugin preview, installation parts, managed-app state and per-bot MCP assignment mutations.
import type { IntegrationSend } from '../catalog/integration-transport';
import {
  decodeActiveOrganizationId,
  decodeCapabilityInstalls,
  decodeConnectionCatalog,
  decodeConnections,
  decodeIntegrationServers,
  decodeOrganizations,
  decodeSpaceChoices,
} from '../../../contract/decode-integrations';
import type {
  CapabilityInstallView,
  ConnectionCatalogItemView,
  ConnectionView,
  McpServerIntegrationView,
  NamedChoiceView,
  OrganizationView,
} from '../../../contract/decode-integrations';
import { decodePluginPreview } from '../../../contract/decode-plugins';
import type { PluginPreviewView } from '../../../contract/decode-plugins';
import { isCatalogItemConnected } from '../catalog/catalog-rules';
import { availabilitySetInput } from '../sources/source-form-rules';
import type { McpAssignmentView } from '../mcp/mcp-server-controller';
import {
  activePluginOrganization,
  canSharePlugin,
  pluginInstallDetails,
  pluginInstallInput,
  pluginInstallIsReadOnly,
  pluginInstallScope,
  pluginOrganizationName,
  selectPluginInstall,
  togglePluginPart,
} from './plugin-rules';
import type { PluginDetailsView, PluginOpenParams } from './plugin-rules';

export interface PluginState {
  loading: boolean;
  loaded: boolean;
  previewLoading: boolean;
  busy: string;
  error: string;
  installs: CapabilityInstallView[];
  servers: McpServerIntegrationView[];
  catalog: ConnectionCatalogItemView[];
  connections: ConnectionView[];
  assignments: McpAssignmentView[];
  spaces: NamedChoiceView[];
  organizations: OrganizationView[];
  activeOrganizationId: string;
  preview: PluginPreviewView | null;
  forOrganization: boolean;
}

function failure(error: Object, fallback: string): string {
  return error instanceof Error ? error.message : fallback;
}

function decodeAssignments(value: Object | undefined): McpAssignmentView[] | null {
  if (!Array.isArray(value)) return null;
  const out: McpAssignmentView[] = [];
  for (const item of value as Object[]) {
    if (item === null || typeof item !== 'object' || Array.isArray(item)) return null;
    const row = item as Record<string, Object>;
    if (typeof row['botId'] !== 'string' || typeof row['serverId'] !== 'string') return null;
    out.push({ botId: row['botId'] as string, serverId: row['serverId'] as string });
  }
  return out;
}

export class PluginController {
  private send: IntegrationSend;
  private request: PluginOpenParams;
  private spaceId: string;
  private botId: string;
  private generation: number = 0;
  private previewGeneration: number = 0;
  private listeners: Set<() => void> = new Set<() => void>();
  private state: PluginState = {
    loading: false, loaded: false, previewLoading: false, busy: '', error: '', installs: [], servers: [],
    catalog: [], connections: [], assignments: [], spaces: [], organizations: [], activeOrganizationId: '',
    preview: null, forOrganization: false,
  };

  constructor(send: IntegrationSend, request: PluginOpenParams, spaceId: string, botId: string) {
    this.send = send;
    this.request = request;
    this.spaceId = spaceId;
    this.botId = botId;
    this.state.forOrganization = request.organization;
  }

  snapshot(): PluginState {
    return this.state;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  private publish(): void {
    for (const listener of this.listeners) listener();
  }

  private managed(): boolean {
    return Boolean(this.request.managedConnectorId && this.request.managedSlug);
  }

  activeOrganization(): OrganizationView | null {
    return activePluginOrganization(this.state.organizations, this.state.activeOrganizationId, this.spaceId);
  }

  canShare(): boolean {
    return canSharePlugin(this.activeOrganization());
  }

  organizationName(): string {
    return pluginOrganizationName(this.activeOrganization());
  }

  organizationScope(): boolean {
    return pluginInstallScope(this.request.organization, this.canShare(), this.state.forOrganization);
  }

  private directSavedInstall(): CapabilityInstallView | null {
    return selectPluginInstall(this.state.installs, [this.request.installedSource], this.request.installId,
      this.organizationScope());
  }

  install(): CapabilityInstallView | null {
    // Upstream two-level match: the requested saved source always wins over preview's source.
    const direct = this.directSavedInstall();
    if (direct !== null) return direct;
    if (this.state.preview === null) return null;
    return selectPluginInstall(this.state.installs, [this.state.preview.installedSource], this.request.installId,
      this.organizationScope());
  }

  details(): PluginDetailsView {
    return pluginInstallDetails(this.install(), this.state.preview, this.state.servers);
  }

  readOnly(): boolean {
    return pluginInstallIsReadOnly(this.install(), this.organizationScope(), this.canShare());
  }

  managedApp(): ConnectionCatalogItemView | null {
    if (!this.managed()) return null;
    return this.state.catalog.find((item: ConnectionCatalogItemView): boolean =>
      item.connectorId === this.request.managedConnectorId && item.slug === this.request.managedSlug) ?? null;
  }

  managedConnected(): boolean {
    const app = this.managedApp();
    return app !== null && isCatalogItemConnected(this.state.connections, app);
  }

  assigned(serverId: string): boolean {
    return this.state.assignments.some((row: McpAssignmentView): boolean => row.serverId === serverId);
  }

  hasBot(): boolean {
    return Boolean(this.botId);
  }

  setBotId(value: string): void {
    this.botId = value;
  }

  async load(): Promise<boolean> {
    const generation = ++this.generation;
    this.state.loading = true;
    this.state.error = '';
    this.publish();
    try {
      const reads: Promise<Object>[] = [this.send('capabilities/list', {}), this.send('mcp/servers/list', {})];
      if (this.managed()) reads.push(this.send('connections/catalog', {}), this.send('connections/list', {}));
      if (this.botId) {
        const input: Record<string, Object> = {};
        input['botId'] = this.botId;
        reads.push(this.send('mcp/assignments/list', input));
      }
      const values = await Promise.all(reads);
      const installs = decodeCapabilityInstalls(values[0]);
      const servers = decodeIntegrationServers(values[1]);
      if (installs === null || servers === null) throw new Error('Could not load plugin');
      let catalog: ConnectionCatalogItemView[] = [];
      let connections: ConnectionView[] = [];
      let assignments: McpAssignmentView[] = [];
      let index = 2;
      if (this.managed()) {
        const decodedCatalog = decodeConnectionCatalog(values[index]);
        const decodedConnections = decodeConnections(values[index + 1]);
        if (decodedCatalog === null || decodedConnections === null) throw new Error('Could not load plugin');
        catalog = decodedCatalog;
        connections = decodedConnections;
        index += 2;
      }
      if (this.botId) {
        const decoded = decodeAssignments(values[index]);
        if (decoded === null) throw new Error('Could not load plugin');
        assignments = decoded;
      }
      let organizations: OrganizationView[] = [];
      let activeOrganizationId = '';
      let spaces: NamedChoiceView[] = [];
      try {
        const raw = await this.send('organizations/list', {});
        organizations = decodeOrganizations(raw) ?? [];
        activeOrganizationId = decodeActiveOrganizationId(raw);
      } catch (error) {
        organizations = [];
      }
      try {
        spaces = decodeSpaceChoices(await this.send('spaces/list', {})) ?? [];
      } catch (error) {
        spaces = [];
      }
      if (generation !== this.generation) return false;
      this.state.installs = installs;
      this.state.servers = servers;
      this.state.catalog = catalog;
      this.state.connections = connections;
      this.state.assignments = assignments;
      this.state.organizations = organizations;
      this.state.activeOrganizationId = activeOrganizationId;
      this.state.spaces = spaces;
      this.state.loading = false;
      this.state.loaded = true;
      this.publish();
      return await this.loadPreview();
    } catch (error) {
      if (generation !== this.generation) return false;
      this.state.loading = false;
      this.state.error = failure(error as Object, 'Could not load plugin');
      this.publish();
      return false;
    }
  }

  async loadPreview(): Promise<boolean> {
    const generation = ++this.previewGeneration;
    if (this.directSavedInstall() !== null) {
      this.state.preview = null;
      this.state.previewLoading = false;
      this.publish();
      return true;
    }
    this.state.previewLoading = true;
    this.state.error = '';
    this.publish();
    try {
      const input: Record<string, Object> = {};
      input['source'] = this.request.source;
      const preview = decodePluginPreview(await this.send('capabilities/pluginPreview', input));
      if (preview === null) throw new Error('Could not preview plugin');
      if (generation !== this.previewGeneration) return false;
      this.state.preview = preview;
      this.state.previewLoading = false;
      this.publish();
      return true;
    } catch (error) {
      if (generation !== this.previewGeneration) return false;
      this.state.previewLoading = false;
      this.state.error = failure(error as Object, 'Could not preview plugin');
      this.publish();
      return false;
    }
  }

  async setForOrganization(value: boolean): Promise<boolean> {
    if (!this.canShare() || this.request.installId || this.state.busy) return false;
    this.state.forOrganization = value;
    this.publish();
    return this.loadPreview();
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
      this.state.error = failure(error as Object, 'Could not install plugin');
      this.publish();
      return false;
    }
  }

  async setParts(key: string, part: string, on: boolean): Promise<boolean> {
    const install = this.install();
    const preview = this.state.preview;
    const organization = this.organizationScope();
    const next = togglePluginPart(this.details().parts, part, on);
    return this.mutate(key, async (): Promise<void> => {
      if (install !== null) {
        const input: Record<string, Object> = {};
        input['id'] = install.id;
        input['parts'] = next;
        await this.send('capabilities/pluginParts', input);
      } else if (preview !== null && next.length > 0) {
        await this.send('capabilities/install', pluginInstallInput(preview, this.request.source, organization, next));
      } else throw new Error('Could not install plugin');
    });
  }

  async enable(serverId: string): Promise<boolean> {
    if (!this.botId) return false;
    return this.mutate(serverId, async (): Promise<void> => {
      const input: Record<string, Object> = {};
      input['botId'] = this.botId;
      input['serverId'] = serverId;
      await this.send('mcp/assignments/approve', input);
    });
  }

  async setAvailability(allSpaces: boolean, spaceIds: string[]): Promise<boolean> {
    const install = this.install();
    if (install === null || install.organization || !install.manageable) return false;
    return this.mutate('availability', async (): Promise<void> => {
      await this.send('availability/set', availabilitySetInput('install', install.id, allSpaces, spaceIds));
    });
  }

  cancel(): void {
    this.generation += 1;
    this.previewGeneration += 1;
    this.state.loading = false;
    this.state.previewLoading = false;
    this.publish();
  }
}
