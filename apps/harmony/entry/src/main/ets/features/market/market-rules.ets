// Market rules (M14): the grouping, the outdated check, the listing-changed recognition and the
// install body. Pure — no device, no network — so the vitest contract suite loads this file as
// TypeScript and replays the same decisions.
import type { MarketCatalogEntryView, MarketListingResultView } from '../../contract/decode-market';
import type { RpcError } from '../../net/errors';

/** contracts' MarketplaceBotSchema category order; the market list groups in it. */
export const MARKET_CATEGORIES: string[] = ['personal', 'engineering', 'sales', 'operations'];

/** The market list's groups, in the contract's category order; an empty category has no group
 *  and a category the server sends that is not in the list is dropped. Within a group the
 *  server's own order stands. */
export function groupCatalogEntries(entries: MarketCatalogEntryView[]): MarketCatalogEntryView[][]
  | null {
  const groups: MarketCatalogEntryView[][] = [];
  for (const category of MARKET_CATEGORIES) {
    const group: MarketCatalogEntryView[] = [];
    for (const entry of entries) {
      if (entry.category === category) {
        group.push(entry);
      }
    }
    if (group.length > 0) {
      groups.push(group);
    }
  }
  return groups;
}

/** The user's bot was made from an older listing: the detail page says a newer version exists. */
export function listingHasNewerVersion(installedVersion: number | null, version: number): boolean {
  return installedVersion !== null && installedVersion < version;
}

/** The listing a detail page may show and act on: only a listing the store holds for the very
 *  slug this page's route asked for. The store keeps the last rows while a read is in flight or
 *  has failed, so every render and every write must pass through this gate — another visit's
 *  listing reads as no data. */
export function listingForSlug(listing: MarketListingResultView | null, listingSlug: string,
  slug: string): MarketListingResultView | null {
  return listing !== null && listingSlug === slug ? listing : null;
}

/** contracts BOT_MARKETPLACE_CHANGED, sent as the error's data.reason on a 412. */
export const MARKETPLACE_CHANGED = 'listing_changed';

/** True for the one 412 an install answers when the listing changed after it was shown. */
export function isMarketplaceChanged(error: RpcError | null): boolean {
  return error !== null && error.status === 412 && error.reason === MARKETPLACE_CHANGED;
}

/** The botMarketplace/install body: the listing shown and the version the page displayed. */
export function installInput(slug: string, version: number): Record<string, Object> {
  const body: Record<string, Object> = {};
  body['slug'] = slug;
  body['version'] = version;
  return body;
}

/** What the detail page's install tap does with its gate inputs — the same decision the
 *  ActionButton's disabled state and onTap make, extracted so tests replay the page's own
 *  path instead of bare RPC calls. `current` is the page's already slug-gated listing
 *  (listingForSlug); a refused version (listingStale) is never sent again. */
export type InstallTapDecision = 'send' | 'open' | 'blocked';

export function installTapDecision(current: MarketListingResultView | null,
  listingStale: boolean): InstallTapDecision {
  if (current === null) {
    return 'blocked';
  }
  if (current.botId !== null) {
    return 'open';
  }
  return listingStale ? 'blocked' : 'send';
}
