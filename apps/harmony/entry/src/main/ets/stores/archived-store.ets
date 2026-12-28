// Cross-Space archived bots/groups. Reads pin each Space's own context and never change the app
// selection. Bots and groups fail independently; successful Spaces paint beside a retry notice.
import { captureContext, rpc } from '../net/rpc';
import { RpcError, errorText, isServerUnreachable } from '../net/errors';
import { asRecord, decodeBotList, decodeOk, decodeRows, decodeSpaceSummaries } from '../contract/decode';
import type { BotView, GroupView, SpaceSummaryView } from '../contract/decode';
import { decodeGroupWithMembers } from '../contract/decode-groups';
import { decodeRemovedGroups } from '../contract/decode-bots';
import type { RemovedGroupView } from '../contract/decode-bots';
import { subscribeSession, subscribeSpaceSelection } from '../net/session';
import { subscribeRoster } from '../realtime/roster';
import { foreground } from '../realtime/foreground';
import { queryCache } from '../query/query-cache';
import { t } from '../i18n/i18n';
import { archivedRowKey, mergeArchivedRows, removeArchivedBotInput, restoreArchivedInput,
  blockedArchivedRestores } from '../features/archived/archived-rules';
import type { ArchivedDeletionView, ArchivedRowView, ArchivedSpaceRowsView }
  from '../features/archived/archived-rules';
import { beginBotDeletion, isBotDeletionPending, pendingBotDeletions, subscribeBotDeletion }
  from './bot-deletion-registry';

const EMPTY_INPUT: Record<string, Object> = {};
const DELETE_TIMEOUT_MS = 120000;

function archivedBot(bot: BotView, space: SpaceSummaryView): ArchivedRowView {
  return {
    kind: 'bot', id: bot.id, name: bot.name, preview: bot.preview, updatedAt: bot.updatedAt,
    color: bot.color, spaceId: space.id, spaceName: space.name, memberBotIds: [],
  };
}

function archivedGroup(group: GroupView, space: SpaceSummaryView): ArchivedRowView {
  return {
    kind: 'group', id: group.id, name: group.name, preview: group.preview, updatedAt: group.updatedAt,
    color: '', spaceId: space.id, spaceName: space.name,
    memberBotIds: group.members.map((member): string => member.botId),
  };
}

@ObservedV2
export class ArchivedStore {
  @Trace rows: ArchivedRowView[] = [];
  @Trace loading: boolean = false;
  @Trace error: string = '';
  @Trace offline: boolean = false;
  @Trace loaded: boolean = false;
  @Trace actionPending: boolean = false;
  @Trace actionError: string = '';
  @Trace deleting: ArchivedDeletionView[] = [];
  @Trace deletePreview: ArchivedRowView | null = null;
  @Trace completeSpaces: Set<string> = new Set<string>();
  @Trace spaceCount: number = 0;
  private requestId: number = 0;
  private holds: number = 0;
  private organizationId: string = '';
  private unlisten: (() => void) | null = null;
  private changeListeners: Set<() => void> = new Set();

  subscribeChanges(listener: () => void): () => void {
    this.changeListeners.add(listener);
    return (): void => { this.changeListeners.delete(listener); };
  }

  private notifyChanges(): void {
    for (const listener of this.changeListeners) listener();
  }

  hold(): void {
    this.holds += 1;
    this.start();
  }

  release(): void {
    if (this.holds > 0) this.holds -= 1;
  }

  start(): void {
    if (this.unlisten !== null) return;
    const offSpace = subscribeSpaceSelection((): void => { this.reset(); });
    const offSession = subscribeSession((): void => { this.reset(); });
    const offDeletion = subscribeBotDeletion((): void => { this.notifyChanges(); });
    const offRoster = subscribeRoster((): void => {
      if (this.holds > 0) void this.load(this.organizationId);
    });
    const offForeground = foreground.subscribe((active: boolean): void => {
      if (active && this.holds > 0) void this.load(this.organizationId);
    });
    this.unlisten = (): void => { offSpace(); offSession(); offDeletion(); offRoster(); offForeground(); };
  }

  stop(): void {
    this.unlisten?.();
    this.unlisten = null;
  }

