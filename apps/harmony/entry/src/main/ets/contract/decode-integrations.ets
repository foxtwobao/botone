// Integration RPC decoders. Every consumed field is checked on device; optional fields retain
// their wire meaning (notably organizationTools: absent, null and an explicit list differ).
import { asRecord } from './decode';
import type { ApprovalRuleView } from './decode-approvals';
import { decodeApprovalRules } from './decode-approvals';
import { decodePluginPreview } from './decode-plugins';
import type { PluginPreviewView } from './decode-plugins';

function text(record: Record<string, Object>, key: string): string {
  const value = record[key];
  return typeof value === 'string' ? value as string : '';
}

function nullableText(record: Record<string, Object>, key: string): string | null {
  const value = record[key];
  return typeof value === 'string' ? value as string : null;
}

function strings(value: Object | undefined): string[] | null {
  if (!Array.isArray(value)) return null;
  const out: string[] = [];
  for (const item of value as Object[]) {
    if (typeof item !== 'string') return null;
    out.push(item as string);
  }
  return out;
}

function numberValue(record: Record<string, Object>, key: string): number | null {
  const value = record[key];
  return typeof value === 'number' ? value as number : null;
}

export interface AvailabilityView {
  allSpaces: boolean;
  spaceIds: string[];
}

function availability(value: Object | undefined): AvailabilityView | null | undefined {
  if (value === undefined) return undefined;
  const record = asRecord(value);
  const ids = strings(record?.['spaceIds']);
  if (record === null || ids === null || typeof record['allSpaces'] !== 'boolean' || ids.length === 0) {
    return null;
  }
  return { allSpaces: record['allSpaces'] as boolean, spaceIds: ids };
}

export interface ConnectionCatalogItemView {
  connectorId: string;
  slug: string;
  name: string;
  description: string;
  logo: string | null;
  connected: boolean;
  noAuth: boolean;
  chatApp: boolean;
}

export function decodeConnectionCatalog(value: Object | undefined): ConnectionCatalogItemView[] | null {
  if (!Array.isArray(value)) return null;
  const out: ConnectionCatalogItemView[] = [];
  for (const item of value as Object[]) {
    const row = asRecord(item);
    const logo = row?.['logo'];
    if (row === null || !text(row, 'connectorId') || !text(row, 'slug') || !text(row, 'name')
      || typeof row['connected'] !== 'boolean' || typeof row['noAuth'] !== 'boolean'
      || (logo !== null && typeof logo !== 'string')) return null;
    const view: ConnectionCatalogItemView = {
      connectorId: text(row, 'connectorId'), slug: text(row, 'slug'), name: text(row, 'name'),
      description: text(row, 'description'), logo: typeof logo === 'string' ? logo as string : null,
      connected: row['connected'] as boolean, noAuth: row['noAuth'] as boolean,
      chatApp: row['chatApp'] === true,
    };
    out.push(view);
  }
  return out;
}

export interface ConnectionView {
  id: string;
  connectorId: string;
  provider: string;
  displayName: string;
  status: string;
  organization: boolean;
  manageable: boolean;
  chatApp: boolean;
}

export function decodeConnections(value: Object | undefined): ConnectionView[] | null {
  if (!Array.isArray(value)) return null;
  const out: ConnectionView[] = [];
  for (const item of value as Object[]) {
    const row = asRecord(item);
    const status = text(row ?? {}, 'status');
    if (row === null || !text(row, 'id') || !text(row, 'connectorId') || !text(row, 'provider')
      || !text(row, 'displayName')
      || (status !== 'pending' && status !== 'connected' && status !== 'revoked' && status !== 'error')) {
      return null;
    }
    const view: ConnectionView = {
      id: text(row, 'id'), connectorId: text(row, 'connectorId'), provider: text(row, 'provider'),
      displayName: text(row, 'displayName'), status: status, organization: row['organization'] === true,
      manageable: row['manageable'] !== false, chatApp: row['chatApp'] === true,
    };
    out.push(view);
  }
  return out;
}

