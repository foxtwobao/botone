// B06b template, market disclosure and cross-Space archive behavior against the strict fixture.
import { afterEach, beforeAll, beforeEach, describe, expect, it } from '@ohos/hypium';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { app } from '../../../main/ets/app/app-state';
import { initServerStore, switchServer } from '../../../main/ets/net/server-store';
import { clearSessionToken, saveSessionToken, selectedSpaceId, setSelectedSpace } from '../../../main/ets/net/session';
import { rpc } from '../../../main/ets/net/rpc';
import { RpcError } from '../../../main/ets/net/errors';
import { getJson, parseJsonObject, postJson } from '../../../main/ets/net/http';
import { asRecord, decodeOk } from '../../../main/ets/contract/decode';
import { queryCache } from '../../../main/ets/query/query-cache';
import { rosterStore } from '../../../main/ets/stores/roster-store';
import { botTemplatesStore, BotTemplateShareStore } from '../../../main/ets/stores/bot-templates-store';
import { archivedStore, ArchivedStore } from '../../../main/ets/stores/archived-store';
import { marketStore } from '../../../main/ets/stores/market-store';
import { templateAppCatalogStore } from '../../../main/ets/stores/template-app-catalog-store';
import { decodeCreatedTemplateBot, decodeBotTemplateShare } from '../../../main/ets/contract/decode-bot-templates';
import { archivedChatRoute } from '../../../main/ets/features/archived/archived-rules';
import { groupBotTemplates, createFromTemplateInput, isBotTemplateChanged,
  shareTemplateInput, templateApps, unshareTemplateInput } from '../../../main/ets/features/bots/templates/bot-template-rules';
import type { ArchivedRowView } from '../../../main/ets/features/archived/archived-rules';
import { answerThreadWrite, runThreadWrite, threadInteractions } from '../../../main/ets/features/chat/thread-write-gate';
import { beginBotDeletion } from '../../../main/ets/stores/bot-deletion-registry';

const BASE = 'http://10.0.2.2:8787';
function pause(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void): void => { setTimeout(resolve, ms); });
}
async function control(path: string, body: Record<string, Object>): Promise<void> {
  const response = await postJson(`${BASE}${path}`, {}, JSON.stringify(body), 8000, 65536);
  expect(response.status).assertEqual(200);
}
async function state(path: string): Promise<Record<string, Object>> {
  const response = await getJson(`${BASE}${path}`, {}, 8000, 4 * 1024 * 1024);
  return asRecord(parseJsonObject(response.body)) ?? {};
}
async function archiveHeld(): Promise<number> {
  const body = await state('/__archiveState');
  return typeof body['held'] === 'number' ? body['held'] as number : 0;
}
async function requestCount(path: string): Promise<number> {
  const body = await state('/__requests');
  const requests = body['requests'] as Object[];
  return requests.filter((value: Object): boolean => {
    const request = value as Record<string, Object>;
    return request['path'] === path;
  }).length;
}
async function spacesHeld(): Promise<number> {
  const body = await state('/__spacesState');
  return typeof body['held'] === 'number' ? body['held'] as number : 0;
}
async function waitForHeld(): Promise<void> {
  for (let attempt = 0; attempt < 200; attempt += 1) {
    if (await archiveHeld() === 1) return;
    await pause(25);
  }
  throw new Error('timed out waiting for the held archive write');
}
async function waitForSpacesHeld(): Promise<void> {
  for (let attempt = 0; attempt < 200; attempt += 1) {
    if (await spacesHeld() === 1) return;
    await pause(25);
  }
  throw new Error('timed out waiting for the held spaces/list read');
}
function findRow(store: ArchivedStore, id: string): ArchivedRowView {
  for (const row of store.rows) if (row.id === id) return row;
  throw new Error(`Missing archived row ${id}`);
}

