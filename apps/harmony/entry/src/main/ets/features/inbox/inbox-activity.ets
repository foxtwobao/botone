// Activity grouping, ported from core runs/activity-sections.ts. A run speaks once for its chat;
// waiting work and unread failures lead, snoozed chats stay out until they wake.
import type { BotView, GroupView } from '../../contract/decode';
import type { ActivityRunView } from './inbox-decode';
import { chatIsSnoozed } from './inbox-organization';
import type { InboxListRow, InboxSpaceView } from './inbox-organization';

const STUCK_WORK_NOTIFY_AFTER_MS = 4 * 60 * 60 * 1000;

export interface ActivityListRow {
  key: string;
  kind: string;
  title: string;
  count: number;
  collapsed: boolean;
  spaceId: string;
  run: ActivityRunView | null;
  chat: InboxListRow | null;
}

function chatKey(run: ActivityRunView): string {
  return run.groupId ? `group:${run.groupId}` : `bot:${run.botId}`;
}

export function activityAttention(run: ActivityRunView, unread: boolean, now: number): string | null {
  const updated = Date.parse(run.updatedAt);
  const aged = Number.isFinite(updated) && now - updated >= STUCK_WORK_NOTIFY_AFTER_MS;
  if (run.status === 'waiting_input' || run.status === 'waiting_takeover'
    || ((run.status === 'queued' || run.status === 'waiting_takeover') && aged)) return 'needs_attention';
  if (run.status === 'queued' || run.status === 'leased' || run.status === 'running') return 'working';
  if (!unread) return null;
  return run.status === 'failed' ? 'needs_attention' : 'unread';
}

function chatRow(space: InboxSpaceView, bot: BotView | null, group: GroupView | null): InboxListRow {
  const id = bot?.id ?? group!.id;
  return { key: `activity:${space.id}:${bot ? 'bot' : 'group'}:${id}`, kind: bot ? 'bot' : 'group',
    title: bot?.name ?? group!.name, spaceId: space.id, sectionId: bot?.sectionId ?? group?.sectionId ?? null,
    count: 0, collapsed: false, editable: false, bot, group };
}

export function buildActivityRows(space: InboxSpaceView | undefined, active: ActivityRunView[],
  recent: ActivityRunView[], collapsed: Set<string>, now: number): ActivityListRow[] {
  if (space === undefined) return [];
  const bots = space.bots.filter((bot: BotView): boolean => !chatIsSnoozed(bot.snoozedUntil, now));
  const groups = space.groups.filter((group: GroupView): boolean => !chatIsSnoozed(group.snoozedUntil, now));
  const listed = new Set<string>();
  for (const bot of bots) listed.add(`bot:${bot.id}`);
  for (const group of groups) listed.add(`group:${group.id}`);
  const unread = new Set<string>();
  for (const bot of bots) if (bot.unread) unread.add(`bot:${bot.id}`);
  for (const group of groups) if (group.unread) unread.add(`group:${group.id}`);
  const visibleActive = active.filter((run: ActivityRunView): boolean => listed.has(chatKey(run)));
  const visibleRecent = recent.filter((run: ActivityRunView): boolean => listed.has(chatKey(run)));
  const waiting = visibleActive.filter((run: ActivityRunView): boolean => activityAttention(run, false, now) === 'needs_attention');
  const byChat = new Map<string, ActivityRunView>();
  for (const run of [...waiting, ...visibleActive, ...visibleRecent]) {
    if (!byChat.has(chatKey(run))) byChat.set(chatKey(run), run);
  }
  const latest: ActivityRunView[] = [];
  for (const run of byChat.values()) latest.push(run);
  const attention = latest.filter((run: ActivityRunView): boolean => activityAttention(run, unread.has(chatKey(run)), now) === 'needs_attention');
  const working = latest.filter((run: ActivityRunView): boolean => activityAttention(run, unread.has(chatKey(run)), now) === 'working');
  const busy = new Set<string>();
  for (const run of [...attention, ...working]) busy.add(chatKey(run));
  const settled = latest.filter((run: ActivityRunView): boolean => !busy.has(chatKey(run)));
  const unreadGroups = groups.filter((group: GroupView): boolean => group.unread && !busy.has(`group:${group.id}`));
  const unreadBots = bots.filter((bot: BotView): boolean => bot.unread && !busy.has(`bot:${bot.id}`));
  const recentRows = settled.filter((run: ActivityRunView): boolean => !unread.has(chatKey(run)));
  const result: ActivityListRow[] = [];
  const heading = (key: string, title: string, count: number, defaultOpen: boolean): boolean => {
    const open = defaultOpen ? !collapsed.has(key) : collapsed.has(key);
    result.push({ key, kind: 'heading', title, count, collapsed: !open, spaceId: space.id, run: null, chat: null });
    return open;
  };
  const runRow = (run: ActivityRunView): ActivityListRow => ({ key: `activity:run:${run.runId}`,
    kind: 'run', title: run.groupName ?? run.botName, count: 0, collapsed: false, spaceId: space.id, run, chat: null });
  if (attention.length > 0 && heading('activity:attention', 'Needs attention', attention.length, true)) {
    for (const run of attention) result.push(runRow(run));
  }
  if (working.length > 0 && heading('activity:working', 'Working', working.length, false)) {
    for (const run of working) result.push(runRow(run));
  }
  if (unreadGroups.length + unreadBots.length > 0
    && heading('activity:unread', 'Unread', unreadGroups.length + unreadBots.length, true)) {
    for (const group of unreadGroups) result.push({ key: `activity:group:${group.id}`, kind: 'chat',
      title: group.name, count: 0, collapsed: false, spaceId: space.id, run: null, chat: chatRow(space, null, group) });
    for (const bot of unreadBots) result.push({ key: `activity:bot:${bot.id}`, kind: 'chat',
      title: bot.name, count: 0, collapsed: false, spaceId: space.id, run: null, chat: chatRow(space, bot, null) });
  }
  if (recentRows.length > 0 && heading('activity:recent', 'Recent', recentRows.length, true)) {
    for (const run of recentRows) result.push(runRow(run));
  }
  return result;
}
