// Native ports of the plugin browse/install rules shared by Expo. Route values always come from
// the marketplace entry or saved install; no source is inferred from a display name.
import type {
  CapabilityInstallView,
  ConnectionCatalogItemView,
  McpServerIntegrationView,
  OrganizationView,
  PluginEntryView,
} from '../../../contract/decode-integrations';
import type { PluginPreviewView } from '../../../contract/decode-plugins';
import { catalogItemKey, matchesWordPrefixes } from '../catalog/catalog-rules';
import { mcpServerConnection, mcpServerNeedsSignIn } from '../mcp/mcp-rules';

export const OTHER_PLUGINS: string = 'other';
export const PLUGIN_PAGE_SIZE: number = 20;
const CATEGORY_ORDER: string[] = ['productivity', 'communication', 'sales', 'marketing', 'finance', 'people',
  'design', 'code', 'data', 'ops'];

export interface PluginOpenParams {
  source: string;
  installedSource: string;
  installId: string;
  organization: boolean;
  name: string;
  description: string;
  logo: string;
  site: string;
  managedConnectorId: string;
  managedSlug: string;
  skillsOnly: boolean;
}

function emptyParams(source: string, installedSource: string, name: string): PluginOpenParams {
  return {
    source: source, installedSource: installedSource, installId: '', organization: false, name: name,
    description: '', logo: '', site: '', managedConnectorId: '', managedSlug: '', skillsOnly: false,
  };
}