export interface McpServerIntegrationView {
  id: string;
  spaceId: string;
  installId: string;
  slug: string;
  name: string;
  description: string;
  transport: string;
  endpoint: string;
  logo: string;
  command: string;
  hasArgs: boolean;
  envKeys: string[];
  fileKeys: string[];
  headerKeys: string[];
  hasSecret: boolean;
  oauthStatus: string;
  oauthClientId: string;
  oauthAuthorizationServer: string;
  oauthRedirectUri: string;
  accountOfId: string;
  healthStatus: string;
  healthMessage: string;
  healthCode: string;
  toolCount: number;
  enabled: boolean;
  verbatimResults: boolean;
  revision: number;
  availability?: AvailabilityView | null;
  allBots: boolean;
  organization: boolean;
  organizationTools?: string[] | null;
  manageable: boolean;
}

function decodeMcpServer(value: Object | undefined): McpServerIntegrationView | null {
  const row = asRecord(value);
  const health = asRecord(row?.['health']);
  const transport = text(row ?? {}, 'transport');
  const endpoint = row?.['endpoint'];
  const command = row?.['command'];
  const revision = numberValue(row ?? {}, 'revision');
  const envKeys = strings(row?.['envKeys']);
  const fileKeys = strings(row?.['fileKeys']);
  const headerKeys = strings(row?.['headerKeys']);
  const toolCount = health?.['toolCount'];
  const available = availability(row?.['availability']);
  if (row === null || health === null || !text(row, 'id') || !text(row, 'spaceId') || !text(row, 'slug')
    || !text(row, 'name') || (transport !== 'streamable_http' && transport !== 'sse' && transport !== 'stdio')
    || (endpoint !== null && typeof endpoint !== 'string') || (command !== null && typeof command !== 'string')
    || revision === null || revision <= 0 || envKeys === null || fileKeys === null || headerKeys === null
    || typeof row['hasArgs'] !== 'boolean' || typeof row['hasSecret'] !== 'boolean'
    || typeof row['enabled'] !== 'boolean' || typeof health['status'] !== 'string'
    || (toolCount !== null && typeof toolCount !== 'number') || available === null) return null;
  const view: McpServerIntegrationView = {
    id: text(row, 'id'), spaceId: text(row, 'spaceId'), installId: text(row, 'installId'),
    slug: text(row, 'slug'), name: text(row, 'name'), description: text(row, 'description'),
    transport: transport, endpoint: typeof endpoint === 'string' ? endpoint as string : '',
    logo: text(row, 'logo'), command: typeof command === 'string' ? command as string : '',
    hasArgs: row['hasArgs'] as boolean, envKeys: envKeys, fileKeys: fileKeys, headerKeys: headerKeys,
    hasSecret: row['hasSecret'] as boolean, oauthStatus: text(row, 'oauthStatus'),
    oauthClientId: text(row, 'oauthClientId'), oauthAuthorizationServer: text(row, 'oauthAuthorizationServer'),
    oauthRedirectUri: text(row, 'oauthRedirectUri'), accountOfId: text(row, 'accountOfId'),
    healthStatus: text(health, 'status'), healthMessage: text(health, 'message'), healthCode: text(health, 'code'),
    toolCount: typeof toolCount === 'number' ? toolCount as number : -1,
    enabled: row['enabled'] as boolean, verbatimResults: row['verbatimResults'] === true,
    revision: revision, allBots: row['allBots'] === true, organization: row['organization'] === true,
    manageable: row['manageable'] !== false,
  };
  if (available !== undefined) view.availability = available;
  if (row['organizationTools'] !== undefined) {
    if (row['organizationTools'] === null) view.organizationTools = null;
    else {
      const tools = strings(row['organizationTools']);
      if (tools === null) return null;
      view.organizationTools = tools;
    }
  }
  return view;
}

export function decodeIntegrationServers(value: Object | undefined): McpServerIntegrationView[] | null {
  if (!Array.isArray(value)) return null;
  const out: McpServerIntegrationView[] = [];
  for (const item of value as Object[]) {
    const decoded = decodeMcpServer(item);
    if (decoded === null) return null;
    out.push(decoded);
  }
  return out;
}

export interface CapabilityInstallView {
  id: string;
  kind: string;
  name: string;
  source: string;
  organization: boolean;
  manageable: boolean;
  availability?: AvailabilityView | null;
  plugin: PluginPreviewView | null;
  parts: string[] | null;
  savedSkillCount?: number | null;
}

