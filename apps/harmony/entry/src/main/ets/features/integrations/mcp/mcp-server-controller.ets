// MCP server detail reads and revision-pinned configuration, account, access and tool mutations.
import type { IntegrationSend } from '../catalog/integration-transport';
import {
  decodeAppPermissionTools,
  decodeBotChoices,
  decodeIntegrationServers,
  decodeMcpSpaceAccess,
} from '../../../contract/decode-integrations';
import type {
  AppPermissionToolView,
  McpServerIntegrationView,
  McpSpaceAccessView,
  NamedChoiceView,
} from '../../../contract/decode-integrations';
import { remoteMcpServerChanged, remoteMcpServerUpdate, sameMcpServerAccess } from './mcp-rules';
import type { McpAccessDraft, McpServerDraft, McpToolDraft } from './mcp-rules';
import { mcpOrganizationToolsInput, mcpServerAccountInput } from './mcp-rules';
import { availabilitySetInput } from '../sources/source-form-rules';

export interface McpAssignmentView {
  botId: string;
  serverId: string;
}

export interface McpDetailState {
  loading: boolean;
  loaded: boolean;
  toolsLoading: boolean;
  busy: string;
  error: string;
  servers: McpServerIntegrationView[];
  bots: NamedChoiceView[];
  assignments: McpAssignmentView[];
  spaceAccess: McpSpaceAccessView | null;
  tools: AppPermissionToolView[];
}

function asRecord(value: Object | undefined): Record<string, Object> | null {
  return value !== undefined && value !== null && typeof value === 'object' && !Array.isArray(value)
    ? value as Record<string, Object> : null;
}

function decodeAssignments(value: Object | undefined): McpAssignmentView[] | null {
  if (!Array.isArray(value)) return null;
  const out: McpAssignmentView[] = [];
  for (const item of value as Object[]) {
    const row = asRecord(item);
    if (row === null || typeof row['botId'] !== 'string' || typeof row['serverId'] !== 'string') return null;
    out.push({ botId: row['botId'] as string, serverId: row['serverId'] as string });
  }
  return out;
}

export function mcpServerOAuthBeginInput(server: McpServerIntegrationView): Record<string, Object> {
  const input: Record<string, Object> = {};
  input['serverId'] = server.id;
  input['client'] = 'mobile';
  if (server.endpoint) input['expectedEndpoint'] = server.endpoint;
  return input;
}

export class McpServerController {
  private send: IntegrationSend;
  private generation: number = 0;
  private listeners: Set<() => void> = new Set<() => void>();
  private state: McpDetailState = {
    loading: false, loaded: false, toolsLoading: false, busy: '', error: '', servers: [], bots: [], assignments: [],
    spaceAccess: null, tools: [],
  };

  constructor(send: IntegrationSend) {
    this.send = send;
  }

