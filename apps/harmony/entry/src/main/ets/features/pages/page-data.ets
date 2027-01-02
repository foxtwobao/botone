import { rpc, type RpcContext } from '../../net/rpc';
import { RpcError, errorText } from '../../net/errors';
import { isRetryableError, retryDelayMs } from '../../net/retry';
import { subscribeRpcEvents, type SseEvent, type SseHandle } from '../../net/sse';
import { RequestCancellation } from '../../net/request-cancellation';
import { contextIsCurrent } from '../../query/query-cache';
import { foreground } from '../../realtime/foreground';
import { PageLists, type PageListAnswer, type PageListReadView } from './page-lists';
import { pageSourceAnswer, type PageSourceResult } from './page-bridge-rules';
import { PageSourceFeed, pageSourceErrorOf } from './page-source-feed';

/** One subscription per source (and one for all lists), never a timer that reads data. */
class PageStream {
  private handle: SseHandle | null = null;
  private timer: number = -1;
  private delay: number = 1000;
  private context: RpcContext;
  private proc: string;
  private input: Record<string, Object>;
  private tick: (event: SseEvent) => void;
  private refused: () => void;

  constructor(context: RpcContext, proc: string, input: Record<string, Object>,
    tick: (event: SseEvent) => void, refused: () => void) {
    this.context = context;
    this.proc = proc;
    this.input = input;
    this.tick = tick;
    this.refused = refused;
  }

  open(): void {
    if (this.handle !== null || !foreground.foreground || !contextIsCurrent(this.context)) return;
    const handle = subscribeRpcEvents(this.context.apiBase, this.proc, this.input, this.context.headers,
      (event: SseEvent): void => {
        if (this.handle !== handle || !contextIsCurrent(this.context) || event['type'] !== 'tick') return;
        this.delay = 1000;
        this.tick(event);
      });
    this.handle = handle;
    void handle.done.then((): void => this.ended(handle, null), (err: Object): void => {
      this.ended(handle, err instanceof RpcError ? err : new RpcError('failed'));
    });
  }

  private ended(handle: SseHandle, error: RpcError | null): void {
    if (this.handle !== handle) return;
    this.handle = null;
    if (error !== null && !isRetryableError(error)) {
      this.refused();
      return;
    }
    if (handle.recycled) {
      this.open();
      return;
    }
    this.timer = setTimeout((): void => {
      this.timer = -1;
      this.open();
    }, retryDelayMs(error, this.delay, Math.random()));
    this.delay = Math.min(this.delay * 2, 30000);
  }

  close(): void {
    if (this.timer >= 0) clearTimeout(this.timer);
    this.timer = -1;
    this.handle?.close();
    this.handle = null;
  }
}

/** All reads, writes, and subscriptions are pinned to the viewer and the displayed document. */
export class PageData {
  private context: RpcContext;
  private pageId: string;
  private version: number;
  private lists: PageLists;
  private streams: Map<string, PageStream> = new Map();
  private feeds: Map<string, PageSourceFeed> = new Map();
  private reads: Set<RequestCancellation> = new Set();
  private off: () => void;
  private closed: boolean = false;
  private saves: Promise<void> = Promise.resolve();

  constructor(context: RpcContext, pageId: string, version: number) {
    this.context = context;
    this.pageId = pageId;
    this.version = version;
    this.lists = new PageLists((read: PageListReadView): Promise<Object> => {
      const input = this.input();
      input['sourceId'] = read.sourceId;
      if (read.cursor !== undefined) input['cursor'] = read.cursor;
      return this.read('pages/readCollection', input);
    }, (change: Record<string, Object>): Promise<Object> => {
      const input = this.input();
      input['sourceId'] = change['sourceId'];
      input['change'] = change['change'];
      return rpc('pages/writeCollection', input, { context: this.context });
    }, (err: Object): string => errorText(err instanceof RpcError ? err : null, 'failed'));
    this.off = foreground.subscribe((visible: boolean): void => {
      for (const stream of this.streams.values()) {
        if (visible) stream.open();
        else stream.close();
      }
    });
  }

  private input(): Record<string, Object> {
    const input: Record<string, Object> = {};
    input['pageId'] = this.pageId;
    return input;
  }

  private async read(proc: string, input: Record<string, Object>): Promise<Object> {
    const cancellation = new RequestCancellation();
    this.reads.add(cancellation);
    try {
      return await rpc(proc, input, { context: this.context, cancellation: cancellation });
    } finally {
      this.reads.delete(cancellation);
    }
  }

  private follow(key: string, proc: string, input: Record<string, Object>, tick: (event: SseEvent) => void): void {
    if (this.streams.has(key)) return;
    const stream = new PageStream(this.context, proc, input, tick, (): void => {
      this.streams.delete(key);
    });
    this.streams.set(key, stream);
    stream.open();
  }

  receiveList(message: Object, acted: boolean, answer: PageListAnswer): boolean {
    if (!this.current()) return false;
    if (!this.lists.receive(message, acted, (response: Object): void => {
      if (this.current()) answer(response);
    })) return false;
    this.follow('', 'pages/followCollections', this.input(), (): void => {
      const changed: Record<string, Object> = {};
      changed['type'] = 'rakazo-page:lists-changed';
      answer(changed);
    });
    return true;
  }

  source(id: string, answer: PageListAnswer): void {
    if (!this.current()) return;
    if (!this.feeds.has(id) && this.feeds.size >= 8) {
      answer(pageSourceAnswer(id, null));
      return;
    }
    const feed = this.feeds.get(id) ?? new PageSourceFeed();
    this.feeds.set(id, feed);
    const input = this.input();
    input['version'] = this.version;
    input['sourceId'] = id;
    const refresh = async (manual: boolean): Promise<void> => {
      const sequence = feed.begin(manual, Date.now());
      let result: PageSourceResult;
      try {
        result = await this.read('pages/readSource', input) as PageSourceResult;
      } catch (err) {
        result = { error: pageSourceErrorOf(err instanceof RpcError ? err.code : '') };
      }
      if (feed.finish(sequence, result.error) && this.current() && this.feeds.get(id) === feed) {
        answer(pageSourceAnswer(id, result));
      }
    };
    void refresh(true);
    this.follow(id, 'pages/followSource', input, (event: SseEvent): void => {
      const interval = event['everySeconds'];
      const seconds = typeof interval === 'number' && Number.isInteger(interval) ? Math.max(interval, 15) : 60;
      if (feed.acts(seconds, !foreground.foreground, Date.now())) void refresh(false);
    });
  }

  save(values: Record<string, Object>, report: (ok: boolean) => void): void {
    // Preserve the order of overlapping state patches and let a final save finish on close.
    const input = this.input();
    input['values'] = values;
    this.saves = this.saves.then(async (): Promise<void> => {
      if (!contextIsCurrent(this.context)) return;
      try {
        await rpc('pageReviews/saveState', input, { context: this.context });
        if (this.current()) report(true);
      } catch (err) {
        if (this.current()) report(false);
      }
    });
  }

  current(): boolean {
    return !this.closed && contextIsCurrent(this.context);
  }

  stop(): void {
    this.closed = true;
    this.off();
    for (const stream of this.streams.values()) stream.close();
    for (const read of this.reads) read.cancel();
    this.streams.clear();
    this.feeds.clear();
  }
}
