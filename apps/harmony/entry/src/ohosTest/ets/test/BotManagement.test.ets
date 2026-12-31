// B06a bot-management controllers against the strict offline fixture. Every write uses the real
// Space-pinned RPC client and decoders; no UI or mock-module assertions.
import { afterEach, beforeAll, beforeEach, describe, expect, it } from '@ohos/hypium';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { app } from '../../../main/ets/app/app-state';
import { initServerStore, switchServer } from '../../../main/ets/net/server-store';
import { clearSessionToken, saveSessionToken, setSelectedSpace } from '../../../main/ets/net/session';
import { getJson, parseJsonObject, postJson } from '../../../main/ets/net/http';
import { asRecord } from '../../../main/ets/contract/decode';
import { rpc } from '../../../main/ets/net/rpc';
import { queryCache } from '../../../main/ets/query/query-cache';
import { rosterStore } from '../../../main/ets/stores/roster-store';
import { rosterChatTitle } from '../../../main/ets/stores/roster-projection';
import { BotManagementStore } from '../../../main/ets/features/bots/bot-management-store';
import type { MemoryDocumentView } from '../../../main/ets/contract/decode-bots';
import { CreationLock } from '../../../main/ets/query/save-controller';
import {
  applyModelToDraft,
  botSettingsDraft,
  botSettingsUpdate,
  draftUpdateBody,
  visibleMemoryDocuments,
  withBotThinking,
} from '../../../main/ets/features/bots/bot-settings-rules';
import type { BotSettingsDraft } from '../../../main/ets/features/bots/bot-settings-rules';
import { loadServerBotAvatar } from '../../../main/ets/features/bots/bot-avatar-image';
import { cancelFocusPrompt } from '../../../main/ets/thread/focus-prompt';

const BASE = 'http://10.0.2.2:8787';

interface BotControlInput {
  emptyRoster?: boolean;
  needsModel?: boolean;
  overrides?: string[];
  emailBotId?: string;
  emailAddress?: string | null;
}

interface AccessMemberWrite {
  userId: string;
  role: string;
}

function context(): Context {
  return abilityDelegatorRegistry.getAbilityDelegator().getAppContext().getApplicationContext();
}

async function control(path: string, body: Object): Promise<void> {
  const response = await postJson(`${BASE}${path}`, {}, JSON.stringify(body), 8000, 65536);
  expect(response.status).assertEqual(200);
}

async function botState(): Promise<Record<string, Object>> {
  const response = await getJson(`${BASE}/__bots`, {}, 8000, 4 * 1024 * 1024);
  expect(response.status).assertEqual(200);
  return asRecord(parseJsonObject(response.body)) ?? {};
}

async function requestRows(path: string): Promise<Record<string, Object>[]> {
  const response = await getJson(`${BASE}/__requests`, {}, 8000, 4 * 1024 * 1024);
  const body = parseJsonObject(response.body);
  const rows: Record<string, Object>[] = [];
  if (body !== null && Array.isArray(body['requests'])) {
    for (const item of body['requests'] as Object[]) {
      const row = asRecord(item);
      if (row !== null && row['path'] === path) rows.push(row);
    }
  }
  return rows;
}