  snapshot(): McpDetailState {
    return this.state;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  private publish(): void {
    for (const listener of this.listeners) listener();
  }

  server(id: string): McpServerIntegrationView | null {
    return this.state.servers.find((server: McpServerIntegrationView): boolean => server.id === id) ?? null;
  }

  accounts(id: string): McpServerIntegrationView[] {
    return this.state.servers.filter((server: McpServerIntegrationView): boolean => server.accountOfId === id);
  }

  savedAccess(id: string): McpAccessDraft {
    const server = this.server(id);
    return {
      allBots: server?.allBots ?? false,
      botIds: this.state.bots.filter((bot: NamedChoiceView): boolean => !bot.archived
        && this.state.assignments.some((row: McpAssignmentView): boolean => row.botId === bot.id && row.serverId === id))
        .map((bot: NamedChoiceView): string => bot.id),
    };
  }

  async load(): Promise<boolean> {
    const generation = ++this.generation;
    this.state.loading = true;
    this.state.error = '';
    this.publish();
    try {
      const values = await Promise.all([
        this.send('mcp/servers/list', {}), this.send('bots/list', {}), this.send('mcp/assignments/all', {}),
      ]);
      const servers = decodeIntegrationServers(values[0]);
      const bots = decodeBotChoices(values[1]);
      const assignments = decodeAssignments(values[2]);
      if (servers === null || bots === null || assignments === null) throw new Error('Could not load MCP servers');
      let spaceAccess: McpSpaceAccessView | null = null;
      try {
        spaceAccess = decodeMcpSpaceAccess(await this.send('mcp/servers/spaceAccess', {}));
      } catch (error) {
        spaceAccess = null;
      }
      if (generation !== this.generation) return false;
      this.state.servers = servers;
      this.state.bots = bots;
      this.state.assignments = assignments;
      this.state.spaceAccess = spaceAccess;
      this.state.loading = false;
      this.state.loaded = true;
      this.publish();
      return true;
    } catch (error) {
      if (generation !== this.generation) return false;
      this.state.loading = false;
      this.state.error = error instanceof Error ? error.message : 'Could not load MCP servers';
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
      this.state.error = error instanceof Error ? error.message : 'Could not save';
      this.publish();
      return false;
    }
  }

  async save(server: McpServerIntegrationView, draft: McpServerDraft, access: McpAccessDraft): Promise<boolean> {
    const configChanged = server.transport !== 'stdio' && remoteMcpServerChanged(server, draft);
    const accessChanged = !sameMcpServerAccess(access, this.savedAccess(server.id));
    if (!configChanged && !accessChanged) return true;
    return this.mutate('save', async (): Promise<void> => {
      const config = configChanged ? remoteMcpServerUpdate(server, draft) : null;
      if (config !== null && accessChanged) {
        const input: Record<string, Object> = {};
        input['id'] = server.id;
        input['config'] = config;
        input['expectedRevision'] = server.revision;
        input['access'] = access;
        await this.send('mcp/servers/save', input);
      } else if (config !== null) {
        const input: Record<string, Object> = {};
        input['id'] = server.id;
        input['config'] = config;
        input['expectedRevision'] = server.revision;
        await this.send('mcp/servers/update', input);
      } else if (accessChanged) {
        const input: Record<string, Object> = {};
        input['id'] = server.id;
        input['allBots'] = access.allBots;
        input['botIds'] = access.botIds;
        await this.send('mcp/servers/agents', input);
      }
    });
  }

  async test(id: string): Promise<boolean> {
    return this.mutate('test', async (): Promise<void> => {
      const input: Record<string, Object> = {};
      input['id'] = id;
      await this.send('mcp/servers/test', input);
    });
  }

  async remove(id: string): Promise<boolean> {
    return this.mutate('remove', async (): Promise<void> => {
      const input: Record<string, Object> = {};
      input['id'] = id;
      await this.send('mcp/servers/remove', input);
    });
  }

  async addAccount(parent: McpServerIntegrationView, draft: McpServerDraft): Promise<McpServerIntegrationView | null> {
    let created: McpServerIntegrationView | null = null;
    const ok = await this.mutate('account', async (): Promise<void> => {
      const rows = decodeIntegrationServers([await this.send('mcp/servers/addAccount', mcpServerAccountInput(parent, draft))]);
      created = rows?.[0] ?? null;
      if (created === null) throw new Error('Could not add account');
    });
    return ok ? created : null;
  }

  async loadTools(id: string): Promise<boolean> {
    this.state.toolsLoading = true;
    this.state.error = '';
    this.publish();
    try {
      const input: Record<string, Object> = {};
      input['id'] = id;
      const tools = decodeAppPermissionTools(await this.send('mcp/servers/tools', input));
      if (tools === null) throw new Error('Could not load permissions');
      this.state.tools = tools;
      this.state.toolsLoading = false;
      this.publish();
      return true;
    } catch (error) {
      this.state.toolsLoading = false;
      this.state.error = error instanceof Error ? error.message : 'Could not load permissions';
      this.publish();
      return false;
    }
  }

  async saveOrganizationTools(server: McpServerIntegrationView, draft: McpToolDraft): Promise<boolean> {
    return this.mutate('tools', async (): Promise<void> => {
      await this.send('mcp/servers/organizationTools', mcpOrganizationToolsInput(server.id, draft));
    });
  }

  async setAvailability(id: string, allSpaces: boolean, spaceIds: string[]): Promise<boolean> {
    return this.mutate('availability', async (): Promise<void> => {
      await this.send('availability/set', availabilitySetInput('mcpServer', id, allSpaces, spaceIds));
    });
  }

  cancel(): void {
    this.generation += 1;
    this.state.loading = false;
    this.state.toolsLoading = false;
    this.publish();
  }
}
