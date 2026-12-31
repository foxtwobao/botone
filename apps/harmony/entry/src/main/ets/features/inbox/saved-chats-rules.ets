// Durable snapshot rules (mobile saved-chats.ts). A snapshot is namespaced by server/account/Space;
// malformed JSON and a mismatched key are discarded without painting anything.
import { util } from '@kit.ArkTS';
import { asRecord } from '../../contract/decode';
import { decodeGroupMember } from '../../contract/decode-groups';
import type { LiveMessage, ThreadSnapshot } from '../../thread/thread-snapshot';

export const SAVED_CHAT_MESSAGES = 100;
export const SAVED_CHATS = 200;
export const SAVED_INBOXES = 10;
export const SAVED_INBOX_ROWS = 200;
export const SAVED_CHAT_MAX_BYTES = 1024 * 1024;
export const SAVED_CHATS_MAX_BYTES = 20 * 1024 * 1024;
export const SAVED_CHATS_VERSION = 2;

export interface SavedChatsScope {
  namespace: string;
  apiBase: string;
  userId: string;
  spaceId: string;
}

export function savedChatTarget(botId: string, groupId: string): string {
  return groupId ? `group:${groupId}` : `bot:${botId}`;
}

export function savedChatsScopeKey(scope: SavedChatsScope, name: string): string {
  return JSON.stringify([scope.namespace, scope.apiBase, scope.userId, scope.spaceId, name]);
}

export function savedChatFile(scope: SavedChatsScope, target: string): string {
  const path = `saved-chats-v2/${encodeURIComponent(scope.namespace)}/${encodeURIComponent(scope.apiBase)}/user-${encodeURIComponent(scope.userId)}/space-${encodeURIComponent(scope.spaceId)}`;
  return `${path}/${encodeURIComponent(target)}.json`;
}

export function savedChatsScopePointer(namespace: string, apiBase: string, spaceId: string): string {
  return `saved-chats-v2/scope/${encodeURIComponent(namespace)}/${encodeURIComponent(apiBase)}/${encodeURIComponent(spaceId)}`;
}

export interface SnapshotIndexEntry {
  key: string;
  bytes: number;
  inbox: boolean;
}

export interface SnapshotRetention {
  entries: SnapshotIndexEntry[];
  drop: string[];
}

/** Preferences has no file timestamps, so recency and byte/count retention share this index. */
export function retainSnapshotEntries(current: SnapshotIndexEntry[], next: SnapshotIndexEntry): SnapshotRetention {
  const entries = current.filter((entry: SnapshotIndexEntry): boolean => entry.key !== next.key);
  entries.push(next);
  const drop: string[] = [];
  const remove = (inbox: boolean): void => {
    const index = entries.findIndex((entry: SnapshotIndexEntry): boolean => entry.inbox === inbox);
    if (index < 0) return;
    drop.push(entries[index].key);
    entries.splice(index, 1);
  };
  while (entries.filter((entry: SnapshotIndexEntry): boolean => entry.inbox).length > SAVED_INBOXES) remove(true);
  while (entries.filter((entry: SnapshotIndexEntry): boolean => !entry.inbox).length > SAVED_CHATS) remove(false);
  let bytes = entries.reduce((sum: number, entry: SnapshotIndexEntry): number => sum + entry.bytes, 0);
  while (bytes > SAVED_CHATS_MAX_BYTES && entries.some((entry: SnapshotIndexEntry): boolean => !entry.inbox)) {
    const victim = entries.find((entry: SnapshotIndexEntry): boolean => !entry.inbox)!;
    bytes -= victim.bytes;
    remove(false);
  }
  return { entries, drop };
}

/** Reject oversized preferences before parsing, including multi-byte text below the character limit. */
export function savedPayloadFits(text: string): boolean {
  return text.length <= SAVED_CHAT_MAX_BYTES && (text.length * 3 <= SAVED_CHAT_MAX_BYTES
    || new util.TextEncoder().encodeInto(text).byteLength <= SAVED_CHAT_MAX_BYTES);
}

