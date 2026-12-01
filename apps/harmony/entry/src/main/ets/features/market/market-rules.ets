// Market rules (M14): the grouping, the outdated check, the listing-changed recognition and the
// install body. Pure — no device, no network — so the vitest contract suite loads this file as
// TypeScript and replays the same decisions.
import type { MarketCatalogEntryView } from '../../contract/decode-market';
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
