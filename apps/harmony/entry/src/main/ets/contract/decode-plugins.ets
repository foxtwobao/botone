// Plugin preview and skills.sh wire decoders. These records decide what is installed, so every
// consumed field is validated rather than falling back to an empty plugin.
import { asRecord } from './decode';

function text(record: Record<string, Object>, key: string): string {
  const value = record[key];
  return typeof value === 'string' ? value as string : '';
}

function nullableText(record: Record<string, Object>, key: string): string | null {
  const value = record[key];
  return typeof value === 'string' ? value as string : null;
}

function validNullableText(record: Record<string, Object>, key: string): boolean {
  const value = record[key];
  return value === null || typeof value === 'string';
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

export interface PluginSkillView {
  name: string;
  description: string;
  files: string[];
}

export interface PluginMcpServerView {
  name: string;
  transport: string;
  endpoint: string;
  staticHeaderKeys: string[];
  oauthClientRequired: boolean;
  oauthAuthorizationServer: string;
}

export interface PluginSkippedView {
  kind: string;
  name: string;
  reason: string;
}

export interface PluginPreviewView {
  format: string;
  name: string;
  version: string;
  description: string;
  author: string;
  homepage: string;
  repository: string;
  license: string;
  keywords: string[];
  resolvedSha: string;
  pinnedSource: string;
  installedSource: string;
  digest: string;
  skills: PluginSkillView[];
  mcpServers: PluginMcpServerView[];
  skipped: PluginSkippedView[];
  builtinNames: string[];
}

function decodeSkills(value: Object | undefined): PluginSkillView[] | null {
  if (!Array.isArray(value)) return null;
  const out: PluginSkillView[] = [];
  for (const item of value as Object[]) {
    const row = asRecord(item);
    if (row === null || !text(row, 'name') || typeof row['description'] !== 'string') return null;
    const files = row['files'] === undefined ? [] : strings(row['files']);
    if (files === null) return null;
    out.push({ name: text(row, 'name'), description: text(row, 'description'), files: files });
  }
  return out;
}

function decodeServers(value: Object | undefined): PluginMcpServerView[] | null {
  if (!Array.isArray(value)) return null;
  const out: PluginMcpServerView[] = [];
  for (const item of value as Object[]) {
    const row = asRecord(item);
    const transport = text(row ?? {}, 'transport');
    const headers = strings(row?.['staticHeaderKeys']);
    const authorization = row?.['oauthAuthorizationServer'];
    if (row === null || !text(row, 'name') || !text(row, 'endpoint') || headers === null
      || (transport !== 'streamable_http' && transport !== 'sse')
      || (row['oauthClientRequired'] !== undefined && typeof row['oauthClientRequired'] !== 'boolean')
      || (authorization !== undefined && authorization !== null && typeof authorization !== 'string')) return null;
    out.push({
      name: text(row, 'name'), transport: transport, endpoint: text(row, 'endpoint'), staticHeaderKeys: headers,
      oauthClientRequired: row['oauthClientRequired'] === true,
      oauthAuthorizationServer: typeof authorization === 'string' ? authorization as string : '',
    });
  }
  return out;
}

function decodeSkipped(value: Object | undefined): PluginSkippedView[] | null {
  if (!Array.isArray(value)) return null;
  const out: PluginSkippedView[] = [];
  for (const item of value as Object[]) {
    const row = asRecord(item);
    const kind = text(row ?? {}, 'kind');
    if (row === null || !text(row, 'name') || typeof row['reason'] !== 'string'
      || (kind !== 'mcp_stdio' && kind !== 'mcp_invalid' && kind !== 'skill_invalid' && kind !== 'editor_only'
        && kind !== 'unsupported_transport' && kind !== 'unsupported_field')) return null;
    out.push({ kind: kind, name: text(row, 'name'), reason: text(row, 'reason') });
  }
  return out;
}

export function decodePluginPreview(value: Object | undefined): PluginPreviewView | null {
  const row = asRecord(value);
  const format = text(row ?? {}, 'format');
  const resolvedSha = text(row ?? {}, 'resolvedSha');
  const digest = text(row ?? {}, 'digest');
  const skills = decodeSkills(row?.['skills']);
  const servers = decodeServers(row?.['mcpServers']);
  const skipped = decodeSkipped(row?.['skipped']);
  const keywords = strings(row?.['keywords']);
  const builtinNames = row?.['builtinNames'] === undefined ? [] : strings(row?.['builtinNames']);
  if (row === null || !text(row, 'name') || (format !== 'agent-plugins' && format !== 'cursor' && format !== 'grok')
    || typeof row['description'] !== 'string' || !validNullableText(row, 'version') || !validNullableText(row, 'author')
    || !validNullableText(row, 'homepage') || !validNullableText(row, 'repository') || !validNullableText(row, 'license')
    || (row['pinnedSource'] !== undefined && typeof row['pinnedSource'] !== 'string')
    || (row['installedSource'] !== undefined && typeof row['installedSource'] !== 'string')
    || !/^[a-f0-9]{40}$/.test(resolvedSha) || !/^sha256:[a-f0-9]{64}$/.test(digest)
    || skills === null || servers === null || skipped === null || keywords === null || builtinNames === null) return null;
  return {
    format: format, name: text(row, 'name'), version: nullableText(row, 'version') ?? '',
    description: text(row, 'description'), author: nullableText(row, 'author') ?? '',
    homepage: nullableText(row, 'homepage') ?? '', repository: nullableText(row, 'repository') ?? '',
    license: nullableText(row, 'license') ?? '', keywords: keywords, resolvedSha: resolvedSha,
    pinnedSource: text(row, 'pinnedSource'), installedSource: text(row, 'installedSource'), digest: digest,
    skills: skills, mcpServers: servers, skipped: skipped, builtinNames: builtinNames,
  };
}

export interface SkillDirectoryEntryView {
  id: string;
  name: string;
  source: string;
  repository: string;
  installs: number;
}

export function decodeSkillDirectory(value: Object | undefined): SkillDirectoryEntryView[] | null {
  const root = asRecord(value);
  const raw = root?.['results'];
  if (!Array.isArray(raw)) return null;
  const out: SkillDirectoryEntryView[] = [];
  for (const item of raw as Object[]) {
    const row = asRecord(item);
    const installs = row?.['installs'];
    if (row === null || !text(row, 'id') || !text(row, 'name') || !text(row, 'source')
      || !text(row, 'repository') || typeof installs !== 'number' || installs < 0 || !Number.isInteger(installs)) return null;
    out.push({
      id: text(row, 'id'), name: text(row, 'name'), source: text(row, 'source'),
      repository: text(row, 'repository'), installs: installs as number,
    });
  }
  return out;
}
