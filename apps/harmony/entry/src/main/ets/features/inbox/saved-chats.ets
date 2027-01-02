// Preferences-backed snapshots. A SHA-256 token namespace is kept only as a digest; the scope
// pointer plus every payload also bind server, account and Space, so cold starts and switches
// cannot paint another session's rows.
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { currentApiBase } from '../../net/server-store';
import { currentSessionGeneration, loadSessionToken, selectedSpaceId } from '../../net/session';
import { asRecord } from '../../contract/decode';
import type { ThreadSnapshot } from '../../thread/thread-snapshot';
import { SAVED_CHAT_MAX_BYTES, SAVED_CHATS_VERSION, savedPayloadFits } from './saved-chats-rules';
import { parseSavedInbox, parseSavedThread, retainSnapshotEntries, savedChatFile } from './saved-chats-rules';
import { savedChatsScopeKey, savedChatsScopePointer, savedThreadSnapshot } from './saved-chats-rules';
import { parseSnapshotIndex, SAVED_INBOX_ROWS } from './saved-chats-rules';
import type { SavedChatsScope, SavedInboxView, SavedMeView, SnapshotIndexEntry } from './saved-chats-rules';
import { sha256Hex } from './sha256';

const PREFS_NAME = 'rakazo.saved-chats-v2';
const INDEX_KEY = 'saved-chats-v2/index';
let store: preferences.Preferences | null = null;
let tokenNamespace: string = '';
let sessionGeneration: number = -1;

function digestToken(token: string): string {
  return sha256Hex(new util.TextEncoder().encodeInto(token));
}

export async function refreshSavedChatsSession(): Promise<void> {
  const generation = currentSessionGeneration();
  const token = await loadSessionToken();
  if (generation !== currentSessionGeneration()) return;
  sessionGeneration = generation;
  try { tokenNamespace = token ? digestToken(token) : ''; } catch (_ignored) { tokenNamespace = ''; }
}

export async function initSavedChats(context: common.Context): Promise<void> {
  try {
    store = await preferences.getPreferences(context, PREFS_NAME);
    await refreshSavedChatsSession();
  } catch (_ignored) {
    store = null;
    tokenNamespace = '';
  }
}

function scope(userId?: string, spaceId: string = selectedSpaceId()): SavedChatsScope | null {
  if (sessionGeneration !== currentSessionGeneration() || !tokenNamespace || !spaceId || store === null) return null;
  const apiBase = currentApiBase();
  if (userId) return { namespace: tokenNamespace, apiBase, userId, spaceId };
  try {
    const text = get(savedChatsScopePointer(tokenNamespace, apiBase, spaceId));
    if (text === null || !savedPayloadFits(text)) return null;
    const saved = JSON.parse(text) as Record<string, Object>;
    const savedUser = saved['userId'];
    return typeof savedUser === 'string' && savedUser
      ? { namespace: tokenNamespace, apiBase, userId: savedUser as string, spaceId } : null;
  } catch (_ignored) {
    return null;
  }
}

function get(key: string): string | null {
  if (store === null) return null;
  try {
    const value = store.getSync(key, '');
    return typeof value === 'string' && value ? value as string : null;
  } catch (_ignored) {
    return null;
  }
}

function rawPut(key: string, text: string): void {
  if (store === null) return;
  try {
    store.putSync(key, text);
    void store.flush().catch((): void => {});
  } catch (_ignored) {}
}

function remove(key: string): void {
  if (store === null) return;
  try { store.deleteSync(key); } catch (_ignored) {}
}

function putSnapshot(key: string, text: string, inbox: boolean): void {
  const bytes = new util.TextEncoder().encodeInto(text).byteLength;
  if (store === null || bytes > SAVED_CHAT_MAX_BYTES) return;
  const current = parseSnapshotIndex(get(INDEX_KEY) ?? '[]');
  const next: SnapshotIndexEntry = { key, bytes, inbox };
  const retained = retainSnapshotEntries(current, next);
  rawPut(key, text);
  for (const dropped of retained.drop) remove(dropped);
  rawPut(INDEX_KEY, JSON.stringify(retained.entries));
}

function copyRow(value: Object): Record<string, Object> | null {
  const row = asRecord(value);
  if (row === null) return null;
  const copy: Record<string, Object> = {};
  for (const key of Object.keys(row)) {
    const item = row[key];
    if (item !== null && item !== undefined) copy[key] = item;
  }
  return copy;
}

function boundedRows(value: Object | null | undefined, limit: number = SAVED_INBOX_ROWS): Record<string, Object>[] {
  if (!Array.isArray(value)) return [];
  const rows: Record<string, Object>[] = [];
  for (const item of (value as Object[]).slice(0, limit)) {
    const copy = copyRow(item);
    if (copy !== null) rows.push(copy);
  }
  return rows;
}

