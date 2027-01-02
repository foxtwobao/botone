// Search result grouping (mobile lib/search/search-sheet.ts + core search primitives).
import { t } from '../../i18n/i18n';
import type { BotView, GroupView } from '../../contract/decode';
import type { InboxSpaceView } from '../inbox/inbox-organization';
import type { ThreadRoute } from '../chat/thread-route';
import { plainTextFromMarkdown } from '../../thread/markdown-plain';

export const SEARCH_QUERY_MAX_LENGTH = 200;

export interface SearchHitView {
  kind: string;
  botId?: string;
  botName?: string;
  groupId?: string;
  groupName?: string;
  title: string;
  snippet: string;
  messageId?: string;
  seq?: number;
  artifactId?: string;
  routineId?: string;
  url?: string;
}

export interface SearchResultRow {
  key: string;
  title: string;
  preview: string;
  label: string;
  kind: string;
  spaceId: string;
  botId: string;
  groupId: string;
  route: ThreadRoute;
}

export function normalizeSpaceSearchQuery(query: string): string {
  return query.trim().slice(0, SEARCH_QUERY_MAX_LENGTH);
}

function searchKey(text: string): string {
  return text.toLowerCase().normalize('NFC');
}

function localMatches(name: string, preview: string, query: string): boolean {
  return searchKey(`${name} ${preview}`).includes(searchKey(query.trim()));
}

export function searchHitListKey(hit: SearchHitView): string {
  return [hit.kind, hit.groupId ?? hit.botId ?? '', hit.messageId ?? '', hit.artifactId ?? '',
    hit.routineId ?? '', hit.url ?? ''].join('\u0000');
}

export function dedupeSearchHits(hits: SearchHitView[]): SearchHitView[] {
  const seen: Set<string> = new Set();
  const unique: SearchHitView[] = [];
  for (const hit of hits) {
    const key = searchHitListKey(hit);
    if (seen.has(key)) continue;
    seen.add(key);
    unique.push(hit);
  }
  return unique;
}

const DATA_URI = /(?<![\w])data:[^)\s,]*,[^\s)]*/gi;
const DATA_IMAGE_TAIL = /^\s*data:[^)]*$/;

export function searchHitPreview(snippet: string): string {
  let cleaned = snippet;
  let from = 0;
  for (;;) {
    const bang = cleaned.indexOf('![', from);
    if (bang < 0) break;
    const bracket = cleaned.indexOf(']', bang + 2);
    if (bracket < 0) break;
    if (cleaned[bracket + 1] !== '(') {
      from = bracket + 1;
      continue;
    }
    if (!DATA_IMAGE_TAIL.test(cleaned.slice(bracket + 2))) {
      from = bracket + 1;
      continue;
    }
    cleaned = `${cleaned.slice(0, bang)} `;
    break;
  }
  return plainTextFromMarkdown(cleaned.replace(DATA_URI, ' '));
}

function hitPreview(hit: SearchHitView): string {
  const context = hit.groupName ?? hit.botName ?? '';
  const preview = searchHitPreview(hit.snippet);
  if (!context || context === hit.title) return preview;
  if (!preview) return context;
  return `${context}: ${preview}`;
}

export interface SearchPreviewPart {
  text: string;
  match: boolean;
}

/** Case-insensitive, non-overlapping preview matches; unmatched text keeps its original casing. */
export function searchPreviewParts(preview: string, query: string): SearchPreviewPart[] {
  const needle = query.trim().toLowerCase();
  if (!needle) return [{ text: preview, match: false }];
  const lower = preview.toLowerCase();
  const parts: SearchPreviewPart[] = [];
  let start = 0;
  let found = lower.indexOf(needle, start);
  while (found >= 0) {
    if (found > start) parts.push({ text: preview.slice(start, found), match: false });
    parts.push({ text: preview.slice(found, found + needle.length), match: true });
    start = found + needle.length;
    found = lower.indexOf(needle, start);
  }
  if (parts.length === 0) return [{ text: preview, match: false }];
  if (start < preview.length) parts.push({ text: preview.slice(start), match: false });
  return parts;
}

