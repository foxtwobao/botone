// B02 Files, exact versions and markup replies against the offline fixture server.
import { afterEach, beforeAll, beforeEach, describe, expect, it } from '@ohos/hypium';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { app } from '../../../main/ets/app/app-state';
import { initServerStore, switchServer } from '../../../main/ets/net/server-store';
import { clearSessionToken, saveSessionToken, setSelectedSpace } from '../../../main/ets/net/session';
import { getJson, parseJsonObject, postJson } from '../../../main/ets/net/http';
import { asRecord } from '../../../main/ets/contract/decode';
import { cachedArtifactById, clearArtifactCache } from '../../../main/ets/net/artifact-cache';
import { setConsentPrompt } from '../../../main/ets/net/consent';
import type { ArtifactRef } from '../../../main/ets/net/artifact-cache';
import { ArtifactsStore } from '../../../main/ets/stores/artifacts-store';
import { ArtifactDetailStore } from '../../../main/ets/stores/artifact-detail-store';
import { ImageMarkupModel } from '../../../main/ets/features/artifacts/image-markup-model';
import { sendImageMarkup } from '../../../main/ets/features/artifacts/image-markup-send';

const BASE = 'http://10.0.2.2:8787';

function context(): Context {
  return abilityDelegatorRegistry.getAbilityDelegator().getAppContext().getApplicationContext();
}

interface ArtifactFixtureControl {
  extraCount?: number;
  failDeleteId?: string;
  readDelays?: Record<string, number>;
  hideVersionId?: string;
}

async function control(body: ArtifactFixtureControl): Promise<void> {
  const response = await postJson(`${BASE}/__artifactControl`, {}, JSON.stringify(body), 8000, 65536);
  expect(response.status).assertEqual(200);
}

function jsonBody(body: string): Record<string, Object> {
  return asRecord(parseJsonObject(body)) ?? {};
}

async function artifactState(): Promise<Record<string, Object>> {
  const response = await getJson(`${BASE}/__artifactState`, {}, 8000, 512 * 1024);
  return asRecord(jsonBody(response.body)['json']) ?? {};
}

async function requests(): Promise<Record<string, Object>[]> {
  const response = await getJson(`${BASE}/__requests`, {}, 8000, 512 * 1024);
  const body = jsonBody(response.body);
  return (body['requests'] ?? []) as Record<string, Object>[];
}

async function eventually(condition: () => boolean): Promise<void> {
  const until = Date.now() + 10_000;
  while (!condition()) {
    if (Date.now() > until) throw new Error('Artifact operation did not settle');
    await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 25); });
  }
}