export default function b06bTest() {
  describe('B06bTemplatesAndArchiveAgainstFixture', () => {
    beforeAll(async () => {
      app.detach();
      const context = abilityDelegatorRegistry.getAbilityDelegator().getAppContext().getApplicationContext();
      await initServerStore(context);
      await switchServer(BASE, {});
    });
    beforeEach(async () => {
      await getJson(`${BASE}/__reset`, {}, 8000, 65536);
      await saveSessionToken('fake-token');
      setSelectedSpace('space-fake');
      queryCache.clear();
      rosterStore.reset();
      botTemplatesStore.stopAll();
      marketStore.stopAll();
      templateAppCatalogStore.reset();
      archivedStore.reset();
    });
    afterEach(async () => {
      const release: Record<string, Object> = {};
      release['release'] = true;
      await control('/__archiveControl', release);
      await control('/__releaseSpacesList', {});
      await clearSessionToken();
      setSelectedSpace('');
      queryCache.clear();
      rosterStore.reset();
      botTemplatesStore.stopAll();
      marketStore.stopAll();
      templateAppCatalogStore.reset();
      archivedStore.reset();
    });

    it('loads_and_groups_the_real_template_seed', 0, async () => {
      expect(await botTemplatesStore.load()).assertTrue();
      expect(botTemplatesStore.templates.length).assertEqual(4);
      const groups = groupBotTemplates(botTemplatesStore.templates);
      expect(groups.length).assertEqual(1);
      expect(groups[0].templates[0].id).assertEqual('morning-briefing');
      const morning = botTemplatesStore.template('morning-briefing');
      expect(morning !== null).assertTrue();
      expect(morning!.skills[0].body.length > 100).assertTrue();
      expect(morning!.routines[0].prompt).assertContain('today');
    });

    it('refuses_a_changed_version_then_creates_with_the_fresh_one_idempotently', 0, async () => {
      await botTemplatesStore.load();
      const shown = botTemplatesStore.template('morning-briefing')!;
      const bump: Record<string, Object> = {};
      bump['bumpTemplate'] = shown.id;
      await control('/__botControl', bump);
      let changed: RpcError | null = null;
      try {
        await rpc('bots/createFromTemplate', createFromTemplateInput(shown.id, shown.version, shown.name));
      } catch (err) {
        changed = err instanceof RpcError ? err as RpcError : null;
      }
      expect(isBotTemplateChanged(changed)).assertTrue();
      await botTemplatesStore.load();
      const fresh = botTemplatesStore.template(shown.id)!;
      expect(fresh.version).assertEqual(shown.version + 1);
      const first = decodeCreatedTemplateBot(await rpc('bots/createFromTemplate',
        createFromTemplateInput(fresh.id, fresh.version, fresh.name)));
      expect(first !== null).assertTrue();
      expect(first!.created).assertTrue();
      const second = decodeCreatedTemplateBot(await rpc('bots/createFromTemplate',
        createFromTemplateInput(fresh.id, fresh.version, fresh.name)));
      expect(second!.created).assertFalse();
      expect(second!.bot.id).assertEqual(first!.bot.id);
    });

    it('shares_for_review_lists_after_approval_and_stops_sharing', 0, async () => {
      const store = new BotTemplateShareStore();
      const botReads = await requestCount('/rpc/bots/get');
      expect(await store.load('bot-1')).assertTrue();
      expect(await requestCount('/rpc/bots/get')).assertEqual(botReads);
      const sharing = store.sharing!;
      const sent = decodeBotTemplateShare(await rpc('bots/shareTemplate',
        shareTemplateInput('bot-1', sharing.fingerprint, 'A concise research helper')));
      expect(sent!.status).assertEqual('pending');
      await store.load('bot-1');
      expect(store.sharing!.latest!.template.summary).assertEqual('A concise research helper');
      const approve: Record<string, Object> = {};
      approve['templateBotId'] = 'bot-1';
      approve['templateStatus'] = 'approved';
      await control('/__botControl', approve);
      await store.load('bot-1');
      expect(store.sharing!.listed).assertTrue();
      await botTemplatesStore.load();
      expect(botTemplatesStore.template('shared-bot-1')!.community).assertTrue();
      expect(decodeOk(await rpc('bots/unshareTemplate', unshareTemplateInput('bot-1')))).assertTrue();
      await store.load('bot-1');
      expect(store.sharing!.latest).assertNull();
      expect(store.sharing!.listed).assertFalse();
      store.reset();
    });

    it('reads_market_configuration_bodies_and_real_connected_apps', 0, async () => {
      await marketStore.loadListing('topic-watch');
      const listing = marketStore.listing!.listing;
      expect(listing.instructions).assertContain('concise weekly digest');
      expect(listing.skills[0].body).assertEqual('skill text');
      expect(listing.routines[0].prompt).assertEqual('Send the digest.');
      expect(await templateAppCatalogStore.load()).assertTrue();
      const catalog = templateAppCatalogStore.catalog;
      const apps = templateApps(listing.apps, catalog, true);
      expect(apps.length).assertEqual(2);
      expect(apps[0].name).assertEqual('Gmail');
      expect(apps[0].connected).assertFalse();
      expect(apps[1].name).assertEqual('Notion');
      expect(apps[1].connected).assertTrue();
    });

    it('merges_cross_space_archives_and_keeps_successes_on_partial_failure', 0, async () => {
      const store = new ArchivedStore();
      expect(await store.load()).assertTrue();
      expect(store.rows.length).assertEqual(3);
      expect(findRow(store, 'bot-3').spaceName).assertEqual('Ada’s Space');
      expect(findRow(store, 'bot-s2').spaceName).assertEqual('Second Space');
      expect(selectedSpaceId()).assertEqual('space-fake');
      const fail: Record<string, Object> = {};
      fail['failSpace'] = 'space-second';
      await control('/__archiveControl', fail);
      expect(await store.load()).assertFalse();
      // A failed refresh keeps that Space's last known rows, exactly like Expo.
      expect(store.rows.length).assertEqual(3);
      expect(findRow(store, 'bot-s2').name).assertEqual('Second Archive');
      const freshPartial = new ArchivedStore();
      expect(await freshPartial.load()).assertFalse();
      expect(freshPartial.rows.length).assertEqual(2);
      expect(findRow(freshPartial, 'bot-3').name).assertEqual('Gamma');
      expect(freshPartial.error).assertEqual('Could not load chats');
      freshPartial.reset();
      fail['failSpace'] = '';
      await control('/__archiveControl', fail);
      expect(await store.load()).assertTrue();
      expect(findRow(store, 'bot-s2').name).assertEqual('Second Archive');
      expect(await store.load('org-second')).assertTrue();
      expect(store.rows.length).assertEqual(1);
      expect(store.rows[0].spaceId).assertEqual('space-second');
      store.reset();
    });

    it('drops_old_organization_rows_on_failure_but_keeps_them_on_same_organization_refresh', 0, async () => {
      const store = new ArchivedStore();
      expect(await store.load('org-home')).assertTrue();
      expect(findRow(store, 'bot-3').spaceId).assertEqual('space-fake');
      const previous = store.rows.length;
      await control('/__failSpacesList', {});
      expect(await store.load('org-home')).assertFalse();
      expect(store.rows.length).assertEqual(previous);
      expect(findRow(store, 'bot-3').spaceId).assertEqual('space-fake');

      await control('/__failSpacesList', {});
      expect(await store.load('org-second')).assertFalse();
      expect(store.rows.length).assertEqual(0);
      expect(store.completeSpaces.size).assertEqual(0);
      expect(store.loaded).assertFalse();
      expect(store.error.length > 0).assertTrue();
      store.reset();
    });

    it('ignores_a_late_previous_organization_response_after_the_next_one_completes', 0, async () => {
      const store = new ArchivedStore();
      await control('/__holdSpacesList', {});
      const first = store.load('org-home');
      await waitForSpacesHeld();
      expect(await store.load('org-second')).assertTrue();
      expect(store.rows.length).assertEqual(1);
      expect(store.rows[0].spaceId).assertEqual('space-second');
      await control('/__releaseSpacesList', {});
      expect(await first).assertFalse();
      expect(store.rows.length).assertEqual(1);
      expect(store.rows[0].id).assertEqual('bot-s2');
      expect(store.rows[0].spaceId).assertEqual('space-second');
      store.reset();
    });

    it('blocks_read_only_card_and_outbox_callbacks_without_leaking_to_normal_chat', 0, async () => {
      const store = new ArchivedStore();
      await store.load('org-second');
      const route = archivedChatRoute(findRow(store, 'bot-s2'));
      const interactions = threadInteractions(route.readOnly === true, false);
      expect(interactions.canAnswer).assertFalse();
      expect(interactions.canReply).assertFalse();
      expect(interactions.canRetry).assertFalse();
      const before = await requestCount('/rpc/threads/answer');
      const input: Record<string, Object> = {};
      input['botId'] = 'bot-s2';
      input['runId'] = 'read-only-run';
      input['messageId'] = 'read-only-ask';
      input['answer'] = 'allow';
      const answer = async (): Promise<boolean> => {
        await rpc('threads/answer', input);
        return true;
      };
      expect(await answerThreadWrite(route.readOnly === true, answer)).assertFalse();
      expect(await requestCount('/rpc/threads/answer')).assertEqual(before);
      let retries = 0;
      runThreadWrite(route.readOnly === true, (): void => { retries += 1; });
      expect(retries).assertEqual(0);

      const consent: Record<string, Object> = {};
      consent['scope'] = 'fake-consent-scope';
      consent['version'] = '2026-11-12';
      consent['keys'] = ['model-key', 'memory-key'];
      await rpc('aiConsent/allow', consent);
      expect(await answerThreadWrite(false, answer)).assertTrue();
      expect(await requestCount('/rpc/threads/answer')).assertEqual(before + 1);
      runThreadWrite(false, (): void => { retries += 1; });
      expect(retries).assertEqual(1);
      store.reset();
    });

    it('blocks_restore_during_an_active_bot_delete_and_restores_after_it_finishes', 0, async () => {
      const store = new ArchivedStore();
      expect(await store.load('org-second')).assertTrue();
      const second = findRow(store, 'bot-s2');
      const before = await requestCount('/rpc/bots/restore');
      const finish = beginBotDeletion('active-bot', 'space-second');
      try {
        setSelectedSpace('space-fake');
        expect(store.restoreBlocked(second)).assertTrue();
        setSelectedSpace('space-second');
        expect(await store.restoreRow(second)).assertFalse();
        expect(await requestCount('/rpc/bots/restore')).assertEqual(before);
      } finally {
        finish();
      }
      expect(store.restoreBlocked(second)).assertFalse();
      expect(await store.restoreRow(second)).assertTrue();
      expect(await requestCount('/rpc/bots/restore')).assertEqual(before + 1);
      store.reset();
    });

    it('uses_read_only_routes_and_single_flights_held_restore_and_delete_writes', 0, async () => {
      const store = new ArchivedStore();
      await store.load();
      const gamma = findRow(store, 'bot-3');
      expect(archivedChatRoute(gamma).readOnly).assertTrue();
      expect(archivedChatRoute(gamma).spaceId).assertEqual('space-fake');
      const hold: Record<string, Object> = {};
      hold['holdSpace'] = 'space-fake';
      await control('/__archiveControl', hold);
      const restoring = store.restoreRow(gamma);
      expect(await store.restoreRow(gamma)).assertFalse();
      await waitForHeld();
      const release: Record<string, Object> = {};
      release['release'] = true;
      await control('/__archiveControl', release);
      expect(await restoring).assertTrue();
      expect(store.rows.some((row: ArchivedRowView): boolean => row.id === gamma.id)).assertFalse();

      await store.load();
      const second = findRow(store, 'bot-s2');
      hold['holdSpace'] = 'space-second';
      await control('/__archiveControl', hold);
      const removing = store.removeBot(second, false);
      expect(await store.removeBot(second, false)).assertFalse();
      await waitForHeld();
      await control('/__archiveControl', release);
      expect(await removing).assertTrue();
      expect(store.rows.some((row: ArchivedRowView): boolean => row.id === second.id)).assertFalse();
      const fixture = await state('/__archiveState');
      const writes = fixture['writes'] as Object[];
      const last = writes[writes.length - 1] as Record<string, Object>;
      expect(last['path']).assertEqual('/rpc/bots/remove');
      expect(last['space']).assertEqual('space-second');
      const input = last['input'] as Record<string, Object>;
      expect(input['deleteMemories']).assertFalse();
      store.reset();
    });

    it('permanently_deletes_with_the_delete_memories_choice', 0, async () => {
      const store = new ArchivedStore();
      await store.load();
      const gamma = findRow(store, 'bot-3');
      expect(await store.removalPreview(gamma) !== null).assertTrue();
      expect(await store.removeBot(gamma, true)).assertTrue();
      expect(store.rows.some((row: ArchivedRowView): boolean => row.id === gamma.id)).assertFalse();
      const fixture = await state('/__bots');
      const writes = fixture['writes'] as Object[];
      const last = writes[writes.length - 1] as Record<string, Object>;
      expect(last['path']).assertEqual('/rpc/bots/remove');
      expect((last['input'] as Record<string, Object>)['deleteMemories']).assertTrue();
      store.reset();
    });
  });
}
