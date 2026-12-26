import { rpc, captureContext } from '../net/rpc';
import { errorText, RpcError } from '../net/errors';
import { currentScope, requestScope } from '../query/query-cache';
import { subscribeSpaceChange } from '../realtime/roster';
import { decodeArtifactPage } from '../contract/decode-artifacts';
import type { ArtifactView } from '../contract/decode-artifacts';
import { ARTIFACT_PAGE_SIZE, filterArtifacts } from '../features/artifacts/artifact-rules';

@ObservedV2
export class ArtifactsStore {
  @Trace items: ArtifactView[] | null = null;
  @Trace activeBotId: string = '';
  @Trace madeByBots: boolean = false;
  @Trace query: string = '';
  @Trace loading: boolean = false;
  @Trace refreshing: boolean = false;
  @Trace loadingMore: boolean = false;
  @Trace error: string = '';
  @Trace refreshError: string = '';
  @Trace searchPageFailed: boolean = false;
  @Trace deletingId: string = '';
  @Trace deleteError: string = '';
  @Trace nextCursor: string = '';
  private generation: number = 0;
  private loadedPages: number = 1;
  private autoCursor: string = '';
  private offChanges: (() => void) | null = null;

  get filtered(): ArtifactView[] {
    return filterArtifacts(this.items ?? [], this.query, this.activeBotId, this.madeByBots);
  }

  start(): void {
    if (this.offChanges !== null) return;
    this.offChanges = subscribeSpaceChange((kind: string): void => {
      if (kind === 'artifacts') void this.load('live');
    });
  }

  stop(): void {
    this.offChanges?.();
    this.offChanges = null;
    this.generation += 1;
  }

  setBot(botId: string): void {
    if (botId === this.activeBotId) return;
    this.activeBotId = botId;
    void this.load('replace');
  }

  setMadeByBots(value: boolean): void {
    if (value === this.madeByBots) return;
    this.madeByBots = value;
    void this.load('replace');
  }

  setQuery(value: string): void {
    this.query = value;
    this.autoCursor = '';
    this.searchPageFailed = false;
    this.searchAnotherPage();
  }

  refresh(): void {
    if (!this.refreshing) void this.load('refresh');
  }

  retrySearch(): void {
    this.autoCursor = '';
    this.searchPageFailed = false;
    this.searchAnotherPage();
  }

  private input(cursor: string, botId: string, madeByBots: boolean): Record<string, Object> {
    const input: Record<string, Object> = {};
    if (botId) input['botId'] = botId;
    input['madeByBots'] = madeByBots;
    input['limit'] = ARTIFACT_PAGE_SIZE;
    if (cursor) input['cursor'] = cursor;
    return input;
  }

  private async readPage(cursor: string, botId: string, madeByBots: boolean,
    scope: string): Promise<Object> {
    const context = await captureContext();
    const value = await rpc('artifacts/listSpace', this.input(cursor, botId, madeByBots), { context: context });
    if (currentScope() !== scope || requestScope(context) !== scope) {
      throw new RpcError('ARTIFACT_SESSION_CHANGED');
    }
    return value;
  }

  async load(mode: string = 'replace'): Promise<void> {
    const generation = ++this.generation;
    const botId = this.activeBotId;
    const madeByBots = this.madeByBots;
    const scope = currentScope();
    const pageCount = mode === 'live' ? this.loadedPages : 1;
    this.loading = true;
    this.loadingMore = false;
    this.error = '';
    this.autoCursor = '';
    this.searchPageFailed = false;
    if (mode === 'replace') {
      this.loadedPages = 1;
      this.items = null;
      this.nextCursor = '';
      this.refreshError = '';
    }
    if (mode === 'refresh') this.refreshing = true;
    try {
      const nextItems: ArtifactView[] = [];
      let cursor = '';
      let loaded = 0;
      while (loaded < pageCount) {
        const value = await this.readPage(cursor, botId, madeByBots, scope);
        if (generation !== this.generation) return;
        const page = decodeArtifactPage(value);
        if (page === null) throw new RpcError('Unexpected response from the server');
        for (const item of page.items) nextItems.push(item);
        cursor = page.nextCursor ?? '';
        loaded += 1;
        if (!cursor) break;
      }
      if (generation !== this.generation) return;
      this.items = nextItems;
      this.loadedPages = loaded;
      this.nextCursor = cursor;
      this.refreshError = '';
    } catch (err) {
      if (generation !== this.generation) return;
      const message = errorText(err instanceof RpcError ? err as RpcError : new RpcError(String(err)));
      this.error = this.items === null ? message : '';
      this.refreshError = this.items !== null ? message : '';
    } finally {
      if (generation === this.generation) {
        this.loading = false;
        this.refreshing = false;
        this.searchAnotherPage();
      }
    }
  }

  async loadMore(): Promise<void> {
    if (!this.nextCursor || this.loading || this.loadingMore) return;
    const generation = this.generation;
    const cursor = this.nextCursor;
    const botId = this.activeBotId;
    const madeByBots = this.madeByBots;
    const scope = currentScope();
    this.loadingMore = true;
    try {
      const value = await this.readPage(cursor, botId, madeByBots, scope);
      if (generation !== this.generation) return;
      const page = decodeArtifactPage(value);
      if (page === null) throw new RpcError('Unexpected response from the server');
      this.items = (this.items ?? []).concat(page.items);
      this.nextCursor = page.nextCursor ?? '';
      this.loadedPages += 1;
      this.searchPageFailed = false;
    } catch (err) {
      if (generation === this.generation) this.searchPageFailed = true;
    } finally {
      if (generation === this.generation) {
        this.loadingMore = false;
        if (!this.searchPageFailed) this.searchAnotherPage();
      }
    }
  }

  private searchAnotherPage(): void {
    if (this.loading || this.loadingMore || this.searchPageFailed || !this.query.trim()
      || !this.nextCursor || this.items === null || this.filtered.length > 0
      || this.autoCursor === this.nextCursor) return;
    this.autoCursor = this.nextCursor;
    void this.loadMore();
  }

  async remove(item: ArtifactView): Promise<boolean> {
    if (this.deletingId) return false;
    this.deletingId = item.id;
    this.deleteError = '';
    const scope = currentScope();
    try {
      const context = await captureContext();
      const body: Record<string, Object> = {};
      body['artifactId'] = item.id;
      await rpc('artifacts/remove', body, { context: context });
      if (currentScope() !== scope || requestScope(context) !== scope) return false;
      this.items = (this.items ?? []).filter((row: ArtifactView): boolean => row.id !== item.id);
      await this.load('refresh');
      return true;
    } catch (err) {
      this.deleteError = errorText(err instanceof RpcError ? err as RpcError : new RpcError(String(err)));
      return false;
    } finally {
      this.deletingId = '';
    }
  }
}
