// Row writes stay Space-pinned, including a search result or another Space's collapsed row.
import { rpc } from '../../net/rpc';
import type { RpcContext } from '../../net/rpc';
import { captureContext } from '../../net/rpc';
import { RpcError, errorText } from '../../net/errors';
import { currentSessionGeneration, selectedSpaceId } from '../../net/session';
import { queryCache } from '../../query/query-cache';
import { decodeOk } from '../../contract/decode';
import { t } from '../../i18n/i18n';
import { rosterStore } from '../../stores/roster-store';
import { forgetSavedThread } from './saved-chats';
import type { InboxSpaceView, ReorderMove } from './inbox-organization';

export interface ReorderTarget {
  botId: string;
  spaceId: string;
  sectionId: string | null;
}

export type ChatKind = 'bot' | 'group';

function targetBody(kind: ChatKind, id: string): Record<string, Object | null> {
  const body: Record<string, Object | null> = {};
  body[kind === 'bot' ? 'botId' : 'groupId'] = id;
  return body;
}

async function sendInSpace(spaceId: string, proc: string, body: Record<string, Object | null>): Promise<Object> {
  const context: RpcContext = await captureContext(spaceId || selectedSpaceId() || null);
  return await rpc(proc, body, { context, skipSpaceAuthRecovery: true });
}

export class InboxActions {
  private busy: Set<string> = new Set();
  error: string = '';

  private async run(key: string, spaceId: string, proc: string, body: Record<string, Object | null>): Promise<boolean> {
    if (this.busy.has(key)) return false;
    this.busy.add(key);
    this.error = '';
    const session = currentSessionGeneration();
    try {
      const result = await sendInSpace(spaceId, proc, body);
      if ((proc.endsWith('/archive') || proc.endsWith('/remove') && proc !== 'botSections/remove'
        || proc.endsWith('/restore') || proc === 'threads/clear' || proc === 'threads/snooze'
        || proc === 'bots/reorder' || proc.startsWith('threads/mark')) && !decodeOk(result)) {
        throw new RpcError('Unexpected response from the server');
      }
      if (session !== currentSessionGeneration()) return false;
      queryCache.invalidate('spaces/list');
      await rosterStore.load();
      return session === currentSessionGeneration();
    } catch (err) {
      if (session === currentSessionGeneration()) this.error = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not update chat'));
      try { await rosterStore.load(); } catch (_ignored) {}
      return false;
    } finally {
      this.busy.delete(key);
    }
  }

  async update(kind: ChatKind, id: string, spaceId: string, field: string, value: Object | null): Promise<boolean> {
    const body = targetBody(kind, id);
    body[field] = value;
    return await this.run(`${kind}:${id}`, spaceId, `${kind}s/update`, body);
  }

  async read(kind: ChatKind, id: string, spaceId: string, unread: boolean): Promise<boolean> {
    return await this.run(`${kind}:${id}`, spaceId, unread ? 'threads/markUnread' : 'threads/markRead', targetBody(kind, id));
  }

  async archive(kind: ChatKind, id: string, spaceId: string): Promise<boolean> {
    return await this.run(`${kind}:${id}`, spaceId, `${kind}s/archive`, targetBody(kind, id));
  }

  async remove(kind: ChatKind, id: string, spaceId: string): Promise<boolean> {
    const body = targetBody(kind, id);
    if (kind === 'bot') body['deleteMemories'] = false;
    const removed = await this.run(`${kind}:${id}`, spaceId, `${kind}s/remove`, body);
    if (removed && spaceId === selectedSpaceId()) forgetSavedThread(kind === 'bot' ? id : '', kind === 'group' ? id : '');
    return removed;
  }

  async snooze(kind: ChatKind, id: string, spaceId: string, until: string | null): Promise<boolean> {
    const body = targetBody(kind, id);
    body['until'] = until;
    return await this.run(`${kind}:${id}`, spaceId, 'threads/snooze', body);
  }

  async createSection(spaceId: string, name: string, kind?: ChatKind, chatId?: string): Promise<boolean> {
    const body: Record<string, Object> = {};
    body['name'] = name.trim();
    if (kind && chatId) body[kind === 'bot' ? 'botId' : 'groupId'] = chatId;
    return await this.run(`sections:${spaceId}`, spaceId, 'botSections/create', body);
  }

  async renameSection(spaceId: string, sectionId: string, name: string): Promise<boolean> {
    const body: Record<string, Object> = {};
    body['sectionId'] = sectionId;
    body['name'] = name.trim();
    return await this.run(`section:${sectionId}`, spaceId, 'botSections/update', body);
  }

  async deleteSection(spaceId: string, sectionId: string): Promise<boolean> {
    const body: Record<string, Object> = {};
    body['sectionId'] = sectionId;
    return await this.run(`section:${sectionId}`, spaceId, 'botSections/remove', body);
  }

  async reorder(space: InboxSpaceView, move: ReorderMove, target: ReorderTarget): Promise<boolean> {
    const botId = target.botId;
    if (!botId) return false;
    if (move.sectionChanged) {
      if (!await this.update('bot', botId, space.id, 'sectionId', move.sectionId)) return false;
    }
    const changed = move.botIds.some((id: string, index: number): boolean => id !== move.expectedBotIds[index]);
    if (!changed) return true;
    const body: Record<string, Object> = {};
    body['botIds'] = move.botIds;
    body['expectedBotIds'] = move.expectedBotIds;
    return await this.run(`reorder:${space.id}`, space.id, 'bots/reorder', body);
  }

  async restore(botId: string, spaceId: string): Promise<boolean> {
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    return await this.run(`restore:${botId}`, spaceId, 'bots/restore', body);
  }

  async clear(botId: string, spaceId: string): Promise<boolean> {
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    return await this.run(`clear:${botId}`, spaceId, 'threads/clear', body);
  }

}
