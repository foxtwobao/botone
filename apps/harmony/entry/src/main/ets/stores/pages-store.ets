import { rpc, captureContext } from '../net/rpc';
import { errorText, RpcError } from '../net/errors';
import { contextIsCurrent } from '../query/query-cache';
import { subscribeSpaceChange } from '../realtime/roster';
import { decodePageList, decodePageSummary, type PageSummaryView } from '../contract/decode-pages';
import { sortPagesPinnedFirst } from '../features/pages/page-rules';
import { capturePageScope } from '../features/pages/page-scope';

interface PendingPageWrite {
  start?: PageSummaryView;
  superseded?: PageSummaryView;
}

/** Keep the first occurrence before sorting: a pin change can move a page past the cursor. */
function uniquePages(items: PageSummaryView[]): PageSummaryView[] {
  const seen: Set<string> = new Set();
  const unique: PageSummaryView[] = [];
  for (const item of items) {
    if (seen.has(item.id)) continue;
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
  private pendingWrites: Set<PendingPageWrite> = new Set();
  private spaceId: string = '';
  private offChanges: (() => void) | null = null;

  start(): void {
    if (this.offChanges !== null) return;
    this.offChanges = subscribeSpaceChange((kind: string): void => {
      if (kind === 'pages') void this.load(true);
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
    this.pendingWrites.clear();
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
    const generation = this.scopeGeneration;
    const current = capturePageScope();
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
    const generation = ++this.readGeneration;
    const current = capturePageScope();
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
      this.items = sortPagesPinnedFirst(uniquePages(more ? this.items.concat(page.items) : page.items));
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

  private async mutate(proc: string, input: Record<string, Object>, pageId: string): Promise<void> {
    const current = this.captureScope();
    const start = this.items.find((item: PageSummaryView): boolean => item.id === pageId);
    const pending: PendingPageWrite = { start: start };
    if (proc !== 'pages/remove') this.pendingWrites.add(pending);
    try {
      const context = await captureContext(this.spaceId || null);
      if (!current()) return;
      const value = await rpc(proc, input, { context: context });
      if (!current()) return;
      if (proc === 'pages/remove') {
        this.items = this.items.filter((item: PageSummaryView): boolean => item.id !== pageId);
        return;
      }
      const summary = decodePageSummary(value);
      if (summary === null || summary.id !== pageId) throw new RpcError('PAGE_DECODE_FAILED');
      // A later successful edit may already have started from this write's published row.
      for (const write of this.pendingWrites) {
        if (write === pending) break;
        if (start !== undefined && write.start?.id === pageId && write.start !== start) write.superseded = start;
      }
      const latest = this.items.find((item: PageSummaryView): boolean => item.id === pageId);
      if (this.loading || latest === undefined || latest !== start) {
        const answer = JSON.stringify(summary);
        if (pending.superseded !== undefined && JSON.stringify(pending.superseded) === answer) return;
        if (!this.loading && latest !== undefined && JSON.stringify(latest) === answer) return;
        // A notification can be lost. Do not choose between conflicting snapshots by arrival order.
        await this.load();
        return;
      }
      const updated = this.items.map((item: PageSummaryView): PageSummaryView => item.id === pageId ? summary : item);
      this.items = proc === 'pages/pin' ? sortPagesPinnedFirst(updated) : updated;
    } catch (err) {
      if (current()) throw err instanceof Error ? err as Error : new RpcError(String(err));
    } finally {
      this.pendingWrites.delete(pending);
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
