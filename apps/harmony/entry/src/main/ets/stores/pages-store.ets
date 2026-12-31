import { rpc, captureContext } from '../net/rpc';
import { errorText, RpcError } from '../net/errors';
import { contextIsCurrent } from '../query/query-cache';
import { subscribeSpaceChange } from '../realtime/roster';
import { decodePageList, decodePageSummary, type PageSummaryView } from '../contract/decode-pages';
import { sortPagesPinnedFirst } from '../features/pages/page-rules';
import { capturePageScope } from '../features/pages/page-scope';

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
  /** Counts each full refresh and each row a write replaced, so an older answer cannot undo them. */
  private rowsVersion: number = 0;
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
      this.items = sortPagesPinnedFirst(more ? this.items.concat(page.items) : page.items);
      this.nextCursor = page.nextCursor ?? '';
      if (!more) this.rowsVersion += 1;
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

  /** `row` marks a write answered with the whole row. The server signals first, so a refresh or a
   *  later write that landed meanwhile holds rows newer than that answer describes. */
  private async mutate(proc: string, input: Record<string, Object>, row: boolean,
    apply: (value: Object) => void): Promise<void> {
    const current = this.captureScope();
    const rows = this.rowsVersion;
    try {
      const context = await captureContext(this.spaceId || null);
      if (!current()) return;
      const value = await rpc(proc, input, { context: context });
      if (!current() || (row && rows !== this.rowsVersion)) return;
      apply(value);
      if (row) this.rowsVersion += 1;
    } catch (err) {
      if (current()) throw err instanceof Error ? err as Error : new RpcError(String(err));
    }
  }

  rename(pageId: string, title: string): Promise<void> {
    const input: Record<string, Object> = {};
    input['pageId'] = pageId;
    input['title'] = title;
    return this.mutate('pages/rename', input, true, (value: Object): void => {
      const summary = decodePageSummary(value);
      if (summary === null) throw new RpcError('PAGE_DECODE_FAILED');
      this.items = this.items.map((row: PageSummaryView): PageSummaryView => row.id === pageId ? summary : row);
    });
  }

  remove(pageId: string): Promise<void> {
    const input: Record<string, Object> = {};
    input['pageId'] = pageId;
    return this.mutate('pages/remove', input, false, (): void => {
      this.items = this.items.filter((row: PageSummaryView): boolean => row.id !== pageId);
    });
  }

  pin(pageId: string, pinned: boolean): Promise<void> {
    const input: Record<string, Object> = {};
    input['pageId'] = pageId;
    input['pinned'] = pinned;
    return this.mutate('pages/pin', input, true, (value: Object): void => {
      const summary = decodePageSummary(value);
      if (summary === null) throw new RpcError('PAGE_DECODE_FAILED');
      this.items = sortPagesPinnedFirst(this.items.map((row: PageSummaryView): PageSummaryView =>
        row.id === pageId ? summary : row));
    });
  }
}