  reset(): void {
    this.requestId += 1;
    this.rows = [];
    this.error = '';
    this.offline = false;
    this.loaded = false;
    this.loading = false;
    this.actionPending = false;
    this.actionError = '';
    this.deleting = [];
    this.deletePreview = null;
    this.completeSpaces = new Set<string>();
    this.spaceCount = 0;
    this.notifyChanges();
  }

  /** Like loadSpace, but preserves whichever of the two lists answered. */
  private async loadSpacePartial(space: SpaceSummaryView): Promise<ArchivedSpaceRowsView> {
    let bots: ArchivedRowView[] | null = null;
    let groups: ArchivedRowView[] | null = null;
    const context = await captureContext(space.id);
    const readBots = async (): Promise<Object | null> => {
      try {
        return await rpc('bots/listArchived', EMPTY_INPUT,
          { context: context, skipSpaceAuthRecovery: true });
      } catch (err) {
        return null;
      }
    };
    const readGroups = async (): Promise<Object | null> => {
      try {
        return await rpc('groups/listArchived', EMPTY_INPUT,
          { context: context, skipSpaceAuthRecovery: true });
      } catch (err) {
        return null;
      }
    };
    const values = await Promise.all([readBots(), readGroups()]);
    if (values[0] !== null) {
      const decoded = decodeBotList(values[0]);
      if (decoded !== null) bots = decoded.map((bot: BotView): ArchivedRowView => archivedBot(bot, space));
    }
    if (values[1] !== null) {
      const decoded = decodeRows(values[1], decodeGroupWithMembers);
      if (decoded !== null) groups = decoded.map((group: GroupView): ArchivedRowView => archivedGroup(group, space));
    }
    return { spaceId: space.id, bots: bots, groups: groups };
  }

  async load(organizationId: string = ''): Promise<boolean> {
    const organizationChanged = this.organizationId !== organizationId;
    if (organizationChanged) {
      this.organizationId = organizationId;
      this.rows = [];
      this.completeSpaces = new Set<string>();
      this.spaceCount = 0;
      this.loaded = false;
      this.actionPending = false;
      this.actionError = '';
      this.deleting = [];
      this.deletePreview = null;
    }
    const requestId = ++this.requestId;
    this.loading = true;
    this.error = '';
    this.offline = false;
    if (organizationChanged) this.notifyChanges();
    try {
      const input: Record<string, Object> = {};
      input['inbox'] = true;
      const navigation = decodeSpaceSummaries(await rpc('spaces/list', input));
      if (requestId !== this.requestId) return false;
      if (navigation === null) throw new RpcError('Unexpected response from the server');
      const visible = navigation.filter((space: SpaceSummaryView): boolean =>
        !organizationId || space.inboxOrganizationId === organizationId);
      this.spaceCount = visible.length;
      if (organizationId && visible.length === 0) throw new RpcError(t('Could not load chats'));
      const loaded: ArchivedSpaceRowsView[] = [];
      let firstError: RpcError | null = null;
      const reads = visible.map((space: SpaceSummaryView): Promise<void> => (async (): Promise<void> => {
        try {
          // This variant throws after retaining no partial lists; use the partial reader below.
          loaded.push(await this.loadSpacePartial(space));
        } catch (err) {
          if (firstError === null) firstError = err instanceof RpcError ? err as RpcError : new RpcError(String(err));
          loaded.push({ spaceId: space.id, bots: null, groups: null });
        }
      })());
      await Promise.all(reads);
      if (requestId !== this.requestId) return false;
      // Promise completion order is not display order: restore the server's Space order.
      const ordered: ArchivedSpaceRowsView[] = [];
      for (const space of visible) {
        const match = loaded.find((entry: ArchivedSpaceRowsView): boolean => entry.spaceId === space.id);
        if (match !== undefined) ordered.push(match);
      }
      const complete = new Set<string>();
      let anyRows = false;
      let failed = false;
      for (const entry of ordered) {
        if (entry.bots !== null && entry.groups !== null) complete.add(entry.spaceId);
        else failed = true;
        if (entry.bots !== null || entry.groups !== null) anyRows = true;
      }
      this.completeSpaces = complete;
      this.rows = mergeArchivedRows(this.rows, ordered);
      this.loaded = anyRows || this.rows.length > 0 || visible.length === 0;
      if (failed) this.error = errorText(firstError, t('Could not load chats'));
      this.notifyChanges();
      return !failed;
    } catch (err) {
      if (requestId !== this.requestId) return false;
      const error = err instanceof RpcError ? err as RpcError : new RpcError(String(err));
      if (error.status === 401 && !organizationId) return false;
      this.error = errorText(error, t('Could not load chats'));
      this.offline = isServerUnreachable(error);
      this.loaded = this.rows.length > 0;
      this.notifyChanges();
      return false;
    } finally {
      if (requestId === this.requestId) this.loading = false;
    }
  }

