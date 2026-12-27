// Native ports of the connection catalog, source-preset and category helpers shared by Expo.
import type {
  CapabilityInstallView,
  CatalogSearchResultView,
  ConnectionCatalogItemView,
  ConnectionView,
  McpServerIntegrationView,
  McpSourcePresetView,
  PluginEntryView,
} from '../../../contract/decode-integrations';

export const CONNECTION_CATALOG_PAGE_SIZE: number = 60;
export const PUBLIC_MCP_SEARCH_DEBOUNCE_MS: number = 300;
const FEATURED_IDS: string[] = ['gmail', 'google-calendar', 'google-drive', 'slack', 'notion'];
const CATEGORY_ORDER: string[] = ['productivity', 'communication', 'sales', 'marketing', 'finance', 'people',
  'design', 'code', 'data', 'ops'];

function normalized(value: string): string {
  return value.toLowerCase().replace(/[^a-z0-9]+/g, '');
}

function featuredId(value: string): string {
  const key = normalized(value);
  if (key === 'gmail' || key === 'googlemail') return 'gmail';
  if (key === 'googlecalendar' || key === 'gcal') return 'google-calendar';
  if (key === 'googledrive' || key === 'gdrive') return 'google-drive';
  if (key === 'slack' || key === 'slackbot') return 'slack';
  if (key === 'notion' || key === 'notionso') return 'notion';
  return '';
}

export function catalogItemKey(item: ConnectionCatalogItemView): string {
  return `${item.connectorId}:${item.slug}`;
}

export function catalogItemAccounts(connections: ConnectionView[],
  item: ConnectionCatalogItemView): ConnectionView[] {
  return connections.filter((row: ConnectionView): boolean => row.connectorId === item.connectorId
    && row.provider.toLowerCase() === item.slug.toLowerCase()
    && (row.status === 'connected' || row.status === 'pending' || (row.organization && row.status === 'error')));
}

export function catalogWithOrganizationConnections(catalog: ConnectionCatalogItemView[],
  connections: ConnectionView[]): ConnectionCatalogItemView[] {
  const known = new Set<string>();
  for (const item of catalog) known.add(catalogItemKey(item).toLowerCase());
  const out: ConnectionCatalogItemView[] = [...catalog];
  for (const row of connections) {
    if (!row.organization || row.status === 'revoked') continue;
    const item: ConnectionCatalogItemView = {
      connectorId: row.connectorId, slug: row.provider, name: row.displayName, description: '', logo: null,
      connected: false, noAuth: false, chatApp: row.chatApp,
    };
    const key = catalogItemKey(item).toLowerCase();
    if (known.has(key)) continue;
    known.add(key);
    out.push(item);
  }
  return out;
}

export function isCatalogItemConnected(connections: ConnectionView[], item: ConnectionCatalogItemView): boolean {
  return item.connected || catalogItemAccounts(connections, item)
    .some((row: ConnectionView): boolean => row.organization || row.status === 'connected');
}

function sliceWellFormed(value: string, limit: number): string {
  if (value.length <= limit) return value;
  let end = limit;
  const last = value.charCodeAt(end - 1);
  if (last >= 0xD800 && last <= 0xDBFF) end -= 1;
  return value.slice(0, end);
}

export function connectionLabelFrom(name: string, fallback: string, suffix: string = ''): string {
  const base = name.trim() || fallback.trim();
  const room = 80 - suffix.length;
  return sliceWellFormed(base, room).trimEnd() + suffix;
}

export function nextCatalogAccountLabel(connections: ConnectionView[], item: ConnectionCatalogItemView): string {
  const accounts = catalogItemAccounts(connections, item).filter((row: ConnectionView): boolean => !row.organization);
  const names = new Set<string>();
  for (const row of accounts) names.add(row.displayName);
  let number = accounts.filter((row: ConnectionView): boolean => row.status === 'connected').length + 1;
  let label = connectionLabelFrom(item.name, item.slug, number === 1 ? '' : ` ${number}`);
  while (names.has(label)) {
    number += 1;
    label = connectionLabelFrom(item.name, item.slug, number === 1 ? '' : ` ${number}`);
  }
  return label;
}

function isFeatured(item: ConnectionCatalogItemView): boolean {
  return FEATURED_IDS.includes(featuredId(item.slug)) || FEATURED_IDS.includes(featuredId(item.name));
}

export function filterConnectionCatalogItems(catalog: ConnectionCatalogItemView[],
  query: string): ConnectionCatalogItemView[] {
  const needle = query.trim().toLowerCase();
  if (!needle) return catalog.filter((item: ConnectionCatalogItemView): boolean => !isFeatured(item));
  return catalog.filter((item: ConnectionCatalogItemView): boolean => item.name.toLowerCase().includes(needle)
    || item.slug.toLowerCase().includes(needle) || item.connectorId.toLowerCase().includes(needle));
}

export interface FeaturedCatalogTile {
  id: string;
  label: string;
  item: ConnectionCatalogItemView | null;
  missing: boolean;
}

