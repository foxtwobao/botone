// B01 model workflows against the offline fixture: advanced connection writes, per-model settings,
// serial role writes, bot overrides, CLI and both OAuth boundaries. No real credentials are used.
import { afterEach, beforeAll, beforeEach, describe, expect, it } from '@ohos/hypium';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { app } from '../../../main/ets/app/app-state';
import { initServerStore, switchServer } from '../../../main/ets/net/server-store';
import { clearSessionToken, saveSessionToken, setSelectedSpace } from '../../../main/ets/net/session';
import { getJson, parseJsonObject, postJson } from '../../../main/ets/net/http';
import { queryCache } from '../../../main/ets/query/query-cache';
import { ModelConnectionsStore } from '../../../main/ets/stores/model-connections-store';
import { ModelSettingsStore } from '../../../main/ets/stores/model-settings-store';
import { ModelsPageStore } from '../../../main/ets/stores/models-page-store';
import { ChatModelStore } from '../../../main/ets/stores/chat-model-store';
import { ModelOAuthStore } from '../../../main/ets/stores/model-oauth-store';
import type { ModelOAuthStart } from '../../../main/ets/stores/model-oauth-store';
import type { ModelDefaults } from '../../../main/ets/features/models/model-providers';
import type { ModelHeaderRow } from '../../../main/ets/features/models/connection/header-rows';
import type { ModelRolePatch } from '../../../main/ets/features/models/roles/model-role-rules';
import type { ModelCredentialView, ModelRoleChoice } from '../../../main/ets/contract/decode-models';
import type { ChatModelChoice } from '../../../main/ets/features/models/chat/chat-model-rules';

const BASE = 'http://10.0.2.2:8787';

function defaults(): ModelDefaults {
  return { defaultProvider: null, defaultModel: null };
}

async function script(body: Record<string, Object>): Promise<void> {
  const headers: Record<string, string> = {};
  headers['content-type'] = 'application/json';
  await postJson(`${BASE}/__modelScript`, headers, JSON.stringify(body), 8000, 256 * 1024);
}

async function modelState(): Promise<Record<string, Object>> {
  const response = await getJson(`${BASE}/__modelState`, {}, 8000, 512 * 1024);
  const body = parseJsonObject(response.body);
  if (body !== null) return body;
  const empty: Record<string, Object> = {};
  return empty;
}

function rows(value: Object | undefined): Object[] {
  return value === undefined ? [] : value as Object[];
}

function row(value: Object | undefined): Record<string, Object> {
  return value as Record<string, Object>;
}

function scriptedCredential(id: string, provider: string, modelId: string): Record<string, Object> {
  const credential: Record<string, Object> = {};
  credential['id'] = id;
  credential['provider'] = provider;
  credential['label'] = id;
  credential['modelId'] = modelId;
  credential['hasKey'] = true;
  return credential;
}

async function pause(milliseconds: number): Promise<void> {
  await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, milliseconds); });
}

function oauthInput(onSaved: (credential: ModelCredentialView) => Promise<void>): ModelOAuthStart {
  return {
    provider: 'fake-oauth', modelId: 'fake-oauth-model', label: 'Fake Subscription',
    thinkingLevel: 'high', thinkingLevels: ['low', 'medium', 'high'], makeDefault: true,
    scope: 'account', credentialId: null, onSaved: onSaved,
  };
}