export function parseSnapshotIndex(text: string): SnapshotIndexEntry[] {
  if (!savedPayloadFits(text)) return [];
  try {
    const rows = JSON.parse(text) as Object[];
    if (!Array.isArray(rows)) return [];
    const result: SnapshotIndexEntry[] = [];
    for (const row of rows) {
      const entry = row as SnapshotIndexEntry;
      if (typeof entry.key !== 'string' || !Number.isInteger(entry.bytes) || entry.bytes < 0
        || typeof entry.inbox !== 'boolean') return [];
      result.push(entry);
    }
    return result;
  } catch (_ignored) {
    return [];
  }
}

export interface SavedMeView {
  userId: string;
  spaceId: string;
  name: string;
}

export interface SavedInboxView {
  me: SavedMeView;
  bots: Record<string, Object>[];
  groups: Record<string, Object>[];
  botSections: Record<string, Object>[];
  spaces: Record<string, Object>[];
}

function isRows(value: Object | null | undefined): boolean {
  if (!Array.isArray(value)) return false;
  for (const row of value as Object[]) {
    if (row === null || typeof row !== 'object' || Array.isArray(row)
      || typeof (row as Record<string, Object>)['id'] !== 'string' || !(row as Record<string, Object>)['id']) return false;
  }
  return true;
}

function validMembers(value: Object | undefined): boolean {
  if (value === undefined) return true;
  if (!Array.isArray(value)) return false;
  for (const member of value as Object[]) {
    const row = asRecord(member);
    if (row === null || decodeGroupMember(row) === null
      || (row['status'] !== undefined && typeof row['status'] !== 'string')) return false;
  }
  return true;
}

function validGroups(value: Object | undefined): boolean {
  return isRows(value) && (value as Record<string, Object>[]).every((row: Record<string, Object>): boolean =>
    validMembers(row['members']));
}

export function parseSavedInbox(text: string, scope: SavedChatsScope): SavedInboxView | null {
  if (!savedPayloadFits(text)) return null;
  try {
    const data = JSON.parse(text) as Record<string, Object>;
    if (data['key'] !== savedChatsScopeKey(scope, 'inbox') || data['version'] !== SAVED_CHATS_VERSION) return null;
    const inbox = data['inbox'] as SavedInboxView | undefined;
    if (!inbox || !isRows(inbox.bots) || !validGroups(inbox.groups) || !isRows(inbox.botSections)
      || !isRows(inbox.spaces)) return null;
    const me = inbox.me;
    if (!me || me.userId !== scope.userId || me.spaceId !== scope.spaceId
      || typeof me.name !== 'string') return null;
    for (const space of inbox.spaces) {
      if (typeof space['name'] !== 'string' || !isRows(space['bots']) || !validGroups(space['groups'])
        || !isRows(space['botSections'])
        || (space['externalConversations'] !== undefined && !Array.isArray(space['externalConversations']))
        || (space['inboxOrganization'] !== undefined && asRecord(space['inboxOrganization']) === null)) return null;
    }
    return { me, bots: inbox.bots.slice(0, SAVED_INBOX_ROWS),
      groups: inbox.groups.slice(0, SAVED_INBOX_ROWS),
      botSections: inbox.botSections.slice(0, SAVED_INBOX_ROWS), spaces: inbox.spaces.slice(0, 40) };
  } catch (_ignored) {
    return null;
  }
}

export function savedThreadSnapshot(snapshot: ThreadSnapshot): ThreadSnapshot {
  const messages: LiveMessage[] = snapshot.messages.slice(-SAVED_CHAT_MESSAGES).map((message: LiveMessage): LiveMessage => {
    const blocks = message.blocks.map((block: Record<string, Object>): Record<string, Object> => {
      if (block['kind'] !== 'ask' || block['input'] !== 'secret') return block;
      const saved: Record<string, Object> = {};
      for (const key of Object.keys(block)) {
        if (key !== 'credential' && key !== 'answer' && key !== 'detail') saved[key] = block[key];
      }
      return saved;
    });
    const next: LiveMessage = { id: message.id, threadId: message.threadId, role: message.role,
      blocks, createdAt: message.createdAt };
    if (message.seq !== undefined) next.seq = message.seq;
    if (message.botId !== undefined) next.botId = message.botId;
    if (message.runId !== undefined) next.runId = message.runId;
    if (message.callId !== undefined) next.callId = message.callId;
    if (message.author !== undefined) next.author = message.author;
    if (message.replyToMessageId !== undefined) next.replyToMessageId = message.replyToMessageId;
    if (message.replyQuote !== undefined) next.replyQuote = message.replyQuote;
    if (message.replyPreview !== undefined) next.replyPreview = message.replyPreview;
    return next;
  });
  const result: ThreadSnapshot = { threadId: snapshot.threadId, cursor: snapshot.cursor,
    olderCursor: null, messages, run: null, activeRuns: [] };
  if (snapshot.botId !== undefined) result.botId = snapshot.botId;
  if (snapshot.groupId !== undefined) result.groupId = snapshot.groupId;
  if (snapshot.members !== undefined) result.members = snapshot.members;
  return result;
}

