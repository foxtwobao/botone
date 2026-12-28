// Cross-Space archive merge and deletion/restore blocking rules, ported from the Expo archive.
import type { ThreadRoute } from '../chat/thread-route';

export interface ArchivedRowView {
  kind: string;
  id: string;
  name: string;
  preview: string;
  updatedAt: string;
  color: string;
  spaceId: string;
  spaceName: string;
  memberBotIds: string[];
}

export interface ArchivedSpaceRowsView {
  spaceId: string;
  bots: ArchivedRowView[] | null;
  groups: ArchivedRowView[] | null;
}

export interface ArchivedDeletionView {
  botId: string;
  spaceId: string;
}

export function archivedRowKey(row: ArchivedRowView): string {
  return `${row.spaceId}:${row.kind}:${row.id}`;
}

/** Successful lists replace their Space; failed lists keep that Space's last known rows. */
export function mergeArchivedRows(previous: ArchivedRowView[],
  spaces: ArchivedSpaceRowsView[]): ArchivedRowView[] {
  const merged: ArchivedRowView[] = [];
  for (const space of spaces) {
    const bots = space.bots ?? previous.filter((row: ArchivedRowView): boolean =>
      row.spaceId === space.spaceId && row.kind === 'bot');
    const groups = space.groups ?? previous.filter((row: ArchivedRowView): boolean =>
      row.spaceId === space.spaceId && row.kind === 'group');
    for (const row of bots) merged.push(row);
    for (const row of groups) merged.push(row);
  }
  return merged;
}

export function spacesMayShareGroups(first: string, second: string): boolean {
  return first === '' || second === '' || first === second;
}

/** Restoring a member while a related bot deletes can change whether its group is removed. */
export function blockedArchivedRestores(rows: ArchivedRowView[], completeSpaces: Set<string>,
  deleting: ArchivedDeletionView[]): Set<string> {
  const blockedIds = new Set<string>();
  const incompleteSpaces = new Set<string>();
  const archivedIds = new Set<string>();
  for (const row of rows) {
    if (row.kind === 'bot') archivedIds.add(row.id);
  }
  for (const deletion of deleting) {
    blockedIds.add(deletion.botId);
    if (!completeSpaces.has(deletion.spaceId) || !archivedIds.has(deletion.botId)) {
      incompleteSpaces.add(deletion.spaceId);
    }
  }
  if (deleting.length) {
    for (const group of rows) {
      if (group.kind !== 'group'
        || !group.memberBotIds.some((id: string): boolean => blockedIds.has(id))) continue;
      for (const bot of rows) {
        if (bot.kind === 'bot' && group.memberBotIds.includes(bot.id)) blockedIds.add(bot.id);
      }
    }
  }
  const blocked = new Set<string>();
  for (const row of rows) {
    let incomplete = false;
    for (const spaceId of incompleteSpaces) {
      if (spacesMayShareGroups(spaceId, row.spaceId)) incomplete = true;
    }
    if (row.kind === 'bot') {
      if (incomplete || blockedIds.has(row.id)) blocked.add(archivedRowKey(row));
    } else if (incomplete || row.memberBotIds.some((id: string): boolean => blockedIds.has(id))) {
      blocked.add(archivedRowKey(row));
    }
  }
  return blocked;
}

export function restoreArchivedInput(row: ArchivedRowView): Record<string, Object> {
  const body: Record<string, Object> = {};
  if (row.kind === 'bot') body['botId'] = row.id;
  else body['groupId'] = row.id;
  return body;
}

export function removeArchivedBotInput(botId: string, deleteMemories: boolean): Record<string, Object> {
  const body: Record<string, Object> = {};
  body['botId'] = botId;
  body['deleteMemories'] = deleteMemories;
  return body;
}

export function archivedChatRoute(row: ArchivedRowView): ThreadRoute {
  return {
    botId: row.id, groupId: '', title: row.name, name: row.name,
    spaceId: row.spaceId, readOnly: true,
  };
}