export default function artifactsTest() {
  describe('ArtifactsAgainstFixtureServer', () => {
    beforeAll(async () => {
      app.detach();
      await initServerStore(context());
      await switchServer(BASE, {});
    });

    beforeEach(async () => {
      await getJson(`${BASE}/__reset`, {}, 8000, 64 * 1024);
      await saveSessionToken('fake-token');
      setSelectedSpace('space-fake');
      setConsentPrompt(async (): Promise<boolean> => true);
      clearArtifactCache(context());
    });

    afterEach(async () => {
      setConsentPrompt(null);
      await clearSessionToken();
      setSelectedSpace('');
      clearArtifactCache(context());
    });

    it('lists_filters_and_paginates_real_rpc_pages', 0, async () => {
      await control({ extraCount: 35 });
      const store = new ArtifactsStore();
      await store.load();
      expect(store.items !== null).assertTrue();
      expect(store.items!.length).assertEqual(30);
      expect(!!store.nextCursor).assertTrue();
      await store.loadMore();
      expect(store.items!.length).assertEqual(50);
      expect(store.nextCursor).assertEqual('');
      store.setBot('bot-2');
      await eventually((): boolean => !store.loading && store.items !== null);
      expect(store.filtered.length).assertEqual(1);
      expect(store.filtered[0].name).assertEqual('Beta notes.txt');
      store.setBot('');
      await eventually((): boolean => !store.loading && store.items !== null);
      store.setQuery('Bulk 35');
      await eventually((): boolean => store.filtered.length > 0 && !store.loadingMore);
      expect(store.filtered.length).assertEqual(1);
      expect(store.filtered[0].name).assertEqual('Bulk 35.txt');
      store.setMadeByBots(true);
      await eventually((): boolean => !store.loading && store.items !== null);
      expect(store.items!.some((item): boolean => item.id === 'artifact-upload')).assertFalse();
      expect(store.items!.some((item): boolean => item.id === 'artifact-meeting')).assertTrue();
    });

    it('keeps_a_failed_delete_and_removes_all_versions_after_success', 0, async () => {
      const store = new ArtifactsStore();
      await store.load();
      const item = store.items!.find((row): boolean => row.id === 'artifact-notes-v2');
      expect(item !== undefined).assertTrue();
      await control({ failDeleteId: 'artifact-notes-v2' });
      expect(await store.remove(item!)).assertFalse();
      expect(store.items!.some((row): boolean => row.id === item!.id)).assertTrue();
      expect(store.deleteError.length > 0).assertTrue();
      await control({});
      expect(await store.remove(item!)).assertTrue();
      expect(store.items!.some((row): boolean => row.id === item!.id)).assertFalse();
      const detail = new ArtifactDetailStore();
      detail.hostContext = context();
      detail.open('artifact-notes-v1');
      await detail.load();
      expect(detail.unavailable).assertTrue();
    });

    it('reads_exact_versions_and_a_late_old_response_never_wins', 0, async () => {
      const store = new ArtifactDetailStore();
      store.hostContext = context();
      store.open('artifact-notes-v2');
      await store.load();
      expect(store.versions.length).assertEqual(2);
      expect(store.artifact?.version).assertEqual(2);
      expect(store.preview?.text.includes('version = 2')).assertTrue();
      store.open('artifact-notes-v1', 0, true);
      await store.load();
      expect(store.artifact?.id).assertEqual('artifact-notes-v1');
      expect(store.artifact?.version).assertEqual(1);
      expect(store.preview?.text.includes('Version one')).assertTrue();
      store.open('artifact-notes-v2');
      await store.load();
      expect(store.artifact?.version).assertEqual(2);
      const delays: Record<string, number> = {};
      delays['artifact-notes-v1'] = 300;
      delays['artifact-notes-v2'] = 0;
      await control({ readDelays: delays });
      const old = store.selectVersion('artifact-notes-v1');
      const current = store.selectVersion('artifact-notes-v2');
      await Promise.all([old, current]);
      expect(store.artifact?.id).assertEqual('artifact-notes-v2');
      expect(store.preview?.text.includes('version = 2')).assertTrue();
      await store.selectVersion('artifact-notes-v1');
      expect(store.preview?.text.includes('Version one')).assertTrue();
      await control({ hideVersionId: 'artifact-notes-v1' });
      await store.load();
      expect(store.artifact?.id).assertEqual('artifact-notes-v2');
      expect(store.versions.length).assertEqual(1);
    });

    it('previews_long_text_empty_text_html_and_images_without_bytes_in_state', 0, async () => {
      const store = new ArtifactDetailStore();
      store.hostContext = context();
      store.open('artifact-long');
      await store.load();
      expect(store.preview?.kind).assertEqual('text');
      expect(store.preview!.text.length).assertEqual(100_002);
      expect(store.preview!.text.endsWith('\n…')).assertTrue();
      store.open('artifact-long-markdown');
      await store.load();
      expect(store.preview?.kind).assertEqual('markdown');
      expect(store.preview!.text.length).assertEqual(100_002);
      expect(store.preview!.text.endsWith('\n…')).assertTrue();
      store.open('artifact-long-html');
      await store.load();
      expect(store.artifact!.size > 400_000).assertTrue();
      expect(store.preview?.kind).assertEqual('html');
      expect(store.preview!.text.endsWith('<div id="tail">TAIL</div></body></html>')).assertTrue();
      store.open('artifact-empty');
      await cachedArtifactById(context(), 'artifact-empty', 'text/plain');
      await store.load();
      expect(store.error).assertEqual('');
      expect(store.preview?.text).assertEqual('');
      store.open('artifact-html');
      await store.load();
      expect(store.preview?.kind).assertEqual('html');
      expect(store.preview?.text.includes('https://example.com')).assertTrue();
      store.open('artifact-image');
      await store.load();
      expect(store.preview?.kind).assertEqual('image');
      expect(store.preview!.path.length > 0).assertTrue();
      expect(store.artifact?.size).assertEqual(68);
      store.stop();
    });

    it('markup_sends_original_and_marked_copy_as_a_reply', 0, async () => {
      const model = new ImageMarkupModel();
      model.start([0.1, 0.1]);
      model.extend([0.4, 0.5]);
      model.finish(true);
      model.setNote(0, 'Move this');
      const reference: ArtifactRef = { botId: 'bot-1', groupId: '', artifactId: 'artifact-image', mimeType: 'image/png' };
      expect(await sendImageMarkup(reference, model, 'thread-bot-1-m1', 'thread-bot-1',
        'marked-test', 'send-test', (): boolean => true)).assertTrue();
      const recorded = await requests();
      const sends = recorded.filter((request): boolean => request['path'] === '/rpc/threads/send');
      const body = jsonBody(sends[sends.length - 1]['body'] as string);
      const input = asRecord(body['json'])!;
      const ids = input['artifactIds'] as string[];
      expect(ids.length).assertEqual(2);
      expect(ids[0]).assertEqual('artifact-image');
      expect(ids[1] === 'artifact-image').assertFalse();
      expect(input['replyToMessageId']).assertEqual('thread-bot-1-m1');
      expect(input['text']).assertEqual('1. Move this');
      expect(input['imageHandling']).assertEqual('confirm');
      expect(input['expectedThreadId']).assertEqual('thread-bot-1');
      const marks = recorded.filter((request): boolean => request['path'] === '/rpc/artifacts/markUp');
      const markInput = asRecord(jsonBody(marks[marks.length - 1]['body'] as string)['json'])!;
      expect(markInput['expectedThreadId']).assertEqual('thread-bot-1');
    });

    it('closing_markup_before_send_cleans_the_unsent_copy', 0, async () => {
      const before = (await requests()).filter((request): boolean => request['path'] === '/rpc/threads/send').length;
      const model = new ImageMarkupModel();
      model.setTool('pin');
      model.start([0.2, 0.3]);
      model.finish(true);
      model.setNote(0, 'Pin this');
      const reference: ArtifactRef = { botId: 'bot-1', groupId: '', artifactId: 'artifact-image', mimeType: 'image/png' };
      expect(await sendImageMarkup(reference, model, 'message-1', '', 'cancel-marked', 'cancel-send',
        (): boolean => false)).assertFalse();
      const state = await artifactState();
      const items = state['items'] as Record<string, Object>[];
      expect(items.some((item): boolean => (item['name'] as string).startsWith('Marked '))).assertFalse();
      const after = (await requests()).filter((request): boolean => request['path'] === '/rpc/threads/send').length;
      expect(after).assertEqual(before);
      const all = await requests();
      const marks = all.filter((request): boolean => request['path'] === '/rpc/artifacts/markUp');
      const markInput = asRecord(jsonBody(marks[marks.length - 1]['body'] as string)['json'])!;
      expect(markInput['expectedThreadId']).assertUndefined();
    });
  });
}
