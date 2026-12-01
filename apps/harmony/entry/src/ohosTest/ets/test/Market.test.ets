// M14 market writes and reads against the fixture server with the REAL rpc, MarketStore and
// RosterStore: the catalog and listing decode, an install is idempotent per slug and lands the
// bot in the roster after the explicit reload, and a bumped listing answers the 412
// listing_changed refusal the market rules recognize. The fixture server and every id here are
// fake probes.
import { afterEach, beforeAll, beforeEach, describe, expect, it } from '@ohos/hypium';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { app } from '../../../main/ets/app/app-state';
import { initServerStore, switchServer } from '../../../main/ets/net/server-store';
import { clearSessionToken, saveSessionToken, setSelectedSpace } from '../../../main/ets/net/session';
import { rpc } from '../../../main/ets/net/rpc';
import { RpcError } from '../../../main/ets/net/errors';
import { getJson, parseJsonObject, postJson } from '../../../main/ets/net/http';
import { queryCache } from '../../../main/ets/query/query-cache';
import { rosterStore } from '../../../main/ets/stores/roster-store';
import { marketStore } from '../../../main/ets/stores/market-store';
import { decodeMarketCatalog, decodeMarketListingResult, decodeMarketInstallOutput } from '../../../main/ets/contract/decode-market';
import { installInput, isMarketplaceChanged } from '../../../main/ets/features/market/market-rules';
const BASE = 'http://10.0.2.2:8787';
function pause(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void): void => {
    setTimeout(resolve, ms);
  });
}
async function waitFor(condition: () => boolean, label: string): Promise<void> {
  for (let attempt = 0; attempt < 200; attempt += 1) {
    if (condition()) {
      return;
    }
    await pause(25);
  }
  throw new Error(`timed out waiting for ${label}`);
}
async function control(body: Record<string, Object>): Promise<void> {
  const headers: Record<string, string> = {};
  headers['content-type'] = 'application/json';
  await postJson(`${BASE}/__marketControl`, headers, JSON.stringify(body), 8000, 64 * 1024);
}
export default function marketTest() {
  describe('MarketAgainstFixtureServer', () => {
    beforeAll(async () => {
      app.detach();
      const context = abilityDelegatorRegistry.getAbilityDelegator().getAppContext().getApplicationContext();
      await initServerStore(context);
      await switchServer(BASE, {});
    });
    beforeEach(async () => {
      await getJson(`${BASE}/__reset`, {}, 8000, 64 * 1024);
      await saveSessionToken('fake-token');
      setSelectedSpace('space-fake');
      queryCache.clear();
      rosterStore.reset();
      marketStore.reset();
    });
    afterEach(async () => {
      await clearSessionToken();
      setSelectedSpace('');
      queryCache.clear();
      rosterStore.reset();
      marketStore.reset();
    });
    it('store_reads_catalog_and_listing', 0, async () => {
      await marketStore.load();
      expect(marketStore.error).assertEqual('');
      expect(marketStore.entries.length).assertEqual(2);
      // Server order inside a group; the seeded pr-reviewer install carries its Added bot.
      expect(marketStore.entries[0].slug).assertEqual('topic-watch');
      expect(marketStore.entries[0].botId).assertNull();
      expect(marketStore.entries[1].slug).assertEqual('pr-reviewer');
      expect(marketStore.entries[1].botId).assertEqual('bot-2');
      await marketStore.loadListing('topic-watch');
      expect(marketStore.listingError).assertEqual('');
      const result = marketStore.listing;
      expect(result !== null).assertTrue();
      expect(result!.listing.id).assertEqual('topic-watch');
      expect(result!.listing.version).assertEqual(2);
      expect(result!.listing.skills.length).assertEqual(1);
      expect(result!.listing.routines.length).assertEqual(1);
      expect(result!.botId).assertNull();
      expect(result!.installedVersion).assertNull();
    });
    it('install_by_shown_version_is_idempotent_and_lands_in_the_roster', 0, async () => {
      await marketStore.loadListing('topic-watch');
      const result = marketStore.listing;
      expect(result !== null).assertTrue();
      const version = result!.listing.version;
      // The same body the page sends (market-rules.installInput).
      const first = decodeMarketInstallOutput(await rpc('botMarketplace/install',
        installInput('topic-watch', version)));
      expect(first !== null).assertTrue();
      expect(first!.created).assertTrue();
      expect(first!.botName).assertEqual('Topic Watch');
      // A second install returns the same bot, created false (the server's idempotency).
      const second = decodeMarketInstallOutput(await rpc('botMarketplace/install',
        installInput('topic-watch', version)));
      expect(second !== null).assertTrue();
      expect(second!.created).assertFalse();
      expect(second!.botId).assertEqual(first!.botId);
      // Install sends no roster signal: the flow reloads the roster itself.
      await rosterStore.load();
      let found = false;
      for (const bot of rosterStore.bots) {
        if (bot.id === first!.botId) {
          found = true;
        }
      }
      expect(found).assertTrue();
      // The get read now answers the install, too.
      await marketStore.loadListing('topic-watch');
      expect(marketStore.listing!.botId).assertEqual(first!.botId);
    });
    it('a_bumped_listing_answers_the_412_listing_changed_refusal', 0, async () => {
      const body: Record<string, Object> = {};
      body['bump'] = 'topic-watch';
      await control(body);
      await marketStore.loadListing('topic-watch');
      const shown = marketStore.listing;
      expect(shown !== null).assertTrue();
      const staleVersion = shown!.listing.version - 1;
      let error: RpcError | null = null;
      try {
        await rpc('botMarketplace/install', installInput('topic-watch', staleVersion));
      } catch (err) {
        error = err instanceof RpcError ? err as RpcError : null;
      }
      expect(error !== null).assertTrue();
      expect(error!.status).assertEqual(412);
      expect(error!.reason).assertEqual('listing_changed');
      expect(isMarketplaceChanged(error)).assertTrue();
    });
    it('the_detail_page_reread_updates_the_version_the_retry_sends', 0, async () => {
      // The 412 flow's guard rail (the page disables install while the re-read runs and the
      // retry sends the refreshed version): bump past the shown version, prove the stale one
      // refuses, re-read like MarketBotPage's onFailed does, and prove the same installInput
      // over the refreshed listing now passes the server's version check.
      const body: Record<string, Object> = {};
      body['bump'] = 'topic-watch';
      await control(body);
      await marketStore.loadListing('topic-watch');
      const stale = marketStore.listing!.listing.version - 1;
      let refused = false;
      try {
        await rpc('botMarketplace/install', installInput('topic-watch', stale));
      } catch (err) {
        refused = err instanceof RpcError && (err as RpcError).status === 412;
      }
      expect(refused).assertTrue();
      // MarketBotPage's refusal handler re-reads before the user can retry.
      await marketStore.loadListing('topic-watch');
      const fresh = marketStore.listing!.listing.version;
      expect(fresh).assertEqual(stale + 1);
      const retried = decodeMarketInstallOutput(await rpc('botMarketplace/install',
        installInput('topic-watch', fresh)));
      expect(retried !== null).assertTrue();
      expect(retried!.created).assertTrue();
    });
    it('the_failed_re_read_clears_the_stale_listing_before_the_retry', 0, async () => {
      // A read failure must not leave the previous visit's listing for the page to act on: the
      // store drops the rows the moment it starts reading a different slug, so the page shows
      // its error branch (with Retry) instead of the stale body.
      await marketStore.loadListing('topic-watch');
      expect(marketStore.listing !== null).assertTrue();
      const body: Record<string, Object> = {};
      body['failReads'] = true;
      await control(body);
      await marketStore.loadListing('pr-reviewer');
      // The old slug's rows are gone the moment the new slug's read started.
      expect(marketStore.listingSlug).assertEqual('pr-reviewer');
      expect(marketStore.listing).assertNull();
      expect(marketStore.listingError !== '').assertTrue();
      const body2: Record<string, Object> = {};
      body2['failReads'] = false;
      await control(body2);
    });
    it('letting_go_of_the_last_hold_drops_the_scope_data', 0, async () => {
      // Leaving the market must not carry the painted rows into the next session or Space:
      // the last stop() unlinks and resets, so nothing survives as an offline fallback.
      marketStore.start();
      await marketStore.load();
      expect(marketStore.entries.length > 0).assertTrue();
      marketStore.stop();
      expect(marketStore.entries.length).assertEqual(0);
      expect(marketStore.loaded).assertFalse();
      // A session change while the wiring lives clears through the listener; releasing then
      // drops nothing new but stays safe.
      marketStore.start();
      await marketStore.load();
      expect(marketStore.entries.length > 0).assertTrue();
      await clearSessionToken();
      setSelectedSpace('');
      expect(marketStore.entries.length).assertEqual(0);
      marketStore.stop();
      expect(marketStore.entries.length).assertEqual(0);
      // Restore the session the suite's afterEach expects.
      await saveSessionToken('fake-token');
      setSelectedSpace('space-fake');
      // A nested hold (list covered by detail) keeps the wiring and the rows alive.
      marketStore.start();
      marketStore.start();
      await marketStore.load();
      expect(marketStore.entries.length > 0).assertTrue();
      marketStore.stop();
      expect(marketStore.entries.length > 0).assertTrue();
      marketStore.stop();
      expect(marketStore.entries.length).assertEqual(0);
      marketStore.stopAll();
    });
  });
}