/** Block contents stay open-ended, but the collections the chat renders must be records. */
function validBlock(value: Object | null): boolean {
  const block = asRecord(value);
  if (block === null || typeof block['kind'] !== 'string') return false;
  let rows: Object | undefined = undefined;
  if (block['kind'] === 'card') rows = block['lines'];
  else if (block['kind'] === 'choice') rows = block['options'];
  else if (block['kind'] === 'steps') rows = block['steps'];
  else if (block['kind'] === 'ask' && block['actions'] !== undefined) rows = block['actions'];
  else return true;
  return Array.isArray(rows) && (rows as Object[]).every((item: Object): boolean => asRecord(item) !== null);
}

function validAuthor(value: Object | undefined): boolean {
  if (value === undefined) return true;
  const author = asRecord(value);
  return author !== null && typeof author['id'] === 'string' && typeof author['name'] === 'string';
}

function validReply(value: Object | null | undefined): boolean {
  if (value === undefined || value === null) return true;
  const reply = asRecord(value);
  if (reply === null || typeof reply['role'] !== 'string' || typeof reply['text'] !== 'string'
    || !validAuthor(reply['author'])) return false;
  if (reply['attachment'] === undefined) return true;
  const attachment = asRecord(reply['attachment']);
  return attachment !== null && (attachment['kind'] === 'image' || attachment['kind'] === 'file')
    && typeof attachment['name'] === 'string' && typeof attachment['mimeType'] === 'string'
    && typeof attachment['artifactId'] === 'string';
}

export function parseSavedThread(text: string, scope: SavedChatsScope, target: string,
  threadId?: string): ThreadSnapshot | null {
  if (!savedPayloadFits(text)) return null;
  try {
    const data = JSON.parse(text) as Record<string, Object>;
    if (data['key'] !== savedChatsScopeKey(scope, target) || data['version'] !== SAVED_CHATS_VERSION) return null;
    const snapshot = data['snapshot'] as ThreadSnapshot | undefined;
    if (!snapshot || typeof snapshot.threadId !== 'string' || !snapshot.threadId || !Number.isInteger(snapshot.cursor)
      || snapshot.olderCursor !== null || snapshot.run !== null || !Array.isArray(snapshot.activeRuns)
      || snapshot.activeRuns.length !== 0 || !validMembers(snapshot.members)
      || (snapshot.botId !== undefined && typeof snapshot.botId !== 'string')
      || (snapshot.groupId !== undefined && typeof snapshot.groupId !== 'string')
      || savedChatTarget(snapshot.botId ?? '', snapshot.groupId ?? '') !== target
      || (threadId !== undefined && snapshot.threadId !== threadId) || !isRows(snapshot.messages)) return null;
    for (const message of snapshot.messages) {
      if (message.threadId !== snapshot.threadId || typeof message.role !== 'string'
        || typeof message.createdAt !== 'string' || !Array.isArray(message.blocks)
        || !validAuthor(message.author) || !validReply(message.replyPreview)
        || (message.seq !== undefined && !Number.isInteger(message.seq))) return null;
      for (const field of [message.botId, message.runId, message.callId, message.replyToMessageId, message.replyQuote]) {
        if (field !== undefined && typeof field !== 'string') return null;
      }
      if (!message.blocks.every((block: Record<string, Object>): boolean => validBlock(block))) return null;
    }
    return savedThreadSnapshot(snapshot);
  } catch (_ignored) {
    return null;
  }
}