  isDeleting(row: ArchivedRowView): boolean {
    return isBotDeletionPending(row.id) || this.deletePreview?.id === row.id;
  }

  restoreBlocked(row: ArchivedRowView): boolean {
    const pending = pendingBotDeletions();
    if (this.deletePreview !== null && !pending.some((entry: ArchivedDeletionView): boolean =>
      entry.botId === this.deletePreview!.id)) {
      pending.push({ botId: this.deletePreview.id, spaceId: this.deletePreview.spaceId });
    }
    return blockedArchivedRestores(this.rows, this.completeSpaces, pending).has(archivedRowKey(row));
  }

  async restoreRow(row: ArchivedRowView): Promise<boolean> {
    if (this.actionPending || this.isDeleting(row) || this.restoreBlocked(row)) return false;
    this.actionPending = true;
    this.actionError = '';
    this.requestId += 1;
    try {
      const context = await captureContext(row.spaceId);
      const procedure = row.kind === 'bot' ? 'bots/restore' : 'groups/restore';
      if (!decodeOk(await rpc(procedure, restoreArchivedInput(row),
        { context: context, skipSpaceAuthRecovery: true }))) {
        throw new RpcError('Unexpected response from the server');
      }
      this.rows = this.rows.filter((item: ArchivedRowView): boolean => archivedRowKey(item) !== archivedRowKey(row));
      queryCache.invalidate(procedure);
      queryCache.invalidate('bots/listArchived');
      queryCache.invalidate('groups/listArchived');
      this.notifyChanges();
      return true;
    } catch (err) {
      this.actionError = errorText(err instanceof RpcError ? err as RpcError : null,
        row.kind === 'bot' ? t('Could not restore bot') : t('Could not update chat'));
      return false;
    } finally {
      this.actionPending = false;
    }
  }

  async removalPreview(row: ArchivedRowView): Promise<RemovedGroupView[] | null> {
    try {
      const context = await captureContext(row.spaceId);
      const input: Record<string, Object> = {};
      input['botId'] = row.id;
      return decodeRemovedGroups(await rpc('bots/removePreview', input,
        { context: context, skipSpaceAuthRecovery: true }));
    } catch (err) {
      return null;
    }
  }

  async removeBot(row: ArchivedRowView, deleteMemories: boolean): Promise<boolean> {
    if (row.kind !== 'bot' || isBotDeletionPending(row.id)) return false;
    this.requestId += 1;
    this.actionError = '';
    const finishDeletion = beginBotDeletion(row.id, row.spaceId);
    this.deleting = [...this.deleting, { botId: row.id, spaceId: row.spaceId }];
    this.deletePreview = null;
    this.notifyChanges();
    try {
      const context = await captureContext(row.spaceId);
      const value = asRecord(await rpc('bots/remove', removeArchivedBotInput(row.id, deleteMemories),
        { context: context, skipSpaceAuthRecovery: true, timeoutMs: DELETE_TIMEOUT_MS }));
      if (value === null || value['ok'] !== true) throw new RpcError('Unexpected response from the server');
      const removedGroups: string[] = [];
      const rawGroups = value['removedGroupIds'];
      if (Array.isArray(rawGroups)) {
        for (const id of rawGroups as Object[]) if (typeof id === 'string') removedGroups.push(id as string);
      }
      this.rows = this.rows.filter((item: ArchivedRowView): boolean =>
        archivedRowKey(item) !== archivedRowKey(row)
          && !(item.kind === 'group' && removedGroups.includes(item.id)));
      queryCache.invalidate('bots/listArchived');
      queryCache.invalidate('groups/listArchived');
      this.notifyChanges();
      return true;
    } catch (err) {
      this.actionError = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not delete bot'));
      return false;
    } finally {
      finishDeletion();
      this.deleting = this.deleting.filter((entry: ArchivedDeletionView): boolean => entry.botId !== row.id);
      this.notifyChanges();
    }
  }
}

export const archivedStore: ArchivedStore = new ArchivedStore();
