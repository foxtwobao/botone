// MarketStore (M14): the market's two reads (catalog, listing) plus the current listing a detail
// visit holds. It reads through the QueryCache like the roster does, and re-reads on a roster
// signal or on returning to the foreground — the catalog's Added marks come from the roster the
// server folds into each answer (botId), so a roster change can move them. The last rows stay
// painted while a read is in flight or has failed. The wiring holds while any market page holds
// it (counted, the holdRoster shape) and the listeners follow the whole market navigation, not
// one screen; letting go of the last hold also drops the painted rows, so a dead scope's data
// never survives into the next session or Space as an offline fallback.
import { rpc } from '../net/rpc';
import type { RpcContext } from '../net/rpc';
import { RpcError, errorText } from '../net/errors';
import { decodeMarketCatalog, decodeMarketListingResult } from '../contract/decode-market';
import type { MarketCatalogEntryView, MarketListingResultView } from '../contract/decode-market';
import { queryCache } from '../query/query-cache';
import { MARKET_COULD_NOT_LOAD, MARKET_COULD_NOT_LOAD_BOT } from '../i18n/harmony-strings';
import { selectedSpaceId, subscribeSession, subscribeSpaceSelection } from '../net/session';
import { subscribeRoster } from '../realtime/roster';
import { foreground } from '../realtime/foreground';
const EMPTY_INPUT: Record<string, Object> = {};
@ObservedV2
export class MarketStore {
  @Trace entries: MarketCatalogEntryView[] = [];
  @Trace loading: boolean = false;
  @Trace error: string = '';
  @Trace loaded: boolean = false;
  /** The listing the detail page is showing, keyed by the slug it asked for. */
  @Trace listingSlug: string = '';
  @Trace listing: MarketListingResultView | null = null;
  @Trace listingLoading: boolean = false;
  @Trace listingError: string = '';
  /** The server refused the shown version (412 listing_changed) and no read has confirmed a
   *  newer one yet: the detail page must not submit this version again until it clears. */
  @Trace listingStale: boolean = false;
  private requestId: number = 0;
  private listingRequestId: number = 0;
  private holds: number = 0;
  private unlisten: (() => void) | null = null;
  /** Holds the signal + foreground + session catch-up while a market page is on the stack; the
   *  wiring lives for the whole market visit (list covered by detail), and the last release
   *  drops it with the painted rows. */
  start(): void {
    this.holds += 1;
    if (this.unlisten !== null) {
      return;
    }
    const offSession = subscribeSession((): void => {
      // A sign-out (clearSessionToken publishes without a Space claim) leaves no scope to read
      // for; the Space listener covers the switches that do claim one.
      this.reset();
    });
    const offSpace = subscribeSpaceSelection((): void => {
      this.reset();
    });
    const offRoster = subscribeRoster((): void => {
      void this.load();
      void this.reloadListing();
    });
    const offForeground = foreground.subscribe((isForeground: boolean): void => {
      if (isForeground) {
        void this.load();
        void this.reloadListing();
      }
    });
    this.unlisten = (): void => {
      offSession();
      offSpace();
      offRoster();
      offForeground();
    };
  }
  stop(): void {
    if (this.holds > 0) {
      this.holds -= 1;
    }
    if (this.holds === 0 && this.unlisten !== null) {
      this.unlisten();
      this.unlisten = null;
      this.reset();
    }
  }
  /** Test seam: releases every hold (ohosTest cases must not leak one into the next). */
  stopAll(): void {
    while (this.holds > 0) {
      this.stop();
    }
    this.holds = 0;
    if (this.unlisten !== null) {
      this.unlisten();
      this.unlisten = null;
    }
    this.reset();
  }
  reset(): void {
    this.requestId += 1;
    this.listingRequestId += 1;
    this.entries = [];
    this.error = '';
    this.loaded = false;
    this.loading = false;
    this.listingSlug = '';
    this.listing = null;
    this.listingError = '';
    this.listingLoading = false;
    this.listingStale = false;
  }
  /** Marks the held listing refused (the detail page's 412 listing_changed handler): no install
   *  may send its version again until a read confirms a fresh one. */
  markListingStale(): void {
    this.listingStale = true;
  }
  /** Whether the catalog says the user already has this listing's bot. */
  installedBotId(slug: string): string | null {
    for (const entry of this.entries) {
      if (entry.slug === slug) {
        return entry.botId;
      }
    }
    return null;
  }
  async load(): Promise<void> {
    // Phase 1 is single-Space: no selected Space means no session to read for.
    if (!selectedSpaceId()) {
      return;
    }
    const requestId = ++this.requestId;
    this.loading = true;
    this.error = '';
    // Paint what we last saw before the network answers.
    const cached = queryCache.peek('botMarketplace/catalog', EMPTY_INPUT);
    if (cached !== null) {
      const catalog = decodeMarketCatalog(cached);
      if (catalog !== null) {
        this.entries = catalog;
      }
    }
    try {
      const value = await queryCache.read('botMarketplace/catalog', EMPTY_INPUT,
        (context: RpcContext): Promise<Object> =>
          rpc('botMarketplace/catalog', EMPTY_INPUT, { context: context }));
      if (requestId !== this.requestId || value === null) {
        return;
      }
      const catalog = decodeMarketCatalog(value);
      if (catalog === null) {
        throw new RpcError('Unexpected response from the server');
      }
      this.entries = catalog;
      this.loaded = true;
    } catch (err) {
      if (requestId !== this.requestId) {
        return;
      }
      const error = err instanceof RpcError ? err as RpcError : null;
      // A 401 already cleared the session; the session listener owns the screen now.
      if (error !== null && error.status === 401) {
        return;
      }
      this.error = errorText(error, MARKET_COULD_NOT_LOAD);
    } finally {
      if (requestId === this.requestId) {
        this.loading = false;
      }
    }
  }
  /** The catalog read's failure copy; empty while the last rows are worth showing. */
  async loadListing(slug: string): Promise<void> {
    if (!selectedSpaceId()) {
      return;
    }
    const requestId = ++this.listingRequestId;
    this.listingLoading = true;
    this.listingError = '';
    // A different visit than the one on screen: the old listing stops being shown at once, so
    // no render and no write can act on it while this read is in flight or has failed. Its
    // refusal (listingStale) dies with it — the new read starts without one.
    if (this.listingSlug !== slug) {
      this.listingSlug = slug;
      this.listing = null;
      this.listingStale = false;
    }
    const input: Record<string, Object> = {};
    input['slug'] = slug;
    try {
      const value = await queryCache.read('botMarketplace/get', input,
        (context: RpcContext): Promise<Object> =>
          rpc('botMarketplace/get', input, { context: context }));
      if (requestId !== this.listingRequestId || value === null) {
        return;
      }
      const listing = decodeMarketListingResult(value);
      if (listing === null) {
        throw new RpcError('Unexpected response from the server');
      }
      this.listing = listing;
      // Only a read that answered lifts the refusal: a failed one leaves the shown version
      // unconfirmed, so the page keeps it un-submittable.
      this.listingStale = false;
    } catch (err) {
      if (requestId !== this.listingRequestId) {
        return;
      }
      const error = err instanceof RpcError ? err as RpcError : null;
      if (error !== null && error.status === 401) {
        return;
      }
      // The server's own copy travels (a missing slug says "No bot has that slug.");
      // a transport failure becomes the local copy.
      this.listingError = errorText(error, MARKET_COULD_NOT_LOAD_BOT);
    } finally {
      if (requestId === this.listingRequestId) {
        this.listingLoading = false;
      }
    }
  }
  /** Re-reads the listing this page is showing, after an install or a changed-listing refusal. */
  private async reloadListing(): Promise<void> {
    if (this.listingSlug) {
      await this.loadListing(this.listingSlug);
    }
  }
}
export const marketStore: MarketStore = new MarketStore();