function pluginParts(row: Record<string, Object>): string[] | undefined {
  const config = asRecord(row['config']);
  if (config?.['parts'] === undefined) return undefined;
  const parts = strings(config['parts']);
  if (parts === null || parts.some((part: string): boolean => part !== 'connector' && part !== 'skills')) return undefined;
  return parts;
}

function savedSkillCount(row: Record<string, Object>): number | null {
  const config = asRecord(row['config']);
  const raw = config?.['skills'];
  if (!Array.isArray(raw)) return null;
  for (const item of raw as Object[]) {
    const skill = asRecord(item);
    if (skill === null || typeof skill['name'] !== 'string' || typeof skill['description'] !== 'string') return null;
    const files = skill['files'];
    if (files !== undefined
      && (!Array.isArray(files) || (files as Object[]).some((file: Object): boolean => typeof file !== 'string'))) return null;
  }
  return (raw as Object[]).length;
}

export function decodeCapabilityInstalls(value: Object | undefined): CapabilityInstallView[] | null {
  if (!Array.isArray(value)) return null;
  const out: CapabilityInstallView[] = [];
  for (const item of value as Object[]) {
    const row = asRecord(item);
    const kind = text(row ?? {}, 'kind');
    const available = availability(row?.['availability']);
    const parts = row === null ? null : pluginParts(row);
    const plugin = kind === 'plugin' ? decodePluginPreview(row?.['config']) : null;
    if (row === null || !text(row, 'id') || !text(row, 'name') || !text(row, 'source')
      || (kind !== 'skill' && kind !== 'plugin' && kind !== 'mcp' && kind !== 'api' && kind !== 'graphql'
        && kind !== 'connection') || available === null) return null;
    const view: CapabilityInstallView = {
      id: text(row, 'id'), kind: kind, name: text(row, 'name'), source: text(row, 'source'),
      organization: row['organization'] === true, manageable: row['manageable'] !== false,
      plugin: plugin, parts: parts ?? null,
    };
    view.savedSkillCount = savedSkillCount(row);
    if (available !== undefined) view.availability = available;
    out.push(view);
  }
  return out;
}

export interface McpDeviceFlowView {
  authorizationEndpoint: string;
  tokenEndpoint: string;
  clientId: string;
  scope: string;
}

export interface McpSourcePresetView {
  id: string;
  name: string;
  description: string;
  logo: string;
  site: string;
  url: string;
  defaultUrl: string;
  urlPlaceholder: string;
  connectHint: string;
  signIn: boolean;
  noAuth: boolean;
  featured: boolean;
  credentialHelpUrl: string;
  deviceFlow: McpDeviceFlowView | null;
}

export function decodeSourcePresets(value: Object | undefined): McpSourcePresetView[] | null {
  if (!Array.isArray(value)) return null;
  const out: McpSourcePresetView[] = [];
  for (const item of value as Object[]) {
    const row = asRecord(item);
    const device = asRecord(row?.['deviceFlow']);
    if (row === null || !text(row, 'id') || !text(row, 'name')) return null;
    let deviceFlow: McpDeviceFlowView | null = null;
    if (device !== null) {
      if (!text(device, 'authorizationEndpoint') || !text(device, 'tokenEndpoint') || !text(device, 'clientId')) {
        return null;
      }
      deviceFlow = {
        authorizationEndpoint: text(device, 'authorizationEndpoint'), tokenEndpoint: text(device, 'tokenEndpoint'),
        clientId: text(device, 'clientId'), scope: text(device, 'scope'),
      };
    }
    const view: McpSourcePresetView = {
      id: text(row, 'id'), name: text(row, 'name'), description: text(row, 'description'),
      logo: text(row, 'logo'), site: text(row, 'site'), url: text(row, 'url'), defaultUrl: text(row, 'defaultUrl'),
      urlPlaceholder: text(row, 'urlPlaceholder'), connectHint: text(row, 'connectHint'),
      signIn: row['signIn'] === true, noAuth: row['noAuth'] === true, featured: row['featured'] === true,
      credentialHelpUrl: text(row, 'credentialHelpUrl'), deviceFlow: deviceFlow,
    };
    out.push(view);
  }
  return out;
}

export interface AppPermissionToolView {
  name: string;
  description: string;
  readOnly?: boolean;
  approvalKey: string;
}

