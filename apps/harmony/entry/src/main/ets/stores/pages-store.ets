import { rpc, captureContext } from '../net/rpc';
import { errorText, RpcError } from '../net/errors';
import { contextIsCurrent } from '../query/query-cache';
import { subscribeSpaceChange } from '../realtime/roster';
import { decodePageList, decodePageSummary, type PageSummaryView } from '../contract/decode-pages';
import { sortPagesPinnedFirst } from '../features/pages/page-rules';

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
  private generation: number = 0;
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
    this.generation += 1;
  }

  setScope(botId: string, groupId: string, spaceId: string): void {
    if (this.botId === botId && this.groupId === groupId && this.spaceId === spaceId) {
      return;
    }
    this.generation += 1;
    this.botId = botId;
    this.groupId = groupId;
    this.spaceId = spaceId;
    this.loading = false;
    this.loadingMore = false;
    this.items = [];
    this.nextCursor = '';
  }

  async load(refresh: boolean = false): Promise<void> {
    const generation = ++this.generation;
    this.loading = true;
    this.loadingMore = false;
    this.actionError = '';
    this.error = '';
    if (refresh) {
      this.items = [];
      this.nextCursor = '';
    }
    try {
      const input: Record<string, Object> = {};
      if (this.botId) input['botId'] = this.botId;
      if (this.groupId) input['groupId'] = this.groupId;
      const context = await captureContext(this.spaceId || null);
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const value = await rpc('pages/list', input, { context: context });
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const page = decodePageList(value as Object);
      if (page === null) throw new RpcError('PAGE_DECODE_FAILED');
      this.items = sortPagesPinnedFirst(page.items);
      this.nextCursor = page.nextCursor ?? '';
    } catch (err) {
      if (generation === this.generation) this.error = errorText(err);
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  async loadMore(): Promise<void> {
    if (!this.nextCursor || this.loading || this.loadingMore) return;
    const generation = ++this.generation;
    this.loadingMore = true;
    this.actionError = '';
    try {
      const input: Record<string, Object> = {};
      input['cursor'] = this.nextCursor;
      if (this.botId) input['botId'] = this.botId;
      if (this.groupId) input['groupId'] = this.groupId;
      const context = await captureContext(this.spaceId || null);
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const value = await rpc('pages/list', input, { context: context });
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const page = decodePageList(value as Object);
      if (page === null) throw new RpcError('PAGE_DECODE_FAILED');
      this.items = sortPagesPinnedFirst(this.items.concat(page.items));
      this.nextCursor = page.nextCursor ?? '';
    } catch (err) {
      if (generation === this.generation) this.actionError = errorText(err);
    } finally {
      if (generation === this.generation) this.loadingMore = false;
    }
  }

  async rename(pageId: string, title: string): Promise<void> {
    const generation = this.generation;
    const context = await captureContext(this.spaceId || null);
    if (generation !== this.generation || !contextIsCurrent(context)) return;
    const input: Record<string, Object> = {};
    input['pageId'] = pageId;
    input['title'] = title;
    const value = await rpc('pages/rename', input, { context: context });
    if (generation !== this.generation || !contextIsCurrent(context)) return;
    const summary = decodePageSummary(value as Object);
    if (summary === null) throw new RpcError('PAGE_DECODE_FAILED');
    this.items = this.items.map((row: PageSummaryView): PageSummaryView => row.id === pageId ? summary : row);
  }

  async remove(pageId: string): Promise<void> {
    const generation = this.generation;
    const context = await captureContext(this.spaceId || null);
    if (generation !== this.generation || !contextIsCurrent(context)) return;
    const input: Record<string, Object> = {};
    input['pageId'] = pageId;
    await rpc('pages/remove', input, { context: context });
    if (generation !== this.generation || !contextIsCurrent(context)) return;
    this.items = this.items.filter((row: PageSummaryView): boolean => row.id !== pageId);
  }

  async pin(pageId: string, pinned: boolean): Promise<void> {
    const generation = this.generation;
    const context = await captureContext(this.spaceId || null);
    if (generation !== this.generation || !contextIsCurrent(context)) return;
    const input: Record<string, Object> = {};
    input['pageId'] = pageId;
    input['pinned'] = pinned;
    const value = await rpc('pages/pin', input, { context: context });
    if (generation !== this.generation || !contextIsCurrent(context)) return;
    const summary = decodePageSummary(value as Object);
    if (summary === null) throw new RpcError('PAGE_DECODE_FAILED');
    this.items = sortPagesPinnedFirst(this.items.map((row: PageSummaryView): PageSummaryView =>
      row.id === pageId ? summary : row));
  }
}
