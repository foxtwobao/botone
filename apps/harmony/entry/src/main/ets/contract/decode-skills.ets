// Agent skill catalog and editor decoders. List entries deliberately do not require the full
// SKILL.md body; the detail endpoint does.
import { asRecord } from './decode';
import type { AvailabilityView } from './decode-integrations';

export interface AgentSkillEntryView {
  id: string;
  name: string;
  description: string;
  source: string;
  readOnly: boolean;
  organization: boolean;
  installId: string;
  availability?: AvailabilityView | null;
}

export interface AgentSkillView {
  id: string;
  name: string;
  description: string;
  content: string;
  source: string;
  readOnly: boolean;
  organization: boolean;
  installId: string;
  availability?: AvailabilityView | null;
  createdAt: string;
  updatedAt: string;
}

function text(record: Record<string, Object>, key: string): string {
  const value = record[key];
  return typeof value === 'string' ? value as string : '';
}

function availability(value: Object | undefined): AvailabilityView | null | undefined {
  if (value === undefined) return undefined;
  const row = asRecord(value);
  const raw = row?.['spaceIds'];
  if (row === null || typeof row['allSpaces'] !== 'boolean' || !Array.isArray(raw)) return null;
  const ids: string[] = [];
  for (const item of raw as Object[]) {
    if (typeof item !== 'string') return null;
    ids.push(item as string);
  }
  if (ids.length === 0) return null;
  return { allSpaces: row['allSpaces'] as boolean, spaceIds: ids };
}

function decodeEntry(value: Object | undefined): AgentSkillEntryView | null {
  const row = asRecord(value);
  const source = text(row ?? {}, 'source');
  const available = availability(row?.['availability']);
  if (row === null || !text(row, 'id') || !text(row, 'name') || typeof row['description'] !== 'string'
    || (source !== 'user' && source !== 'builtin' && source !== 'plugin') || typeof row['readOnly'] !== 'boolean'
    || available === null) return null;
  const out: AgentSkillEntryView = {
    id: text(row, 'id'), name: text(row, 'name'), description: text(row, 'description'), source: source,
    readOnly: row['readOnly'] as boolean, organization: row['organization'] === true, installId: text(row, 'installId'),
  };
  if (available !== undefined) out.availability = available;
  return out;
}

export function decodeAgentSkills(value: Object | undefined): AgentSkillEntryView[] | null {
  if (!Array.isArray(value)) return null;
  const out: AgentSkillEntryView[] = [];
  for (const item of value as Object[]) {
    const skill = decodeEntry(item);
    if (skill === null) return null;
    out.push(skill);
  }
  return out;
}

export function decodeAgentSkill(value: Object | undefined): AgentSkillView | null {
  const entry = decodeEntry(value);
  const row = asRecord(value);
  if (entry === null || row === null || typeof row['content'] !== 'string'
    || !text(row, 'createdAt') || !text(row, 'updatedAt')) return null;
  const out: AgentSkillView = {
    id: entry.id, name: entry.name, description: entry.description, content: text(row, 'content'),
    source: entry.source, readOnly: entry.readOnly, organization: entry.organization, installId: entry.installId,
    createdAt: text(row, 'createdAt'), updatedAt: text(row, 'updatedAt'),
  };
  if (entry.availability !== undefined) out.availability = entry.availability;
  return out;
}