export function decodeAppPermissionTools(value: Object | undefined): AppPermissionToolView[] | null {
  if (!Array.isArray(value)) return null;
  const out: AppPermissionToolView[] = [];
  for (const item of value as Object[]) {
    const row = asRecord(item);
    if (row === null || !text(row, 'name') || typeof row['description'] !== 'string') return null;
    const view: AppPermissionToolView = {
      name: text(row, 'name'), description: text(row, 'description'), approvalKey: text(row, 'approvalKey'),
    };
    if (typeof row['readOnly'] === 'boolean') view.readOnly = row['readOnly'] as boolean;
    out.push(view);
  }
  return out;
}

export interface ApprovalEffectiveView {
  mode: string;
  rules: ApprovalRuleView[];
  target: Record<string, Object>;
}

export function decodeApprovalEffective(value: Object | undefined): ApprovalEffectiveView | null {
  const row = asRecord(value);
  const target = asRecord(row?.['target']);
  const rules = decodeApprovalRules(row?.['rules'] ?? null);
  const mode = text(row ?? {}, 'mode');
  if (row === null || target === null || rules === null
    || (mode !== 'never' && mode !== 'auto' && mode !== 'ask')) return null;
  return { mode: mode, rules: rules, target: target };
}

export interface OrganizationView {
  id: string;
  name: string;
  defaultSpaceId: string;
  spaceIds: string[];
  role: string;
  memberCount: number;
  canManage: boolean;
}

export function decodeActiveOrganizationId(value: Object | undefined): string {
  return text(asRecord(value) ?? {}, 'activeOrganizationId');
}

export function decodeOrganizations(value: Object | undefined): OrganizationView[] | null {
  const root = asRecord(value);
  const raw = root?.['organizations'];
  if (!Array.isArray(raw)) return null;
  const out: OrganizationView[] = [];
  for (const item of raw as Object[]) {
    const row = asRecord(item);
    const spaceIds = strings(row?.['spaceIds']);
    const count = numberValue(row ?? {}, 'memberCount');
    if (row === null || spaceIds === null || count === null || !text(row, 'id') || !text(row, 'name')
      || !text(row, 'defaultSpaceId') || !text(row, 'role') || typeof row['canManage'] !== 'boolean') return null;
    out.push({
      id: text(row, 'id'), name: text(row, 'name'), defaultSpaceId: text(row, 'defaultSpaceId'),
      spaceIds: spaceIds, role: text(row, 'role'), memberCount: count, canManage: row['canManage'] as boolean,
    });
  }
  return out;
}

export interface NamedChoiceView {
  id: string;
  name: string;
  archived: boolean;
}

export function decodeBotChoices(value: Object | undefined): NamedChoiceView[] | null {
  if (!Array.isArray(value)) return null;
  const out: NamedChoiceView[] = [];
  for (const item of value as Object[]) {
    const row = asRecord(item);
    if (row === null || !text(row, 'id') || !text(row, 'name')) return null;
    out.push({ id: text(row, 'id'), name: text(row, 'name'), archived: typeof row['archivedAt'] === 'string' });
  }
  return out;
}

export function decodeSpaceChoices(value: Object | undefined): NamedChoiceView[] | null {
  const root = asRecord(value);
  const raw = root?.['spaces'];
  if (!Array.isArray(raw)) return null;
  const out: NamedChoiceView[] = [];
  for (const item of raw as Object[]) {
    const row = asRecord(item);
    if (row === null || !text(row, 'id') || !text(row, 'name')) return null;
    out.push({ id: text(row, 'id'), name: text(row, 'name'), archived: row['paused'] === true });
  }
  return out;
}

export interface PluginEntryView {
  id: string;
  name: string;
  displayName: string;
  description: string;
  keywords: string[];
  category: string;
  logo: string;
  homepage: string;
  domains: string[];
  registry: string;
  source: string;
  installedSource: string;
  hasConnector: boolean;
  skillCount: number;
  featured: boolean;
}

export interface MarketplaceCatalogView {
  entries: PluginEntryView[];
  unavailableRegistries: string[];
}

