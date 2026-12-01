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
import { activeRosterStream, holdRoster } from '../../../main/ets/realtime/roster';
import { queryCache } from '../../../main/ets/query/query-cache';
import { SaveController } from '../../../main/ets/query/save-controller';
import type { SaveSend } from '../../../main/ets/query/save-controller';
import { rosterStore } from '../../../main/ets/stores/roster-store';
import { marketStore } from '../../../main/ets/stores/market-store';
import { decodeMarketInstallOutput } from '../../../main/ets/contract/decode-market';
import { installInput, installTapDecision, isMarketplaceChanged } from '../../../main/ets/features/market/market-rules';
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
/** The same wait over an async probe (a server-side count fetched over HTTP). */
async function waitForStream(probe: () => Promise<number>, label: string): Promise<void> {
  for (let attempt = 0; attempt < 200; attempt += 1) {
    if ((await probe()) >= 1) {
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
async function signal(type: string): Promise<void> {
  const input: Record<string, Object> = {};
  input['type'] = type;
  await postJson(`${BASE}/__signal`, {}, JSON.stringify(input), 8000, 64 * 1024);
}
/** The fixture server's count of open notifications/subscribe streams, so a test can confirm
 *  the server actually accepted the roster stream and not just that the client object exists. */
async function serverStreamCount(): Promise<number> {
  const response = await getJson(`${BASE}/__state`, {}, 8000, 64 * 1024);
  const body = parseJsonObject(response.body);
  const streams = body === null ? undefined : body['streams'];
  return typeof streams === 'number' ? streams : 0;
}
/** The fixture server's log of botMarketplace/catalog reads, so a leaked listener is caught
 *  by its own re-read rather than by painted data that could predate the release. */
async function marketCatalogCount(): Promise<number> {
  const response = await getJson(`${BASE}/__requests`, {}, 8000, 256 * 1024);
  const body = parseJsonObject(response.body);
  let count = 0;
  if (body !== null) {
    for (const item of body['requests'] as Object[]) {
      const record = item as Record<string, Object>;
      if (record['path'] === '/rpc/botMarketplace/catalog') {
        count += 1;
      }
    }
  }
  return count;
}

/** A SaveController built like MarketBotPage's install one: the same save body (the install
 *  answer is decoded exactly as the page decodes it) and the same onFailed 412 handler (mark
 *  the listing stale, then re-read the same slug). The page's own changed/error copy fields
 *  are UI state, so the test observes the store flags and the controller's error instead. */
function pageInstallController(): SaveController {
  return new SaveController({
    save: async (input: Record<string, Object>, send: SaveSend): Promise<void> => {
      const output = decodeMarketInstallOutput(await send('botMarketplace/install', input));
      if (output === null) {
        throw new RpcError('Unexpected response from the server');
      }
    },
    stale: ['botMarketplace/catalog', 'botMarketplace/get', 'spaces/list'],
    onFailed: (error: RpcError): void => {
      if (isMarketplaceChanged(error)) {
        // The page resets its controller and re-reads the same slug before Retry can run.
        marketStore.markListingStale();
        void marketStore.loadListing(marketStore.listingSlug);
      }
    },
  });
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
    it('a_refused_version_stays_un_submittable_until_a_read_confirms_a_fresh_one', 0, async () => {
      // MarketBotPage's 412 path, replayed through the same pieces the page is built from: the
      // install runs in a SaveController shaped like the page's (same save body, same onFailed
      // handler), and every tap goes through the page's installTapDecision gate — the refusal
      // marks the listing stale (the flag the button's disabled and tap gate read), the
      // same-slug re-read leaves the rows painted, and when THAT re-read fails the version
      // stays un-submittable with the failure visible (Retry's label copy), until a Retry
      // read finally succeeds and unblocks the retry install.
      const body: Record<string, Object> = {};
      body['bump'] = 'topic-watch';
      await control(body);
      await marketStore.loadListing('topic-watch');
      const install = pageInstallController();
      const tap = (): boolean => installTapDecision(
        marketStore.listing !== null && marketStore.listingSlug === 'topic-watch'
          ? marketStore.listing
          : null,
        marketStore.listingStale,
      ) === 'send';
      const shownVersion = (): number => marketStore.listing!.listing.version;
      // The fresh listing's tap sends, and the install refuses with the 412 whose handler is
      // the page's: the flag goes stale and the same-slug re-read runs. The reads are made to
      // fail first so the refusal's own re-read also fails — with a working server the re-read
      // answers within one poll and lifts the gate before this case could observe it (the page
      // legitimately lets it), so the un-submittable window is observed in its failed state.
      expect(tap()).assertTrue();
      const failReads: Record<string, Object> = {};
      failReads['failReads'] = true;
      await control(failReads);
      install.run(installInput('topic-watch', shownVersion() - 1));
      await waitFor((): boolean => !install.pending,
        `the refused install to fail (install.error: ${install.error}, pending: ${install.pending})`);
      expect(install.error.length > 0).assertTrue();
      await waitFor((): boolean => !marketStore.listingLoading && marketStore.listingError !== '',
        'the refusal re-read to fail');
      // The rows are still painted, but the refused version cannot be submitted even though
      // the listing is on screen (the disabled gate, then the tap gate past it).
      expect(marketStore.listing !== null).assertTrue();
      expect(marketStore.listingStale).assertTrue();
      expect(marketStore.listingLoading || marketStore.listingStale).assertTrue();
      expect(tap()).assertFalse();
      // The user taps Retry (the visible retry's handler): the read succeeds, the gate lifts,
      // and only now does the tap send — and the retried install passes the server's check.
      const retryOff: Record<string, Object> = {};
      retryOff['failReads'] = false;
      await control(retryOff);
      await marketStore.loadListing('topic-watch');
      expect(marketStore.listingError).assertEqual('');
      expect(marketStore.listingStale).assertFalse();
      expect(marketStore.listingLoading || marketStore.listingStale).assertFalse();
      const fresh = shownVersion();
      expect(tap()).assertTrue();
      install.reset();
      install.run(installInput('topic-watch', fresh));
      await waitFor((): boolean => !install.pending, 'retry install to finish');
      expect(install.error).assertEqual('');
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
      // The unlinking itself: with the stream held open so a signal truly travels, a roster
      // signal after the release drives no re-read (the request log stays flat) — a leaked
      // listener would read the catalog again here.
      const release = holdRoster();
      try {
        await waitFor((): boolean => activeRosterStream() !== null, 'roster stream open');
        // The server has actually accepted the stream (the fixture counts the client only
        // after it answered the subscribe), so the injected signal below truly travels.
        await waitForStream(serverStreamCount, 'server accepted the roster stream');
        await pause(800);
        const baseline = await marketCatalogCount();
        await signal('roster');
        await pause(800);
        expect(await marketCatalogCount()).assertEqual(baseline);
      } finally {
        release();
      }
      // A session sign-out alone clears through the session listener: no Space claim runs
      // here, so only that listener can reset the held store.
      marketStore.start();
      await marketStore.load();
      expect(marketStore.entries.length > 0).assertTrue();
      await clearSessionToken();
      expect(marketStore.entries.length).assertEqual(0);
      marketStore.stop();
      // Restore the session the suite's afterEach expects.
      await saveSessionToken('fake-token');
      setSelectedSpace('space-fake');
      // A Space switch while the wiring lives clears through the Space listener.
      marketStore.start();
      await marketStore.load();
      expect(marketStore.entries.length > 0).assertTrue();
      setSelectedSpace('space-other');
      expect(marketStore.entries.length).assertEqual(0);
      marketStore.stop();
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