export function pluginSite(entry: PluginEntryView): string {
  const first = entry.domains[0] ?? '';
  const domain = first.replace(/^https?:\/\//, '').split('/')[0];
  if (domain) return `https://${domain}`;
  if (!entry.homepage) return '';
  const match = /^(https?:\/\/[^/]+)/i.exec(entry.homepage);
  if (match === null) return '';
  const origin = match[1];
  const host = origin.replace(/^https?:\/\//i, '').split(':')[0].replace(/\.$/, '');
  return host === 'github.com' || host.endsWith('.github.com') ? '' : origin;
}

export function pluginEntryParams(entry: PluginEntryView): PluginOpenParams {
  const params = emptyParams(entry.source, entry.installedSource, entry.displayName);
  params.description = entry.description;
  params.logo = entry.logo;
  params.site = pluginSite(entry);
  return params;
}

export function gitImportParams(url: string): PluginOpenParams {
  const source = url.trim().replace(/\/$/, '');
  return emptyParams(source, source, source.split('/').pop() || source);
}

export function managedPluginParams(entry: PluginEntryView, item: ConnectionCatalogItemView): PluginOpenParams {
  const params = pluginEntryParams(entry);
  params.name = item.name;
  params.logo = item.logo ?? '';
  params.managedConnectorId = item.connectorId;
  params.managedSlug = item.slug;
  return params;
}

export function installedPluginParams(install: CapabilityInstallView, entries: PluginEntryView[]): PluginOpenParams {
  const entry = entries.find((row: PluginEntryView): boolean => row.installedSource === install.source);
  const params = emptyParams(entry?.source ?? install.source, install.source, entry?.displayName ?? install.name);
  params.description = entry?.description ?? '';
  params.logo = entry?.logo ?? '';
  params.site = entry !== undefined ? pluginSite(entry) : '';
  params.installId = install.id;
  params.organization = install.organization;
  return params;
}

export function sourceHref(source: string, sha: string): string {
  const parts = source.split('#');
  const repo = parts[0];
  const subdir = parts.length > 1 ? parts[1] : '';
  if (!/^https?:\/\//i.test(repo)) return '';
  return subdir ? `${repo}/tree/${sha || 'HEAD'}/${subdir}` : repo;
}

function brandKey(value: string): string {
  return value.normalize('NFC').toLowerCase().replace(/ς/g, 'σ').replace(/[^\p{L}\p{M}\p{N}]/gu, '');
}

function managedAppFor(entry: PluginEntryView, catalog: ConnectionCatalogItemView[]): ConnectionCatalogItemView | null {
  const keys = new Set<string>();
  const display = brandKey(entry.displayName);
  const name = brandKey(entry.name);
  if (display) keys.add(display);
  if (name) keys.add(name);
  return catalog.find((item: ConnectionCatalogItemView): boolean => keys.has(brandKey(item.name))
    || keys.has(brandKey(item.slug))) ?? null;
}

export interface PluginBrowseView {
  plugins: PluginEntryView[];
  pluginForApp: Map<string, PluginEntryView>;
}

export function browsablePlugins(entries: PluginEntryView[], catalog: ConnectionCatalogItemView[]): PluginBrowseView {
  const pluginForApp = new Map<string, PluginEntryView>();
  const plugins: PluginEntryView[] = [];
  for (const entry of entries) {
    const app = managedAppFor(entry, catalog);
    if (app !== null) {
      const key = catalogItemKey(app);
      if (entry.skillCount > 0 && !pluginForApp.has(key)) pluginForApp.set(key, entry);
    } else if (entry.hasConnector) plugins.push(entry);
  }
  return { plugins: plugins, pluginForApp: pluginForApp };
}

export function pluginCatalogCategories(entries: PluginEntryView[]): string[] {
  return CATEGORY_ORDER.filter((category: string): boolean => entries
    .some((entry: PluginEntryView): boolean => entry.category === category));
}

function pluginSearchText(entry: PluginEntryView, categoryLabel: string): string {
  return [entry.name, entry.displayName, entry.description, entry.category, categoryLabel,
    ...entry.keywords, ...entry.domains].join(' ');
}

export function filterPlugins(entries: PluginEntryView[], query: string, category: string,
  label: (category: string) => string): PluginEntryView[] {
  return entries.filter((entry: PluginEntryView): boolean => {
    const selected = category === OTHER_PLUGINS ? '' : category;
    return (!category || entry.category === selected)
      && matchesWordPrefixes(pluginSearchText(entry, entry.category ? label(entry.category) : ''), query);
  });
}

export function installedPluginParts(install: CapabilityInstallView): string[] {
  return install.parts ?? ['connector', 'skills'];
}

export function pluginSkillCount(install: CapabilityInstallView): number | null {
  if (install.kind !== 'plugin') return 0;
  const parts = install.parts;
  if (parts !== null && !parts.includes('skills')) return 0;
  if (typeof install.savedSkillCount === 'number') return install.savedSkillCount;
  if (install.plugin) return install.plugin.skills.length;
  return parts !== null ? null : 0;
}

export function selectPluginInstall(installs: CapabilityInstallView[], sources: string[], installId: string,
  organization: boolean): CapabilityInstallView | null {
  const exact = installId ? installs.find((install: CapabilityInstallView): boolean => install.kind === 'plugin'
    && install.id === installId) : undefined;
  return exact ?? installs.find((install: CapabilityInstallView): boolean => install.kind === 'plugin'
    && sources.includes(install.source) && install.organization === organization) ?? null;
}

export function activePluginOrganization(organizations: OrganizationView[], activeId: string,
  spaceId: string): OrganizationView | null {
  return organizations.find((org: OrganizationView): boolean => org.spaceIds.includes(spaceId))
    ?? organizations.find((org: OrganizationView): boolean => org.id === activeId) ?? null;
}

export function canSharePlugin(organization: OrganizationView | null): boolean {
  return organization !== null && organization.role !== 'member';
}

export function pluginOrganizationName(organization: OrganizationView | null): string {
  return organization !== null && organization.memberCount > 1 && organization.role !== 'member'
    ? organization.name : '';
}

export function pluginInstallScope(selectedOrganization: boolean, canShare: boolean,
  forOrganization: boolean): boolean {
  return selectedOrganization || (canShare && forOrganization);
}

export function pluginInstallIsReadOnly(install: CapabilityInstallView | null, organization: boolean,
  canShare: boolean): boolean {
  return install?.manageable === false || (organization && !canShare);
}

export interface PluginDetailsView {
  parts: string[];
  detail: PluginPreviewView | null;
  servers: McpServerIntegrationView[];
}

export function pluginInstallDetails(install: CapabilityInstallView | null, preview: PluginPreviewView | null,
  allServers: McpServerIntegrationView[]): PluginDetailsView {
  const parts = install !== null ? installedPluginParts(install) : [];
  return {
    parts: parts,
    detail: install?.plugin ?? preview,
    servers: install !== null && parts.includes('connector')
      ? allServers.filter((server: McpServerIntegrationView): boolean => server.installId === install.id) : [],
  };
}

export function togglePluginPart(parts: string[], part: string, on: boolean): string[] {
  const remaining = parts.filter((value: string): boolean => value !== part);
  return on ? [...remaining, part] : remaining;
}

export function pluginInstallInput(preview: PluginPreviewView, source: string, organization: boolean,
  parts: string[]): Record<string, Object> {
  const input: Record<string, Object> = {};
  input['kind'] = 'plugin';
  input['name'] = preview.name;
  input['source'] = preview.pinnedSource || source;
  input['pluginDigest'] = preview.digest;
  if (organization) input['organization'] = true;
  const config: Record<string, Object> = {};
  input['config'] = config;
  input['pluginParts'] = parts;
  return input;
}

export interface PluginServerSetupView {
  state: string;
  needsClient: boolean;
  showSetup: boolean;
  showSignIn: boolean;
  authorizationServer: string;
}

export function pluginServerSetup(server: McpServerIntegrationView, preview: PluginPreviewView | null,
  editingOAuthId: string, noAuth: string[]): PluginServerSetupView {
  const state = mcpServerConnection(server);
  const needsClient = state === 'needs_client';
  const previewServer = preview?.mcpServers.find((entry): boolean => entry.endpoint === server.endpoint);
  return {
    state: state,
    needsClient: needsClient,
    showSetup: server.manageable && (needsClient || editingOAuthId === server.id),
    showSignIn: server.manageable && !needsClient && !noAuth.includes(server.id) && mcpServerNeedsSignIn(server),
    authorizationServer: server.oauthAuthorizationServer || previewServer?.oauthAuthorizationServer || '',
  };
}