function boundedSpaces(value: Object | null | undefined): Record<string, Object>[] {
  if (!Array.isArray(value)) return [];
  const spaces: Record<string, Object>[] = [];
  for (const item of (value as Object[]).slice(0, 40)) {
    const copy = copyRow(item);
    if (copy === null) continue;
    const source = asRecord(item)!;
    const selected = source['id'] === selectedSpaceId();
    copy['bots'] = selected ? boundedRows(source['bots']) : [];
    copy['groups'] = selected ? boundedRows(source['groups']) : [];
    copy['botSections'] = selected ? boundedRows(source['botSections']) : [];
    copy['externalConversations'] = [];
    spaces.push(copy);
  }
  return spaces;
}

function rememberScope(current: SavedChatsScope): void {
  const pointer = savedChatsScopePointer(current.namespace, current.apiBase, current.spaceId);
  rawPut(pointer, JSON.stringify({ userId: current.userId }));
}

// A first launch has no explicit Space selection on disk. Only reuse a verified default for
// the same bearer and server, never a fallback belonging to another session.
export function savedDefaultSpace(): string {
  if (!tokenNamespace || sessionGeneration !== currentSessionGeneration()) return '';
  return get(savedChatsScopePointer(tokenNamespace, currentApiBase(), '')) ?? '';
}

export function readSavedInbox(): SavedInboxView | null {
  const current = scope();
  if (current === null) return null;
  const text = get(savedChatFile(current, 'inbox'));
  return text === null ? null : parseSavedInbox(text, current);
}

export function writeSavedInbox(navigation: Object, meUserId: string, meName: string): void {
  const current = scope(meUserId);
  const root = asRecord(navigation);
  const selected = root === null ? null : asRecord(root['current']);
  if (!meUserId || current === null || root === null || selected === null || selected['id'] !== current.spaceId) return;
  const me: SavedMeView = { userId: meUserId, spaceId: current.spaceId, name: meName };
  const spaces = boundedSpaces(root['spaces']);
  const summary = spaces.find((space: Record<string, Object>): boolean => space['id'] === current.spaceId);
  if (!summary) return;
  const bots = boundedRows(summary['bots']);
  const active = boundedRows(selected['bots']);
  for (const bot of bots) {
    const source = active.find((candidate: Record<string, Object>): boolean => candidate['id'] === bot['id']);
    if (source && typeof source['threadId'] === 'string') bot['threadId'] = source['threadId'];
  }
  summary['bots'] = bots;
  const inbox: SavedInboxView = { me, bots, groups: boundedRows(summary['groups']),
    botSections: boundedRows(summary['botSections']), spaces };
  const key = savedChatFile(current, 'inbox');
  const text = JSON.stringify({ version: SAVED_CHATS_VERSION,
    key: savedChatsScopeKey(current, 'inbox'), inbox });
  rememberScope(current);
  if (inbox.spaces.some((space: Record<string, Object>): boolean => space['id'] === current.spaceId && space['isDefault'] === true)) {
    rawPut(savedChatsScopePointer(current.namespace, current.apiBase, ''), current.spaceId);
  }
  putSnapshot(key, text, true);
}

export function readSavedThread(botId: string, groupId: string, threadId?: string): ThreadSnapshot | null {
  const current = scope();
  if (current === null) return null;
  const target = groupId ? `group:${groupId}` : `bot:${botId}`;
  const text = get(savedChatFile(current, target));
  return text === null ? null : parseSavedThread(text, current, target, threadId);
}

export function writeSavedThread(snapshot: ThreadSnapshot, meUserId: string): void {
  const current = scope(meUserId);
  if (current === null) return;
  const target = snapshot.groupId ? `group:${snapshot.groupId}` : `bot:${snapshot.botId ?? ''}`;
  if (target === 'bot:') return;
  const key = savedChatFile(current, target);
  const text = JSON.stringify({ version: SAVED_CHATS_VERSION, key: savedChatsScopeKey(current, target),
    snapshot: savedThreadSnapshot(snapshot) });
  if (!meUserId) return;
  rememberScope(current);
  putSnapshot(key, text, false);
}

function forgetTargets(spaceId: string, targets: string[]): void {
  const current = scope(undefined, spaceId || selectedSpaceId());
  if (current === null || store === null) return;
  const keys = new Set<string>(targets.map((target: string): string => savedChatFile(current, target)));
  for (const key of keys) remove(key);
  const entries = parseSnapshotIndex(get(INDEX_KEY) ?? '[]')
    .filter((entry: SnapshotIndexEntry): boolean => !keys.has(entry.key));
  rawPut(INDEX_KEY, JSON.stringify(entries));
}

export function forgetSavedThread(botId: string, groupId: string, spaceId: string = selectedSpaceId()): void {
  forgetTargets(spaceId, [groupId ? `group:${groupId}` : `bot:${botId}`]);
}

/** Never repaint a deleted conversation from disk if the roster refresh fails. */
export function forgetRemovedBot(spaceId: string, botId: string, groupIds: string[]): void {
  forgetTargets(spaceId, ['inbox', `bot:${botId}`, ...groupIds.map((id: string): string => `group:${id}`)]);
}