export function decodeMarketplaceCatalog(value: Object | undefined): MarketplaceCatalogView | null {
  const root = asRecord(value);
  const raw = root?.['entries'];
  const unavailable = strings(root?.['unavailableRegistries']);
  if (!Array.isArray(raw) || unavailable === null) return null;
  const entries: PluginEntryView[] = [];
  for (const item of raw as Object[]) {
    const row = asRecord(item);
    const keywords = strings(row?.['keywords']);
    const domains = strings(row?.['domains']);
    const skillCount = numberValue(row ?? {}, 'skillCount');
    if (row === null || keywords === null || domains === null || skillCount === null || skillCount < 0
      || !Number.isInteger(skillCount) || !text(row, 'id') || !text(row, 'name') || !text(row, 'displayName')
      || typeof row['description'] !== 'string' || !text(row, 'source') || !text(row, 'installedSource')
      || !text(row, 'registry') || typeof row['hasConnector'] !== 'boolean'
      || (row['category'] !== null && typeof row['category'] !== 'string')
      || (row['logo'] !== null && typeof row['logo'] !== 'string')
      || (row['homepage'] !== null && typeof row['homepage'] !== 'string')
      || (row['featured'] !== undefined && typeof row['featured'] !== 'boolean')) return null;
    entries.push({
      id: text(row, 'id'), name: text(row, 'name'), displayName: text(row, 'displayName'),
      description: text(row, 'description'), keywords: keywords, category: nullableText(row, 'category') ?? '',
      logo: nullableText(row, 'logo') ?? '', homepage: nullableText(row, 'homepage') ?? '', domains: domains,
      registry: text(row, 'registry'), source: text(row, 'source'), installedSource: text(row, 'installedSource'),
      hasConnector: row['hasConnector'] as boolean, skillCount: skillCount, featured: row['featured'] !== false,
    });
  }
  return { entries: entries, unavailableRegistries: unavailable };
}

export interface SpaceServerAvailabilityView {
  id: string;
  name: string;
  availability: AvailabilityView;
}

export interface McpSpaceAccessView {
  spaces: NamedChoiceView[];
  servers: SpaceServerAvailabilityView[];
}

export function decodeMcpSpaceAccess(value: Object | undefined): McpSpaceAccessView | null {
  const root = asRecord(value);
  const rawSpaces = root?.['spaces'];
  const rawServers = root?.['servers'];
  if (!Array.isArray(rawSpaces) || !Array.isArray(rawServers)) return null;
  const spaces: NamedChoiceView[] = [];
  for (const item of rawSpaces as Object[]) {
    const row = asRecord(item);
    if (row === null || !text(row, 'id') || !text(row, 'name')) return null;
    spaces.push({ id: text(row, 'id'), name: text(row, 'name'), archived: false });
  }
  const servers: SpaceServerAvailabilityView[] = [];
  for (const item of rawServers as Object[]) {
    const row = asRecord(item);
    const available = availability(row?.['availability']);
    if (row === null || !text(row, 'id') || !text(row, 'name') || available === null || available === undefined) return null;
    servers.push({ id: text(row, 'id'), name: text(row, 'name'), availability: available });
  }
  return { spaces: spaces, servers: servers };
}

export interface CatalogSurfaceView {
  kind: string;
  source: string;
  authType: string;
  headerName: string;
}

export interface CatalogSearchResultView {
  domain: string;
  name: string;
  surfaces: CatalogSurfaceView[];
}

export function decodeCatalogSearch(value: Object | undefined): CatalogSearchResultView[] | null {
  const root = asRecord(value);
  const raw = root?.['results'];
  if (!Array.isArray(raw)) return null;
  const out: CatalogSearchResultView[] = [];
  for (const item of raw as Object[]) {
    const row = asRecord(item);
    const rawSurfaces = row?.['surfaces'];
    if (row === null || !text(row, 'domain') || !text(row, 'name') || !Array.isArray(rawSurfaces)) return null;
    const surfaces: CatalogSurfaceView[] = [];
    for (const rawSurface of rawSurfaces as Object[]) {
      const surface = asRecord(rawSurface);
      const auth = asRecord(surface?.['auth']);
      if (surface === null || !text(surface, 'kind')) return null;
      surfaces.push({
        kind: text(surface, 'kind'), source: text(surface, 'source'), authType: text(auth ?? {}, 'type'),
        headerName: text(auth ?? {}, 'headerName'),
      });
    }
    out.push({ domain: text(row, 'domain'), name: text(row, 'name'), surfaces: surfaces });
  }
  return out;
}