export function buildFeaturedConnectorTiles(catalog: ConnectionCatalogItemView[]): FeaturedCatalogTile[] {
  const labels: Record<string, string> = {};
  labels['gmail'] = 'Gmail';
  labels['google-calendar'] = 'Google Calendar';
  labels['google-drive'] = 'Google Drive';
  labels['slack'] = 'Slack';
  labels['notion'] = 'Notion';
  return FEATURED_IDS.map((id: string): FeaturedCatalogTile => {
    const item = catalog.find((candidate: ConnectionCatalogItemView): boolean => featuredId(candidate.slug) === id
      || featuredId(candidate.name) === id) ?? null;
    return { id: id, label: labels[id] ?? id, item: item, missing: catalog.length > 0 && item === null };
  });
}

export function presetsOutsideCatalog(presets: McpSourcePresetView[],
  catalog: ConnectionCatalogItemView[]): McpSourcePresetView[] {
  const offered = new Set<string>();
  for (const item of catalog) offered.add(normalized(item.slug));
  return presets.filter((preset: McpSourcePresetView): boolean => !offered.has(normalized(preset.id))
    && !offered.has(normalized(preset.name)));
}

export function addMenuPresets(presets: McpSourcePresetView[]): McpSourcePresetView[] {
  return presets.filter((preset: McpSourcePresetView): boolean => !preset.url);
}

export function presetAuth(preset: McpSourcePresetView | null): string {
  if (preset === null) return 'none';
  return preset.signIn ? 'oauth' : preset.noAuth ? 'none' : 'bearer';
}

export function browseMcpPresets(presets: McpSourcePresetView[], query: string,
  catalogEmpty: boolean): McpSourcePresetView[] {
  const term = query.trim().toLowerCase();
  return presets.filter((preset: McpSourcePresetView): boolean => term
    ? preset.name.toLowerCase().includes(term) : catalogEmpty || preset.featured);
}

export function addedMcpEndpoints(sources: CapabilityInstallView[], servers: McpServerIntegrationView[]): Set<string> {
  const out = new Set<string>();
  for (const source of sources) if (source.kind === 'mcp') out.add(source.source);
  for (const server of servers) if (server.endpoint) out.add(server.endpoint);
  return out;
}

function searchWords(value: string): string[] {
  return value.normalize('NFC').toLowerCase().split(/[^\p{L}\p{N}]+/u)
    .filter((word: string): boolean => word.length > 0);
}

export function matchesWordPrefixes(text: string, query: string): boolean {
  const wanted = searchWords(query);
  const words = searchWords(text);
  const compact = words.join('');
  return wanted.every((term: string): boolean => compact.startsWith(term)
    || words.some((word: string): boolean => word.startsWith(term)));
}

export interface PublicCatalogQuery {
  query: string;
  eligible: boolean;
  requested: boolean;
}

export function publicMcpCatalogQuery(value: string, requestedQuery: string): PublicCatalogQuery {
  const query = value.trim();
  const eligible = query.length >= 2 && query.length <= 253;
  return { query: query, eligible: eligible, requested: eligible && requestedQuery === query };
}

export interface CatalogMcpServerView {
  name: string;
  source: string;
  authType: string;
  headerName: string;
}

export function catalogMcpServers(results: CatalogSearchResultView[], excludedNames: string[]): CatalogMcpServerView[] {
  const excluded = new Set<string>();
  for (const name of excludedNames) excluded.add(name.toLowerCase());
  const servers = new Map<string, CatalogMcpServerView>();
  for (const result of results) {
    if (excluded.has(result.name.toLowerCase())) continue;
    for (const surface of result.surfaces) {
      if (surface.kind !== 'mcp' || !surface.source.startsWith('https://') || servers.has(surface.source)) continue;
      if (surface.authType === 'header' && !surface.headerName) continue;
      const server: CatalogMcpServerView = {
        name: result.name, source: surface.source, authType: surface.authType, headerName: surface.headerName,
      };
      servers.set(surface.source, server);
    }
  }
  return Array.from(servers.values());
}

function brandKey(value: string): string {
  return value.normalize('NFC').toLowerCase().replace(/ς/g, 'σ').replace(/[^\p{L}\p{M}\p{N}]/gu, '');
}

export interface PluginBrandView {
  item: ConnectionCatalogItemView;
  entry: PluginEntryView;
}

export function pluginBrands(catalog: ConnectionCatalogItemView[], entries: PluginEntryView[]): PluginBrandView[] {
  const out: PluginBrandView[] = [];
  for (const item of catalog) {
    const keys = new Set<string>();
    keys.add(brandKey(item.name));
    keys.add(brandKey(item.slug));
    const entry = entries.find((candidate: PluginEntryView): boolean => candidate.skillCount > 0
      && (keys.has(brandKey(candidate.name)) || keys.has(brandKey(candidate.displayName))));
    if (entry !== undefined) out.push({ item: item, entry: entry });
  }
  return out;
}

export function pluginCategories(brands: PluginBrandView[]): string[] {
  return CATEGORY_ORDER.filter((category: string): boolean => brands
    .some((brand: PluginBrandView): boolean => brand.entry.category === category));
}

export function filterPluginBrands(brands: PluginBrandView[], query: string, category: string,
  categoryLabel: string): PluginBrandView[] {
  if (!category) return [];
  return brands.filter((brand: PluginBrandView): boolean => brand.entry.category === category
    && (matchesWordPrefixes(brand.item.name, query)
      || matchesWordPrefixes(`${brand.entry.name} ${brand.entry.displayName} ${brand.entry.description} ${brand.entry.keywords.join(' ')} ${categoryLabel}`, query)));
}
