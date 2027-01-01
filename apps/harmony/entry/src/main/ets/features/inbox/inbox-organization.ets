// Inbox projection parity: core groupBotsForSidebar + mobile inbox-spaces/bot-reorder.
import type { BotView, GroupView, SpaceSummaryView } from '../../contract/decode';
import { t } from '../../i18n/i18n';

export interface BotSectionView {
  id: string;
  name: string;
}

export interface InboxSpaceView extends SpaceSummaryView {
  isDefault: boolean;
  hasContent: boolean;
  hasGuests: boolean;
  canDelete: boolean;
  botCount: number;
  inboxOrganizationName?: string;
  bots: BotView[];
  groups: GroupView[];
  botSections: BotSectionView[];
}

export type InboxRowKind = 'space' | 'section' | 'bot' | 'group' | 'snoozed';

export interface InboxListRow {
  key: string;
  kind: InboxRowKind;
  title: string;
  spaceId: string;
  sectionId: string | null;
  count: number;
  collapsed: boolean;
  editable: boolean;
  bot: BotView | null;
  group: GroupView | null;
}

/** Built-in labels resolve at render time so a locale switch cannot leave a baked translation. */
export function inboxRowTitle(row: InboxListRow): string {
  if (row.kind === 'snoozed') return t('Snoozed');
  if (row.kind === 'section' && row.sectionId === null) {
    if (row.key.endsWith(':pinned')) return t('Pinned');
    if (row.key.endsWith(':unassigned')) return t('Unassigned');
  }
  return row.title;
}

/** ForEach must replace a row when its captured menu state changes; row.key stays the stable fold id. */
export function inboxRowRenderKey(row: InboxListRow): string {
  const parts: string[] = [row.key, row.title, String(row.collapsed), String(row.count),
    row.sectionId ?? '', String(row.editable)];
  const bot = row.bot;
  if (bot !== null) {
    parts.push(bot.name, bot.color, String(bot.unread), String(bot.pinned), String(bot.notifyOnFinish),
      bot.snoozedUntil ?? '', bot.sectionId ?? '', bot.preview, bot.status, bot.updatedAt, String(bot.canEdit));
  }
  const group = row.group;
  if (group !== null) {
    parts.push(group.name, String(group.unread), String(group.pinned), group.snoozedUntil ?? '',
      group.sectionId ?? '', group.preview, group.updatedAt, String(group.canDelete));
  }
  return JSON.stringify(parts);
}

/** As on Expo and web: only an explicit false withholds Delete, since an older server omits the field. */
export function groupCanBeDeleted(group: GroupView): boolean {
  return group.canDelete !== false;
}

export function chatIsSnoozed(snoozedUntil: string | null, now: number): boolean {
  if (!snoozedUntil) return false;
  const wake = Date.parse(snoozedUntil);
  return !Number.isNaN(wake) && wake > now;
}

export function spaceHeadingKey(spaceId: string): string {
  return `space:${spaceId}`;
}

export interface OrganizationChoice {
  id: string;
  label: string;
}

export function organizationChoices(spaces: InboxSpaceView[]): OrganizationChoice[] {
  const result: OrganizationChoice[] = [{ id: 'all', label: t('All organizations') }];
  const seen: Set<string> = new Set();
  for (const space of spaces) {
    if (!space.inboxOrganizationId || seen.has(space.inboxOrganizationId)) continue;
    seen.add(space.inboxOrganizationId);
    result.push({ id: `organization:${space.inboxOrganizationId}`, label: space.inboxOrganizationName || space.name });
  }
  return result;
}

export function organizationFilter(action: string): string | null {
  return action.startsWith('organization:') ? action.slice('organization:'.length) : null;
}

export function spaceOrganizationLabel(space: InboxSpaceView, all: boolean): string {
  if (all && space.inboxOrganizationId) {
    const organization = space.inboxOrganizationName || space.name;
    return organization === space.name ? organization : `${organization} / ${space.name}`;
  }
  return space.name;
}