export function searchKindLabel(kind: string): string {
  if (kind === 'conversation') return 'Conversation';
  if (kind === 'message') return 'Message';
  if (kind === 'file') return 'File';
  if (kind === 'link') return 'Link';
  return 'Routine';
}

function routeForHit(hit: SearchHitView): ThreadRoute {
  const route: ThreadRoute = { botId: hit.botId ?? '', groupId: hit.groupId ?? '',
    title: hit.groupName ?? hit.botName ?? hit.title, name: hit.botName ?? hit.title };
  if (hit.kind !== 'conversation' && hit.messageId) route.messageId = hit.messageId;
  if (hit.routineId) {
    route.routineId = hit.routineId;
    route.botName = hit.botName ?? hit.title;
  }
  return route;
}

function routeForBot(bot: BotView, spaceId: string): ThreadRoute {
  return { botId: bot.id, groupId: '', title: bot.name, spaceId: bot.spaceId || spaceId };
}

function routeForGroup(group: GroupView, spaceId: string): ThreadRoute {
  return { botId: '', groupId: group.id, title: group.name, spaceId: group.spaceId || spaceId };
}

export function buildSearchResults(spaces: InboxSpaceView[], query: string, hits: SearchHitView[]): SearchResultRow[] {
  const bots: BotView[] = [];
  const groups: GroupView[] = [];
  const botSpaces = new Map<string, string>();
  const groupSpaces = new Map<string, string>();
  for (const space of spaces) {
    bots.push(...space.bots);
    groups.push(...space.groups);
    for (const bot of space.bots) botSpaces.set(bot.id, space.id);
    for (const group of space.groups) groupSpaces.set(group.id, space.id);
  }
  const rows: SearchResultRow[] = [];
  for (const bot of bots) {
    if (!localMatches(bot.name, bot.preview, query)) continue;
    rows.push({ key: `bot-${bot.id}`, title: bot.name, preview: plainTextFromMarkdown(bot.preview).split(/\s+/).slice(0, 40).join(' ') || t('No messages yet'),
      label: 'Bot', kind: 'conversation', spaceId: bot.spaceId || botSpaces.get(bot.id) || '', botId: bot.id, groupId: '',
      route: routeForBot(bot, botSpaces.get(bot.id) ?? '') });
  }
  for (const group of groups) {
    if (!localMatches(group.name, group.preview, query)) continue;
    const preview = plainTextFromMarkdown(group.preview).split(/\s+/).slice(0, 40).join(' ') || group.members.map((member): string => member.name).join(', ');
    rows.push({ key: `group-${group.id}`, title: group.name, preview, label: 'Group', kind: 'conversation',
      spaceId: group.spaceId || groupSpaces.get(group.id) || '', botId: '', groupId: group.id,
      route: routeForGroup(group, groupSpaces.get(group.id) ?? '') });
  }
  if (!query.trim()) return rows;
  const chats = new Set(rows.map((row: SearchResultRow): string => row.key));
  for (const hit of dedupeSearchHits(hits)) {
    if (hit.kind === 'conversation' && chats.has(hit.groupId ? `group-${hit.groupId}` : `bot-${hit.botId}`)) continue;
    const bot = bots.find((entry: BotView): boolean => entry.id === hit.botId);
    const group = groups.find((entry: GroupView): boolean => entry.id === hit.groupId);
    const route = routeForHit(hit);
    const targetSpace = hit.groupId
      ? (group?.spaceId || groupSpaces.get(hit.groupId) || '')
      : (bot?.spaceId || botSpaces.get(hit.botId ?? '') || '');
    route.spaceId = targetSpace || undefined;
    rows.push({ key: searchHitListKey(hit), title: hit.title, preview: hitPreview(hit),
      label: hit.routineId ? 'Routine' : searchKindLabel(hit.kind), kind: hit.kind,
      spaceId: route.spaceId ?? '', botId: hit.botId ?? '', groupId: hit.groupId ?? '', route });
  }
  return rows;
}

export function searchResultDestination(row: SearchResultRow): string {
  return row.route.routineId ? 'routine' : 'chat';
}