export default function botManagementTest() {
  describe('BotManagementAgainstFixtureServer', () => {
    beforeAll(async () => {
      app.detach();
      await initServerStore(context());
      await switchServer(BASE, {});
    });

    beforeEach(async () => {
      await getJson(`${BASE}/__reset`, {}, 8000, 64 * 1024);
      await saveSessionToken('fake-token');
      setSelectedSpace('space-fake');
      queryCache.clear();
      rosterStore.reset();
    });

    afterEach(async () => {
      await clearSessionToken();
      setSelectedSpace('');
      queryCache.clear();
      cancelFocusPrompt();
      rosterStore.reset();
    });

    it('checks_the_first_bot_model_gate_and_creates_a_real_bot', 0, async () => {
      const store = new BotManagementStore('space-fake');
      const initial = await store.firstBotGate('space-fake');
      expect(initial.bots.length).assertEqual(2);
      expect(initial.needsModel).assertFalse();
      expect(initial.botsLocked).assertFalse();
      expect(initial.avatarSet).assertEqual('organic');

      const emptyRoster: BotControlInput = { emptyRoster: true };
      await control('/__botControl', emptyRoster);
      const needsModel: BotControlInput = { needsModel: true, overrides: ['models'] };
      await control('/__modelScript', needsModel);
      const gate = await store.firstBotGate('space-fake');
      expect(gate.needsModel).assertTrue();
      expect(gate.modelSpaceId).assertEqual('space-fake');

      await getJson(`${BASE}/__reset`, {}, 8000, 64 * 1024);
      await saveSessionToken('fake-token');
      setSelectedSpace('space-fake');
      const body: Record<string, Object> = {};
      body['name'] = 'Created Bot';
      body['color'] = '#A97EFE::shape_3';
      body['notifyOnFinish'] = true;
      const created = await store.createBot(body);
      expect(created !== null).assertTrue();
      expect(created!.name).assertEqual('Created Bot');
      expect(created!.color).assertEqual('#A97EFE::shape_3');
      const state = await botState();
      const writes = state['writes'] as Object[];
      expect(writes.some((entry): boolean =>
        (entry as Record<string, Object>)['path'] === '/rpc/bots/create')).assertTrue();
    });

    it('loads_profile_and_saves_name_notifications_and_appearance', 0, async () => {
      const store = new BotManagementStore('space-fake');
      await store.loadProfile('bot-1');
      expect(store.bot !== null).assertTrue();
      expect(store.bot!.name).assertEqual('Alpha');
      expect(store.routinesLoaded).assertTrue();
      expect(store.emailLoaded).assertTrue();
      expect(store.email!.domain).assertEqual('example.com');
      const name: Record<string, Object> = {};
      name['name'] = 'Alpha Renamed';
      expect(await store.saveBot('bot-1', name, 'name')).assertTrue();
      const settings: Record<string, Object> = {};
      settings['notifyOnFinish'] = false;
      settings['color'] = '#FF781C::wear_mail.headphones.pilot';
      settings['avatarSet'] = 'graphic';
      settings['autoSpeak'] = true;
      expect(await store.saveBot('bot-1', settings, 'setting')).assertTrue();
      expect(store.bot!.name).assertEqual('Alpha Renamed');
      expect(store.bot!.notifyOnFinish).assertFalse();
      expect(store.bot!.avatarSet).assertEqual('graphic');
      expect(store.bot!.autoSpeak).assertTrue();
    });

    it('model_and_thinking_stay_draft_until_the_shared_save_builder_is_sent', 0, async () => {
      const store = new BotManagementStore('space-fake');
      expect(await store.loadBot('bot-1')).assertTrue();
      const baseline = store.bot!;
      const original = botSettingsDraft(baseline);
      const picked = applyModelToDraft(original, 'fake-provider', 'fake-model', null);
      const draft: BotSettingsDraft = withBotThinking(picked, 'high');
      let state = await botState();
      let updates = await requestRows('/rpc/bots/update');
      expect(updates.length).assertEqual(0);
      const serverBot = (state['bots'] as Object[]).find((entry): boolean =>
        (entry as Record<string, Object>)['id'] === 'bot-1') as Record<string, Object>;
      expect(serverBot['modelProvider'] === null || serverBot['modelProvider'] === undefined).assertTrue();
      expect(baseline.thinkingLevel === null || baseline.thinkingLevel === undefined).assertTrue();

      const body = draftUpdateBody(botSettingsUpdate(baseline, draft));
      expect(await store.saveBot('bot-1', body, 'save')).assertTrue();
      expect(store.bot!.modelProvider).assertEqual('fake-provider');
      expect(store.bot!.modelId).assertEqual('fake-model');
      expect(store.bot!.thinkingLevel).assertEqual('high');
      state = await botState();
      updates = await requestRows('/rpc/bots/update');
      expect(updates.length).assertEqual(1);
      const envelope = parseJsonObject(updates[0]['body'] as string)!;
      const sent = asRecord(envelope['json'])!;
      expect(sent['modelProvider']).assertEqual('fake-provider');
      expect(sent['modelId']).assertEqual('fake-model');
      expect(sent['thinkingLevel']).assertEqual('high');
      const savedServer = (state['bots'] as Object[]).find((entry): boolean =>
        (entry as Record<string, Object>)['id'] === 'bot-1') as Record<string, Object>;
      expect(savedServer['modelProvider']).assertEqual('fake-provider');
      expect(savedServer['thinkingLevel']).assertEqual('high');
    });

    it('failed_save_keeps_the_model_draft_and_reports_the_error', 0, async () => {
      const store = new BotManagementStore('space-fake');
      expect(await store.loadBot('bot-1')).assertTrue();
      const baseline = store.bot!;
      const picked = applyModelToDraft(botSettingsDraft(baseline), 'fake-provider', 'fake-model', null);
      const draft: BotSettingsDraft = withBotThinking(picked, 'high');
      draft.instructions = 'Local draft';
      const body = draftUpdateBody(botSettingsUpdate(baseline, draft));
      const external: Record<string, Object> = {};
      external['botId'] = 'bot-1';
      external['instructions'] = 'External edit';
      external['expectedInstructions'] = baseline.instructions;
      await rpc('bots/update', external);
      expect(await store.saveBot('bot-1', body, 'save')).assertFalse();
      expect(store.actionError.length > 0).assertTrue();
      expect(draft.modelProvider).assertEqual('fake-provider');
      expect(draft.modelId).assertEqual('fake-model');
      expect(draft.thinkingLevel).assertEqual('high');
      expect(draft.instructions).assertEqual('Local draft');
      expect(store.bot!.instructions).assertEqual('External edit');
      expect(store.bot!.modelProvider === null || store.bot!.modelProvider === undefined).assertTrue();
    });

    it('create_lock_covers_the_roster_wait_and_blocks_system_back', 0, async () => {
      const store = new BotManagementStore('space-fake');
      const lock = new CreationLock();
      let calls = 0;
      let rosterStarted: () => void = (): void => {};
      let releaseRoster: () => void = (): void => {};
      const started = new Promise<void>((resolve: () => void): void => { rosterStarted = resolve; });
      const roster = new Promise<void>((resolve: () => void): void => { releaseRoster = resolve; });
      const createAndOpen = async (): Promise<void> => {
        calls += 1;
        const body: Record<string, Object> = {};
        body['name'] = 'Only Once';
        await store.createBot(body);
        rosterStarted();
        await roster;
      };
      const first = lock.run(createAndOpen);
      await started;
      expect(await lock.run(createAndOpen)).assertFalse();
      expect(calls).assertEqual(1);
      expect(lock.pending).assertTrue();
      expect(lock.onBackPressed()).assertTrue();
      const state = await botState();
      const writes = state['writes'] as Object[];
      expect(writes.filter((entry): boolean =>
        (entry as Record<string, Object>)['path'] === '/rpc/bots/create').length).assertEqual(1);
      releaseRoster();
      expect(await first).assertTrue();
      expect(lock.pending).assertFalse();
      expect(lock.onBackPressed()).assertFalse();
    });

    it('loads_and_decodes_an_authenticated_server_avatar', 0, async () => {
      const path = '/api/v1/bot-avatars/space-fake/bot-1/0123456789abcdef0123456789abcdef';
      const pixels = await loadServerBotAvatar(path);
      try {
        const info = await pixels.getImageInfo();
        expect(info.size.width).assertLarger(0);
        expect(info.size.height).assertLarger(0);
      } finally {
        await pixels.release();
      }
    });

    it('duplicates_archives_and_deletes_with_group_preview_and_memory_choice', 0, async () => {
      const store = new BotManagementStore('space-fake');
      const copy = await store.duplicateBot('bot-1');
      expect(copy !== null).assertTrue();
      expect(copy!.name).assertEqual('Alpha copy');
      expect(await store.archiveBot(copy!.id)).assertTrue();
      expect(await store.removalPreview('bot-1') !== null).assertTrue();
      expect(await store.removeBot('bot-1', true) !== null).assertTrue();
      const state = await botState();
      const bots = state['bots'] as Object[];
      expect(bots.some((entry): boolean => (entry as Record<string, Object>)['id'] === 'bot-1')).assertFalse();
      expect((state['memories'] as Record<string, Object>)['bot-1']).assertUndefined();
    });

    it('saves_and_restores_instruction_history_with_preconditions', 0, async () => {
      const store = new BotManagementStore('space-fake');
      await store.loadBot('bot-1');
      const body: Record<string, Object> = {};
      body['instructions'] = 'Use the native preview.';
      body['expectedInstructions'] = 'Be concise and helpful.';
      expect(await store.saveBot('bot-1', body, 'save')).assertTrue();
      expect(store.bot!.instructionHistory.length > 1).assertTrue();
      expect(await store.restoreInstructions('bot-1', 'instructions-bot-1-1', 'Use the native preview.')).assertTrue();
      expect(store.bot!.instructions).assertEqual('Answer briefly.');
    });

    it('adds_completes_reopens_work_and_reviews_memory_suggestions', 0, async () => {
      const store = new BotManagementStore('space-fake');
      await store.loadSettings('bot-1', true);
      expect(store.work.length).assertEqual(2);
      expect(store.memberMemories.length).assertEqual(2);
      expect(store.suggestions.length).assertEqual(1);
      expect(await store.createWorkItem('bot-1', 'Check export output', 'private')).assertTrue();
      expect(store.work[0].title).assertEqual('Check export output');
      expect(await store.setWorkStatus(store.work[0].id, 'done')).assertTrue();
      expect(store.work.some((entry): boolean => entry.title === 'Check export output')).assertFalse();
      expect(await store.setWorkStatus('work-bot-1-2', 'open')).assertTrue();
      expect(store.work[0].status).assertEqual('open');
      const suggestion = store.suggestions[0];
      expect(await store.reviewSuggestion('bot-1', suggestion.id, 'approve', 'Use offline contract tests.')).assertTrue();
      expect(store.suggestions.length).assertEqual(0);
      expect(store.memories.some((entry): boolean => entry.content === 'Use offline contract tests.')).assertTrue();
    });

    it('updates_memory_with_revision_conflicts_and_deletes_notes', 0, async () => {
      const store = new BotManagementStore('space-fake');
      await store.loadMemories('bot-1', true);
      const memberIndex = store.memberMemories.find((entry): boolean => entry.path === 'MEMORY.md') as MemoryDocumentView;
      expect(memberIndex.content).assertEqual('');
      expect(visibleMemoryDocuments(store.memberMemories, true).some(
        (entry): boolean => entry.id === memberIndex.id)).assertTrue();
      const firstPrivate = await store.saveMemory(memberIndex, 'My first private note', memberIndex.revision);
      expect(firstPrivate.kind).assertEqual('saved');
      expect(firstPrivate.document!.scope).assertEqual('member');
      expect(firstPrivate.document!.content).assertEqual('My first private note');
      const note = store.memories.find((entry): boolean => entry.path === 'NOTES.md') as MemoryDocumentView;
      const saved = await store.saveMemory(note, 'Updated memory', note.revision);
      expect(saved.kind).assertEqual('saved');
      expect(saved.document!.revision).assertEqual(2);
      const conflict = await store.saveMemory(note, 'Stale edit', 1);
      expect(conflict.kind).assertEqual('conflict');
      expect(await store.removeMemory(note.id)).assertTrue();
      expect(store.memories.some((entry): boolean => entry.id === note.id)).assertFalse();
    });

    it('changes_access_roles_adds_people_and_distributes_organization_members', 0, async () => {
      const store = new BotManagementStore('space-fake');
      await store.loadAccess('bot-1');
      expect(store.access!.access).assertEqual('space');
      const body: Record<string, Object> = {};
      body['access'] = 'selected';
      const members: AccessMemberWrite[] = [{ userId: 'user-ben', role: 'editor' }];
      body['members'] = members;
      body['expectedUpdatedAt'] = store.access!.updatedAt;
      expect(await store.saveAccess('bot-1', body)).assertTrue();
      expect(store.access!.access).assertEqual('selected');
      expect(store.access!.members[0].name).assertEqual('Ben');
      expect(store.access!.members[0].role).assertEqual('editor');
      expect(await store.distributeBot('bot-1', 'user-cara', store.access!.updatedAt)).assertTrue();
      expect(store.access!.spaceMembers.some((entry): boolean => entry.userId === 'user-cara')).assertTrue();
    });

    it('claims_email_and_updates_recipients', 0, async () => {
      const missingEmail: BotControlInput = { emailBotId: 'bot-1', emailAddress: null };
      await control('/__routineControl', missingEmail);
      const store = new BotManagementStore('space-fake');
      await store.loadEmail('bot-1');
      expect(await store.claimEmail('bot-1', 'alpha-research')).assertTrue();
      expect(store.email!.address).assertEqual('alpha-research@example.com');
      expect(await store.setEmailRecipient('bot-1', 'Ben@Example.COM', true)).assertTrue();
      expect(store.email!.allowedRecipients!.includes('Ben@example.com')).assertTrue();
      expect(await store.setEmailRecipient('bot-1', 'ada@example.com', false)).assertTrue();
      expect(store.email!.allowedRecipients!.includes('ada@example.com')).assertFalse();
    });

    it('exports_markdown_and_manifest_and_clears_the_conversation', 0, async () => {
      const store = new BotManagementStore('space-fake');
      const chat = await store.exportChat('bot-1', false);
      expect(chat !== null).assertTrue();
      expect(chat!.fileName).assertEqual('Alpha.md');
      expect(chat!.markdown.includes('hello')).assertTrue();
      const manifest = asRecord(await store.exportManifest('bot-1'));
      expect(manifest !== null).assertTrue();
      expect(manifest!['version']).assertEqual(1);
      expect(await store.clearConversation('bot-1')).assertTrue();
      const body: Record<string, Object> = {};
      body['botId'] = 'bot-1';
      const snapshot = asRecord(await rpc('threads/get', body));
      expect((snapshot!['messages'] as Object[]).length).assertEqual(0);
    });

    it('renames_a_group_and_reads_the_new_title_from_the_roster', 0, async () => {
      const body: Record<string, Object> = {};
      body['groupId'] = 'group-1';
      body['name'] = 'Renamed Team';
      await rpc('groups/update', body);
      await rosterStore.load();
      expect(rosterChatTitle(rosterStore.rows, '', 'group-1', 'Team')).assertEqual('Renamed Team');
    });
  });
}
