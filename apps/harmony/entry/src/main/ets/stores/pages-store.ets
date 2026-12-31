import { rpc, captureContext } from '../net/rpc';
import { errorText, RpcError } from '../net/errors';
import { contextIsCurrent } from '../query/query-cache';
import { subscribeSpaceChange } from '../realtime/roster';
import { decodePageList, decodePageSummary, type PageSummaryView } from '../contract/decode-pages';
import { sortPagesPinnedFirst } from '../features/pages/page-rules';
import { capturePageScope } from '../features/pages/page-scope';

interface PendingPageWrites {
  inFlight: number;
  latestSuccess: number;
  solePredecessor?: PageSummaryView;
}

/** Keep the first occurrence before sorting: a pin change can move a page past the cursor. */
function uniquePages(items: PageSummaryView[], deleted: Set<string>): PageSummaryView[] {
  const seen: Set<string> = new Set();
  const unique: PageSummaryView[] = [];
  for (const item of items) {
    if (deleted.has(item.id) || seen.has(item.id)) continue;
    seen.add(item.id);
    unique.push(item);
  }
  return unique;
}

@ObservedV2
export class PagesStore {
  @Trace items: PageSummaryView[] = [];
  @Trace botId: string = '';
  @Trace groupId: string = '';
  @Trace loading: boolean = false;
  @Trace loadingMore: boolean = false;
  @Trace error: string = '';
  @Trace actionError: string = '';
  @Trace nextCursor: string = '';
  private scopeGeneration: number = 0;
  private readGeneration: number = 0;
  private writeGeneration: number = 0;
  private currentContext: () => boolean = capturePageScope();
  private pendingWrites: Map<string, PendingPageWrites> = new Map();
  private confirmedDeletes: Set<string> = new Set();
  private spaceId: string = '';
  private offChanges: (() => void) | null = null;

  start(): void {
    if (this.offChanges !== null) return;
    this.offChanges = subscribeSpaceChange((kind: string): void => {
      if (kind !== 'pages') return;
      // The signal starts a fresh read and retires every older snapshot.
      this.confirmedDeletes.clear();
      void this.load(true);
    });
  }

  stop(): void {
    this.offChanges?.();
    this.offChanges = null;
    this.invalidateScope();
  }

  private invalidateScope(): void {
    this.scopeGeneration += 1;
    this.readGeneration += 1;
    this.writeGeneration = 0;
    this.currentContext = capturePageScope();
    this.pendingWrites.clear();
    this.confirmedDeletes.clear();
    this.loading = false;
    this.loadingMore = false;
  }

  setScope(botId: string, groupId: string, spaceId: string): void {
    if (this.botId === botId && this.groupId === groupId && this.spaceId === spaceId) return;
    this.invalidateScope();
    this.botId = botId;
    this.groupId = groupId;
    this.spaceId = spaceId;
    this.items = [];
    this.nextCursor = '';
  }

  /** A refresh supersedes a read, not a write or the component waiting to report its failure. */
  captureScope(): () => boolean {
    if (!this.currentContext()) this.invalidateScope();
    const generation = this.scopeGeneration;
    const current = this.currentContext;
    return (): boolean => generation === this.scopeGeneration && current();
  }

  load(refresh: boolean = false): Promise<void> {
    if (refresh) {
      this.items = [];
      this.nextCursor = '';
    }
    this.error = '';
    return this.read(false);
  }

  async loadMore(): Promise<void> {
    if (!this.nextCursor || this.loading || this.loadingMore) return;
    await this.read(true);
  }

  private async read(more: boolean): Promise<void> {
    const current = this.captureScope();
    const generation = ++this.readGeneration;
    this.loading = !more;
    this.loadingMore = more;
    this.actionError = '';
    try {
      const context = await captureContext(this.spaceId || null);
      if (generation !== this.readGeneration || !contextIsCurrent(context)) return;
      const input: Record<string, Object> = {};
      if (more) input['cursor'] = this.nextCursor;
      if (this.botId) input['botId'] = this.botId;
      if (this.groupId) input['groupId'] = this.groupId;
      const value = await rpc('pages/list', input, { context: context });
      if (generation !== this.readGeneration || !contextIsCurrent(context)) return;
      const page = decodePageList(value);
      if (page === null) throw new RpcError('PAGE_DECODE_FAILED');
      const rows = more ? this.items.concat(page.items) : page.items;
      this.items = sortPagesPinnedFirst(uniquePages(rows, this.confirmedDeletes));
      if (!more) {
        // A cursor page alone cannot confirm that an earlier row is gone.
        for (const id of this.confirmedDeletes) {
          if (!page.items.some((item: PageSummaryView): boolean => item.id === id)) this.confirmedDeletes.delete(id);
        }
      }
      this.nextCursor = page.nextCursor ?? '';
    } catch (err) {
      if (generation !== this.readGeneration || !current()) return;
      if (more) this.actionError = errorText(err);
      else this.error = errorText(err);
    } finally {
      if (generation === this.readGeneration) {
        this.loading = false;
        this.loadingMore = false;
      }
    }
  }