export default function modelAdvancedTest() {
  describe('ModelAdvancedAgainstFixtureServer', () => {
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
    });

    afterEach(async () => {
      await clearSessionToken();
      setSelectedSpace('');
      queryCache.clear();
    });

    it('compatible_connect_sends_protocol_headers_and_enabled_models', 0, async () => {
      const store = new ModelConnectionsStore();
      await store.load();
      store.begin(true, defaults());
      store.chooseProvider('openai-compatible');
      store.edit('baseUrl', 'https://models.example');
      store.edit('apiProtocol', 'responses');
      store.edit('apiKey', 'fake-compatible-key');
      const headers: ModelHeaderRow[] = [{ name: 'X-Fake-Header', value: 'fake-header-value' }];
      store.setHeaderRows(headers);
      await store.probe();
      store.chooseModel('found-a');
      store.toggleModelEnabled('found-b', true);
      expect(store.connectReady).assertTrue();
      expect(await store.connect()).assertTrue();
      const state = await modelState();
      const sent = row(rows(state['connects'])[0]);
      expect(sent['apiProtocol']).assertEqual('responses');
      expect(sent['modelId']).assertEqual('found-a');
      expect((sent['enabledModelIds'] as string[]).join(',')).assertEqual('found-b');
      expect(sent['thinkingLevel']).assertUndefined();
      expect((sent['headerNames'] as string[]).join(',')).assertEqual('X-Fake-Header');
      expect(sent['headerValuesReceived']).assertTrue();
      expect(sent['apiKeyReceived']).assertTrue();
      expect(sent['apiKey']).assertUndefined();
      expect(sent['headers']).assertUndefined();
      const saved = row(rows(state['credentials'])[0]);
      expect((saved['enabledModelIds'] as string[]).join(',')).assertEqual('found-a,found-b');
      expect((saved['headerNames'] as string[]).join(',')).assertEqual('X-Fake-Header');
    });

    it('catalog_connect_sends_routing_ids_and_zero_data_retention', 0, async () => {
      const entry: Record<string, Object> = {};
      entry['provider'] = 'fake-routed';
      entry['id'] = 'routed-model';
      entry['label'] = 'Routed Model';
      entry['providerName'] = 'Routed Provider';
      entry['auth'] = 'api-key';
      entry['routingFields'] = ['accountId', 'gatewayId'];
      entry['dataRetentionControl'] = true;
      entry['thinkingLevels'] = ['low', 'high'];
      const body: Record<string, Object> = {};
      body['catalog'] = [entry];
      await script(body);
      const store = new ModelConnectionsStore();
      await store.load();
      store.begin(true, defaults());
      store.chooseProvider('fake-routed');
      store.thinkingLevel = 'high';
      store.edit('apiKey', 'fake-routed-key');
      store.edit('accountId', 'fake-account');
      store.edit('gatewayId', 'fake-gateway');
      store.setZeroDataRetention(true);
      expect(store.connectReady).assertTrue();
      expect(await store.connect()).assertTrue();
      const sent = row(rows((await modelState())['connects'])[0]);
      expect(sent['accountId']).assertEqual('fake-account');
      expect(sent['gatewayId']).assertEqual('fake-gateway');
      expect(sent['zeroDataRetention']).assertTrue();
      expect(sent['thinkingLevel']).assertEqual('high');
    });

    it('model_settings_save_reload_and_keep_a_failed_dirty_draft', 0, async () => {
      const credential = scriptedCredential('settings-cred', 'openai-compatible', 'settings-model');
      credential['baseUrl'] = 'https://models.example';
      credential['enabledModelIds'] = ['settings-model'];
      const labels: Record<string, Object> = {};
      labels['settings-model'] = 'Settings Model';
      credential['modelLabels'] = labels;
      const levels: Record<string, Object> = {};
      levels['settings-model'] = ['medium', 'high'];
      credential['modelThinkingLevels'] = levels;
      const body: Record<string, Object> = {};
      body['credentials'] = [credential];
      await script(body);
      const store = new ModelSettingsStore();
      store.open('settings-cred', 'settings-model');
      await store.load();
      expect(store.loaded).assertTrue();
      expect(store.error).assertEqual('');
      store.updateText('contextWindow', '131072');
      store.updateText('maxTokens', '2048');
      store.updateImages(true);
      store.updateText('maxImagesPerPrompt', '3');
      store.updateThinking('high');
      expect(store.dirty).assertTrue();
      expect(await store.save()).assertTrue();
      expect(store.notice).assertEqual('Saved.');
      expect(store.dirty).assertFalse();
      let state = await modelState();
      expect(rows(state['settingsWrites']).length).assertEqual(1);
      const saved = row(rows(state['credentials'])[0]);
      const settings = row(row(saved['modelSettings'])['settings-model']);
      expect(settings['contextWindow']).assertEqual(131072);
      expect(settings['maxTokens']).assertEqual(2048);
      expect(settings['images']).assertTrue();
      expect(settings['maxImagesPerPrompt']).assertEqual(3);
      expect(settings['thinkingLevel']).assertEqual('high');
      const failure: Record<string, Object> = {};
      failure['failNextModelSettings'] = true;
      await script(failure);
      store.updateText('maxTokens', '1024');
      expect(await store.save()).assertFalse();
      expect(store.error.indexOf('Fake model settings save failed') >= 0).assertTrue();
      expect(store.fields.maxTokens).assertEqual('1024');
      expect(store.dirty).assertTrue();
      store.updateText('maxTokens', '131072');
      expect(await store.save()).assertFalse();
      expect(store.validationError().indexOf('below the context') >= 0).assertTrue();
      state = await modelState();
      expect(rows(state['settingsWrites']).length).assertEqual(2);
    });

    it('role_fallback_writes_are_serial_and_a_failure_restores_confirmed_rows', 0, async () => {
      const credential = scriptedCredential('role-cred', 'fake-provider', 'fake-model');
      const body: Record<string, Object> = {};
      body['credentials'] = [credential];
      await script(body);
      const page = new ModelsPageStore();
      page.configure();
      await page.load();
      expect(page.error).assertEqual('');
      const controller = page.roleController('main');
      await controller.load();
      const primary: ModelRoleChoice = {
        provider: 'fake-provider', modelId: 'fake-model', credentialId: 'role-cred', thinkingLevel: 'high',
      };
      const backup: ModelRoleChoice = {
        provider: 'fake-provider', modelId: 'fake-slow', credentialId: 'role-cred', thinkingLevel: 'low',
      };
      await Promise.all([
        controller.save((): ModelRolePatch => ({ primary: primary })),
        controller.save((): ModelRolePatch => ({ backups: [backup] })),
      ]);
      let state = await modelState();
      expect(rows(state['roleWrites']).length).assertEqual(2);
      expect(state['maxActiveRoleWrites']).assertEqual(1);
      expect(controller.snapshot().settings?.primary?.modelId).assertEqual('fake-model');
      expect(controller.snapshot().settings?.backups[0].modelId).assertEqual('fake-slow');
      const failure: Record<string, Object> = {};
      failure['failNextRole'] = true;
      await script(failure);
      await controller.save((): ModelRolePatch => ({ backups: [] }));
      expect(controller.snapshot().error !== null).assertTrue();
      expect(controller.snapshot().settings?.backups.length).assertEqual(1);
      expect(controller.snapshot().settings?.backups[0].modelId).assertEqual('fake-slow');
      state = await modelState();
      expect(rows(state['roleWrites']).length).assertEqual(3);
    });

    it('chat_model_and_space_default_updates_include_every_nullable_model_field', 0, async () => {
      const first = scriptedCredential('chat-a', 'fake-provider', 'fake-model');
      const second = scriptedCredential('chat-b', 'fake-provider', 'fake-slow');
      const body: Record<string, Object> = {};
      body['credentials'] = [first, second];
      await script(body);
      const store = new ChatModelStore();
      await store.load('bot-2');
      expect(store.loaded).assertTrue();
      expect(store.error).assertEqual('');
      const picked = store.choices.find((choice: ChatModelChoice): boolean =>
        choice.credentialId === 'chat-b' && choice.modelId === 'fake-slow');
      expect(picked !== undefined).assertTrue();
      expect(await store.selectModel(picked!)).assertTrue();
      let updates = rows((await modelState())['botUpdates']);
      let sent = row(updates[updates.length - 1]);
      expect(sent['modelProvider']).assertEqual('fake-provider');
      expect(sent['modelId']).assertEqual('fake-slow');
      expect(sent['modelCredentialId']).assertEqual('chat-b');
      expect(sent['thinkingLevel']).assertNull();
      const spaceDefault = store.choices.find((choice: ChatModelChoice): boolean =>
        choice.credentialId === 'chat-a' && choice.modelId === 'fake-model');
      expect(spaceDefault !== undefined).assertTrue();
      expect(await store.selectModel(spaceDefault!)).assertTrue();
      updates = rows((await modelState())['botUpdates']);
      sent = row(updates[updates.length - 1]);
      expect(sent['modelProvider']).assertNull();
      expect(sent['modelId']).assertNull();
      expect(sent['modelCredentialId']).assertNull();
      expect(sent['thinkingLevel']).assertNull();
      expect(store.bot?.modelProvider).assertNull();
      expect(store.bot?.modelCredentialId).assertNull();
    });

    it('cli_probe_uses_server_models_and_connects_without_a_local_shell_or_key', 0, async () => {
      const store = new ModelConnectionsStore();
      await store.load();
      store.begin(true, defaults());
      store.chooseProvider('fake-cli');
      await store.probeCli();
      expect(store.cliModels.map((model): string => model.id).join(',')).assertEqual('fake-cli-a,fake-cli-b');
      expect(store.modelId).assertEqual('fake-cli-a');
      expect(store.connectReady).assertTrue();
      expect(await store.connect()).assertTrue();
      const sent = row(rows((await modelState())['connects'])[0]);
      expect(sent['provider']).assertEqual('fake-cli');
      expect(sent['cli']).assertTrue();
      expect(sent['apiKeyReceived']).assertFalse();
    });

    it('auth_url_oauth_finishes_only_with_the_server_saved_credential', 0, async () => {
      const mode: Record<string, Object> = {};
      mode['oauthMode'] = 'auth-url';
      await script(mode);
      const oauth = new ModelOAuthStore();
      let saved: ModelCredentialView | null = null;
      const input = oauthInput(async (credential: ModelCredentialView): Promise<void> => { saved = credential; });
      expect(await oauth.start(input)).assertTrue();
      expect(oauth.oauth?.mode).assertEqual('auth-url');
      expect(saved === null).assertTrue();
      oauth.pasteCode = 'fake-code';
      await oauth.submitCode(input);
      expect(oauth.error).assertEqual('');
      expect(oauth.oauth).assertNull();
      expect(saved !== null).assertTrue();
      expect(saved!.id.indexOf('oauth-cred-')).assertEqual(0);
      expect(saved!.authKind).assertEqual('oauth');
      const state = await modelState();
      expect(rows(state['credentials']).length).assertEqual(1);
      expect(rows(state['oauthEvents']).some((event): boolean => row(event)['type'] === 'finish')).assertTrue();
    });

    it('device_oauth_cancel_wakes_polling_and_never_marks_a_local_connection', 0, async () => {
      const oauth = new ModelOAuthStore();
      let saved = false;
      const input = oauthInput(async (_credential: ModelCredentialView): Promise<void> => { saved = true; });
      expect(await oauth.start(input)).assertTrue();
      expect(oauth.oauth?.mode).assertEqual('device-code');
      expect(oauth.pending).assertTrue();
      oauth.cancel('test-cancel');
      expect(oauth.oauth).assertNull();
      expect(oauth.pending).assertFalse();
      await pause(100);
      const state = await modelState();
      const attempts = rows(state['oauthAttempts']);
      expect(attempts.length).assertEqual(1);
      expect(row(attempts[0])['cancelled']).assertTrue();
      expect(saved).assertFalse();
      expect(rows(state['credentials']).length).assertEqual(0);
      expect(rows(state['oauthEvents']).some((event): boolean => row(event)['type'] === 'finish')).assertFalse();
    });
  });
}