/** The pinned bucket precedes its sections; groups share their section with the bots. */
function appendSpaceRows(target: InboxListRow[], space: InboxSpaceView, collapsed: Set<string>,
  now: number, editable: boolean, allOrganizations: boolean, multipleSpaces: boolean): void {
  const active: InboxListRow[] = [];
  const snoozed: InboxListRow[] = [];
  const append = (kind: 'bot' | 'group', id: string, name: string, sectionId: string | null,
    bot: BotView | null, group: GroupView | null): void => {
    const until = bot?.snoozedUntil ?? group?.snoozedUntil ?? null;
    const row: InboxListRow = {
      key: `${space.id}:${kind}:${id}`, kind, title: name, spaceId: space.id, sectionId,
      count: 0, collapsed: false, editable: false, bot, group,
    };
    (chatIsSnoozed(until, now) ? snoozed : active).push(row);
  };
  for (const bot of space.bots) append('bot', bot.id, bot.name, bot.sectionId ?? null, bot, null);
  for (const group of space.groups) append('group', group.id, group.name, group.sectionId ?? null, null, group);
  const headingAllowed = multipleSpaces || !space.isDefault
    || active.length + snoozed.length === 0 || space.hasGuests;
  if (headingAllowed) {
    const key = spaceHeadingKey(space.id);
    target.push({ key, kind: 'space', title: spaceOrganizationLabel(space, allOrganizations), spaceId: space.id,
      sectionId: null, count: active.length + snoozed.length, collapsed: collapsed.has(key),
      editable: true, bot: null, group: null });
    if (collapsed.has(key)) return;
  }
  const pinned: InboxListRow[] = [];
  const unassigned: InboxListRow[] = [];
  const members: Map<string, InboxListRow[]> = new Map();
  const known: Set<string> = new Set(space.botSections.map((section: BotSectionView): string => section.id));
  for (const row of active) {
    const pinnedChat = row.bot !== null ? row.bot.pinned : row.group!.pinned;
    if (pinnedChat) pinned.push(row);
    else if (row.sectionId !== null && known.has(row.sectionId)) {
      const bucket = members.get(row.sectionId) ?? [];
      bucket.push(row);
      members.set(row.sectionId, bucket);
    } else unassigned.push(row);
  }
  const heading = (kind: 'section' | 'snoozed', key: string, title: string, sectionId: string | null,
    count: number, initiallyOpen: boolean = false): void => {
    const storageKey = `${space.id}:${key}`;
    const folded = initiallyOpen ? !collapsed.has(storageKey) : collapsed.has(storageKey);
    target.push({ key: storageKey, kind, title, spaceId: space.id, sectionId,
      count, collapsed: folded, editable: kind === 'section' && sectionId !== null && editable,
      bot: null, group: null });
  };
  if (pinned.length) {
    heading('section', 'pinned', '', null, pinned.length);
    if (!collapsed.has(`${space.id}:pinned`)) target.push(...pinned);
  }
  for (const section of space.botSections) {
    const rows = members.get(section.id) ?? [];
    heading('section', `section:${section.id}`, section.name, section.id, rows.length);
    if (!collapsed.has(`${space.id}:section:${section.id}`)) target.push(...rows);
  }
  if (unassigned.length) {
    if (pinned.length || space.botSections.length) heading('section', 'unassigned', '', null, unassigned.length);
    if (!(pinned.length || space.botSections.length) || !collapsed.has(`${space.id}:unassigned`)) target.push(...unassigned);
  }
  if (snoozed.length) {
    const key = 'snoozed';
    heading('snoozed', key, '', null, snoozed.length, true);
    if (collapsed.has(`${space.id}:${key}`)) target.push(...snoozed);
  }
}

export function buildInboxRows(spaces: InboxSpaceView[], collapsed: Set<string>, editableSpaceId: string,
  now: number, filter: string | null): InboxListRow[] {
  const result: InboxListRow[] = [];
  const all = filter === null;
  const visible = spaces.filter((space: InboxSpaceView): boolean => all || space.inboxOrganizationId === filter);
  for (const space of visible) {
    appendSpaceRows(result, space, collapsed, now, space.id === editableSpaceId, all, visible.length > 1);
  }
  return result;
}

export function toggleCollapsed(collapsed: Set<string>, key: string): Set<string> {
  const next = new Set(collapsed);
  if (next.has(key)) next.delete(key);
  else next.add(key);
  return next;
}

export function snoozeTime(preset: string, now: number): string {
  const date = new Date(now);
  if (preset === 'hour') date.setTime(now + 60 * 60 * 1000);
  else if (preset === 'threeHours') date.setTime(now + 3 * 60 * 60 * 1000);
  else {
    date.setHours(9, 0, 0, 0);
    const days = preset === 'tomorrow' ? 1 : (8 - date.getDay()) % 7 || 7;
    date.setDate(date.getDate() + days);
  }
  return date.toISOString();
}

export interface ReorderMove {
  botIds: string[];
  expectedBotIds: string[];
  sectionId: string | null;
  sectionChanged: boolean;
}

/** The row's own Space supplies the section menu even when another one is selected. */
export function organizeSpace(spaces: InboxSpaceView[], row: InboxListRow): InboxSpaceView | undefined {
  const space = spaces.find((entry: InboxSpaceView): boolean => entry.id === row.spaceId);
  if (!space) return undefined;
  if (row.bot && !space.bots.some((bot: BotView): boolean => bot.id === row.bot?.id)) return undefined;
  if (row.group && !space.groups.some((group: GroupView): boolean => group.id === row.group?.id)) return undefined;
  return space;
}