  private beginWrite(pageId: string, start?: PageSummaryView): number {
    let pending = this.pendingWrites.get(pageId);
    if (pending === undefined) {
      pending = { inFlight: 0, latestSuccess: 0, solePredecessor: start };
    }
    pending.inFlight += 1;
    this.pendingWrites.set(pageId, pending);
    return ++this.writeGeneration;
  }

  private finishWrite(pageId: string, ticket: number, success: boolean, startRef?: PageSummaryView): boolean {
    const pending = this.pendingWrites.get(pageId);
    if (pending === undefined) return false;
    pending.inFlight -= 1;
    if (success) pending.latestSuccess = Math.max(pending.latestSuccess, ticket);
    const latest = this.items.find((item: PageSummaryView): boolean => item.id === pageId);
    if (success && startRef !== undefined && latest !== startRef) pending.solePredecessor = undefined;
    const accepted = success && ticket >= pending.latestSuccess;
    if (pending.inFlight === 0) this.pendingWrites.delete(pageId);
    return accepted;
  }

  private async mutate(proc: string, input: Record<string, Object>, pageId: string): Promise<void> {
    const current = this.captureScope();
    const start = this.items.find((item: PageSummaryView): boolean => item.id === pageId);
    const ticket = this.beginWrite(pageId, start);
    try {
      const context = await captureContext(this.spaceId || null);
      if (!current()) {
        this.finishWrite(pageId, ticket, false, start);
        return;
      }
      const value = await rpc(proc, input, { context: context });
      if (!current()) {
        this.finishWrite(pageId, ticket, false, start);
        return;
      }
      if (proc === 'pages/remove') {
        const accepted = this.finishWrite(pageId, ticket, true, start);
        if (!accepted) {
          await this.load();
          return;
        }
        this.confirmedDeletes.add(pageId);
        this.items = this.items.filter((item: PageSummaryView): boolean => item.id !== pageId);
        return;
      }
      const summary = decodePageSummary(value);
      if (summary === null || summary.id !== pageId) throw new RpcError('PAGE_DECODE_FAILED');
      const latest = this.items.find((item: PageSummaryView): boolean => item.id === pageId);
      const accepted = this.finishWrite(pageId, ticket, true, start);
      if (!accepted) {
        if (proc === 'pages/rename' && latest !== undefined && summary.title !== latest.title && !this.loading) {
          await this.load();
        } else if (proc === 'pages/pin' && latest !== undefined && summary.pinned !== latest.pinned && !this.loading) {
          await this.load();
        } else if (latest !== undefined && start !== undefined && latest !== start) {
          return;
        }
        return;
      }
      if (this.loading || start === undefined || latest === undefined || latest !== start) {
        await this.load();
        return;
      }
      const updated = this.items.map((item: PageSummaryView): PageSummaryView => item.id === pageId ? summary : item);
      this.items = proc === 'pages/pin' ? sortPagesPinnedFirst(updated) : updated;
    } catch (err) {
      this.finishWrite(pageId, ticket, false, start);
      if (current()) throw err instanceof Error ? err as Error : new RpcError(String(err));
    }
  }

  rename(pageId: string, title: string): Promise<void> {
    const input: Record<string, Object> = {};
    input['pageId'] = pageId;
    input['title'] = title;
    return this.mutate('pages/rename', input, pageId);
  }

  remove(pageId: string): Promise<void> {
    const input: Record<string, Object> = {};
    input['pageId'] = pageId;
    return this.mutate('pages/remove', input, pageId);
  }

  pin(pageId: string, pinned: boolean): Promise<void> {
    const input: Record<string, Object> = {};
    input['pageId'] = pageId;
    input['pinned'] = pinned;
    return this.mutate('pages/pin', input, pageId);
  }
}
