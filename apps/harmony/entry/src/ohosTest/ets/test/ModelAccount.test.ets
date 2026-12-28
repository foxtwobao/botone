// B07 model-account HTTP client and store against the offline fixture, including native auth
// headers, Space scoping, recovery, optimistic protocol rollback and per-model limits.
import { afterEach, beforeAll, beforeEach, describe, expect, it } from '@ohos/hypium';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { app } from '../../../main/ets/app/app-state';
import { initServerStore, switchServer, currentApiBase } from '../../../main/ets/net/server-store';
import { clearSessionToken, currentSessionGeneration, loadSessionToken, saveSessionToken,
  setSelectedSpace } from '../../../main/ets/net/session';
import { getJson, parseJsonObject, postJson } from '../../../main/ets/net/http';
import { queryCache } from '../../../main/ets/query/query-cache';
import { modelAccountClient } from '../../../main/ets/features/models/account/model-account-client';
import { modelAccountStore } from '../../../main/ets/stores/model-account-store';
import { incomingShare } from '../../../main/ets/stores/incoming-share-store';
import { modelConnectionsStore } from '../../../main/ets/stores/model-connections-store';
import { modelsPageStore } from '../../../main/ets/stores/models-page-store';
import { modelOAuthStore } from '../../../main/ets/stores/model-oauth-store';
import type { ModelCredentialView } from '../../../main/ets/contract/decode-models';
import { AccountAuthorizationPrompt, AccountAuthorizationReturn, pushModelAccount,
  runErrorPresentation } from '../../../main/ets/features/models/account/account-authorization-recovery';
import type { AccountAuthorizationPromptDeps } from '../../../main/ets/features/models/account/account-authorization-recovery';
import type { ThreadRoute } from '../../../main/ets/features/chat/thread-route';
import type { ModelAccountConfigView, ModelAccountStatusView } from '../../../main/ets/features/models/account/model-account-protocol';
import type { ShareContent } from '../../../main/ets/thread/incoming-share';

const BASE = 'http://10.0.2.2:8787';

async function control(body: Record<string, Object>): Promise<void> {
  const headers: Record<string, string> = {};
  headers['content-type'] = 'application/json';
  await postJson(`${BASE}/__modelAccount`, headers, JSON.stringify(body), 8000, 64 * 1024);
}

async function accountState(): Promise<Record<string, Object>> {
  const response = await getJson(`${BASE}/__modelAccountState`, {}, 8000, 256 * 1024);
  const body = parseJsonObject(response.body);
  if (body === null) throw new Error('Invalid model account fixture state');
  return body;
}

async function loadConnected(): Promise<void> {
  const input: Record<string, Object> = {};
  input['enabled'] = true;
  input['connected'] = true;
  await control(input);
  modelAccountStore.begin('space-fake');
  expect(await modelAccountStore.load()).assertTrue();
  expect(modelAccountStore.status?.connected).assertTrue();
}

async function loadModels(): Promise<ModelCredentialView> {
  modelConnectionsStore.reset('space-fake');
  modelsPageStore.configure('space-fake');
  await modelsPageStore.load();
  const credential = modelConnectionsStore.credentials.find((entry: ModelCredentialView): boolean =>
    entry.id === 'external-fake-account');
  if (credential === undefined) throw new Error('Managed credential was not listed');
  return credential;
}

export default function modelAccountTest() {
  describe('ModelAccountAgainstFixtureServer', () => {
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
      modelAccountStore.reset();
    });

    afterEach(async () => {
      modelAccountStore.reset();
      modelConnectionsStore.cancelInFlight();
      modelOAuthStore.cancel('test-cleanup');
      await clearSessionToken();
      setSelectedSpace('');
      queryCache.clear();
      const ordinary: Record<string, Object> = {};
      ordinary['action'] = 'restoreOrdinary';
      await control(ordinary);
    });

    it('keeps_the_default_deployment_ordinary_and_blocks_an_account_changed_client', 0, async () => {
      const config = await modelAccountClient('space-fake').config();
      expect(config.enabled).assertFalse();
      expect(config.modelAccountOnly === true).assertFalse();
      expect((await modelAccountStore.guard('space-fake')).kind).assertEqual('children');
      const stale = modelAccountClient('space-fake');
      await saveSessionToken('fake-token');
      let rejected = false;
      try {
        await stale.status();
      } catch (err) {
        rejected = err instanceof Error && err.message === 'Account changed';
      }
      expect(rejected).assertTrue();
    });

    it('rejects_an_account_change_during_status_recovery_instead_of_returning_stale_status', 0, async () => {
      const input: Record<string, Object> = {};
      input['enabled'] = true;
      input['connected'] = true;
      input['recovery'] = 'authorization_unknown';
      input['holdNextRecover'] = true;
      await control(input);
      const stale = modelAccountClient('space-fake');
      const reading = stale.status();
      await getJson(`${BASE}/__modelAccountWaitForRecover`, {}, 8000, 64 * 1024);
      await saveSessionToken('fake-token');
      await getJson(`${BASE}/__modelAccountReleaseRecover`, {}, 8000, 64 * 1024);
      let rejected = false;
      try {
        await reading;
      } catch (err) {
        rejected = err instanceof Error && err.message === 'Account changed';
      }
      expect(rejected).assertTrue();
    });

    it('drops_a_limits_response_when_the_session_and_store_change_before_it_returns', 0, async () => {
      await loadConnected();
      const credential = await loadModels();
      modelAccountStore.selectLimitModel(credential, 'managed-a');
      modelAccountStore.editLimit('context', '65536');
      const hold: Record<string, Object> = {};
      hold['holdNextSettings'] = true;
      await control(hold);
      const saving = modelAccountStore.saveLimits(credential, false);
      await getJson(`${BASE}/__modelAccountWaitForSettings`, {}, 8000, 64 * 1024);
      await saveSessionToken('fake-token');
      modelAccountStore.begin('space-fake');
      modelAccountStore.selectLimitModel(credential, 'managed-b');
      await getJson(`${BASE}/__modelAccountReleaseSettings`, {}, 8000, 64 * 1024);
      expect(await saving).assertFalse();
      expect(modelAccountStore.limitDraft?.id).assertEqual('managed-b');
      expect(modelAccountStore.limitError).assertEqual('');
      expect(modelAccountStore.limitSaving).assertFalse();
    });

    it('connects_pending_authorization_then_refreshes_a_connected_balance_with_native_headers', 0, async () => {
      const input: Record<string, Object> = {};
      input['enabled'] = true;
      await control(input);
      modelAccountStore.begin('space-fake');
      expect(await modelAccountStore.load()).assertTrue();
      expect(modelAccountStore.status?.connected).assertFalse();
      const target = await modelAccountStore.connect();
      expect(target.indexOf('/__modelAccountAuthorize') >= 0).assertTrue();
      expect(await modelAccountStore.refresh()).assertTrue();
      expect(modelAccountStore.status?.recovery).assertEqual('authorization_pending');
      const complete: Record<string, Object> = {};
      complete['action'] = 'completeAuthorization';
      await control(complete);
      expect(await modelAccountStore.completeAuthorization('rakazo://model-authorization')).assertTrue();
      expect(modelAccountStore.status?.connected).assertTrue();
      expect(modelAccountStore.balance).assertEqual('12.50 USD');
      const state = await accountState();
      const writes = state['writes'] as Object[];
      const connect = writes.find((entry: Object): boolean =>
        (entry as Record<string, Object>)['operation'] === 'connect') as Record<string, Object>;
      expect(connect['origin']).assertEqual('rakazo://');
      expect(connect['space']).assertEqual('space-fake');
      expect(connect['authenticated']).assertTrue();
    });

    it('writes_protocol_and_restores_the_server_value_when_a_save_fails', 0, async () => {
      await loadConnected();
      expect(await modelAccountStore.setProtocol('responses')).assertTrue();
      expect(modelAccountStore.status?.apiProtocol).assertEqual('responses');
      expect((await modelAccountClient('space-fake').status()).apiProtocol).assertEqual('responses');
      const failure: Record<string, Object> = {};
      const failNext: Record<string, Object> = {};
      failNext['settings'] = 'unavailable';
      failure['failNext'] = failNext;
      await control(failure);
      expect(await modelAccountStore.setProtocol('chat-completions')).assertFalse();
      expect(modelAccountStore.status?.apiProtocol).assertEqual('responses');
      expect(modelAccountStore.error).assertEqual('unavailable');
    });

    it('refreshes_models_and_saves_and_resets_real_account_limits', 0, async () => {
      await loadConnected();
      expect(await modelAccountStore.refreshModels()).assertTrue();
      let state = await accountState();
      expect((state['state'] as Record<string, Object>)['modelRefreshes']).assertEqual(1);
      let credential = await loadModels();
      modelAccountStore.selectLimitModel(credential, 'managed-a');
      modelAccountStore.editLimit('context', '65536');
      modelAccountStore.editLimit('output', '4096');
      modelAccountStore.editLimit('thinking', 'high');
      expect(await modelAccountStore.saveLimits(credential, false)).assertTrue();
      await modelConnectionsStore.load();
      credential = await loadModels();
      const saved = credential.modelSettings?.['managed-a'];
      expect(saved?.contextWindow).assertEqual(65536);
      expect(saved?.maxTokens).assertEqual(4096);
      expect(saved?.thinkingLevel).assertEqual('high');
      modelAccountStore.selectLimitModel(credential, 'managed-a');
      expect(await modelAccountStore.saveLimits(credential, true)).assertTrue();
      await modelConnectionsStore.load();
      credential = await loadModels();
      expect(credential.modelSettings?.['managed-a']?.contextWindow === undefined).assertTrue();
      expect(credential.modelSettings?.['managed-a']?.thinkingLevel === undefined).assertTrue();
      state = await accountState();
      expect((state['state'] as Record<string, Object>)['modelRefreshes']).assertEqual(1);
    });

    it('revokes_and_retries_an_unknown_revocation_without_leaving_a_connected_credential', 0, async () => {
      await loadConnected();
      expect(await modelAccountStore.revoke()).assertTrue();
      expect(modelAccountStore.status?.connected).assertFalse();
      modelConnectionsStore.reset('space-fake');
      await modelConnectionsStore.load();
      expect(modelConnectionsStore.credentials.find((entry: ModelCredentialView): boolean =>
        entry.id === 'external-fake-account') === undefined).assertTrue();
      const input: Record<string, Object> = {};
      input['enabled'] = true;
      input['connected'] = true;
      input['recovery'] = 'revocation_unknown';
      await control(input);
      modelAccountStore.begin('space-fake');
      await modelAccountStore.load();
      expect(modelAccountStore.status?.recovery).assertEqual('revocation_unknown');
      expect(await modelAccountStore.revoke()).assertTrue();
      expect(modelAccountStore.status?.recovery === undefined).assertTrue();
      expect(modelAccountStore.status?.connected).assertFalse();
    });

    it('links_sso_without_replacing_the_session_and_preserves_the_space_and_callback', 0, async () => {
      const input: Record<string, Object> = {};
      input['enabled'] = true;
      input['linked'] = false;
      await control(input);
      modelAccountStore.begin('space-fake');
      expect(await modelAccountStore.load()).assertTrue();
      expect(modelAccountStore.status?.linked).assertFalse();
      let opened = '';
      let cookie = '';
      const openSession = async (target: string, stateCookie: string): Promise<string | null> => {
        opened = target;
        cookie = stateCookie;
        const complete: Record<string, Object> = {};
        complete['action'] = 'completeLink';
        await control(complete);
        return 'rakazo://account';
      };
      expect(await modelAccountStore.identity(openSession)).assertTrue();
      expect(modelAccountStore.status?.linked).assertTrue();
      expect(opened.indexOf('/api/auth/expo-authorization-proxy?') >= 0).assertTrue();
      expect(opened.indexOf('authorizationURL=') >= 0).assertTrue();
      expect(cookie.startsWith('__Secure-better-auth.oauth_state=')).assertTrue();
      const state = await accountState();
      const writes = state['writes'] as Object[];
      const start = writes.find((entry: Object): boolean =>
        (entry as Record<string, Object>)['operation'] === 'link-social') as Record<string, Object>;
      const body = start['body'] as Record<string, Object>;
      expect(body['provider']).assertEqual('oidc');
      expect(body['callbackURL']).assertEqual('rakazo://account');
      expect(body['disableRedirect']).assertTrue();
      expect(start['origin']).assertEqual('rakazo://');
      expect(start['space']).assertEqual('space-fake');
      expect(start['authenticated']).assertTrue();
    });

    it('reloads_a_failed_initial_config_without_retaining_stale_account_state', 0, async () => {
      const input: Record<string, Object> = {};
      input['enabled'] = true;
      const failNext: Record<string, Object> = {};
      failNext['config'] = 'unavailable';
      input['failNext'] = failNext;
      await control(input);
      modelAccountStore.begin('space-fake');
      expect(await modelAccountStore.load()).assertFalse();
      expect(modelAccountStore.loaded).assertTrue();
      expect(modelAccountStore.config === null).assertTrue();
      expect(modelAccountStore.status === null).assertTrue();
      expect(modelAccountStore.error).assertEqual('unavailable');
      expect(await modelAccountStore.load()).assertTrue();
      expect(modelAccountStore.config?.enabled).assertTrue();
      expect(modelAccountStore.error).assertEqual('');
    });

    it('redirects_account_only_policy_with_its_space_and_surfaces_config_failure', 0, async () => {
      const input: Record<string, Object> = {};
      input['enabled'] = true;
      input['modelAccountOnly'] = true;
      input['connected'] = true;
      await control(input);
      modelAccountStore.reset();
      const decision = await modelAccountStore.guard('request-space');
      expect(decision.kind).assertEqual('redirect');
      expect(decision.spaceId).assertEqual('request-space');
      modelAccountStore.reset();
      const failure: Record<string, Object> = {};
      const failNext: Record<string, Object> = {};
      failNext['config'] = 'unavailable';
      failure['failNext'] = failNext;
      await control(failure);
      expect((await modelAccountStore.guard('')).kind).assertEqual('failed');
    });

    it('opens_the_model_account_once_from_the_global_authorization_prompt', 0, async () => {
      const input: Record<string, Object> = {};
      input['enabled'] = true;
      input['modelAccountOnly'] = true;
      input['connected'] = true;
      input['recovery'] = 'authorization_required';
      await control(input);
      const stack = new NavPathStack();
      const settings: ThreadRoute = { botId: '', groupId: '', title: 'Settings' };
      stack.pushPathByName('settings', settings);
      const deps: AccountAuthorizationPromptDeps = {
        signedIn: async (): Promise<boolean> => (await loadSessionToken()).length > 0,
        readConfig: () => modelAccountStore.authorizationConfig('space-fake'),
        readStatus: () => modelAccountClient('space-fake').status(),
        currentRoute: (): string => {
          const names = stack.getAllPathName();
          return names.length > 0 ? names[names.length - 1] : 'inbox';
        },
        sessionKey: (): string => `${currentApiBase()}:${currentSessionGeneration()}`,
        open: (): void => {
          pushModelAccount((name: string, route: ThreadRoute): void => { stack.pushPathByName(name, route); });
        },
      };
      const prompt = new AccountAuthorizationPrompt(deps);
      expect(await prompt.refresh()).assertTrue();
      expect(stack.size()).assertEqual(2);
      expect(stack.getAllPathName()[1]).assertEqual('modelAccount');
      expect(await prompt.refresh()).assertFalse();
      prompt.routeChanged();
      expect(stack.size()).assertEqual(2);
      prompt.cancel();
    });

    it('routes_a_managed_auth_run_error_with_the_upstream_recovery_parameter', 0, async () => {
      const managed: Record<string, Object> = {};
      managed['enabled'] = true;
      managed['modelAccountOnly'] = true;
      managed['connected'] = true;
      await control(managed);
      modelAccountStore.begin('');
      expect(await modelAccountStore.load()).assertTrue();
      const config = modelAccountStore.cachedConfig('space-fake');
      const presentation = runErrorPresentation('401: Invalid API key',
        config?.enabled === true && config.modelAccountOnly === true);
      expect(presentation.message).assertEqual('Authorize the model account to continue.');
      expect(presentation.action).assertEqual('Authorize again');
      const stack = new NavPathStack();
      const settings: ThreadRoute = { botId: '', groupId: '', title: 'Settings' };
      stack.pushPathByName('settings', settings);
      pushModelAccount((name: string, route: ThreadRoute): void => { stack.pushPathByName(name, route); },
        presentation.modelAccountError);
      expect(stack.getAllPathName()[1]).assertEqual('modelAccount');
      const route = stack.getParamByName('modelAccount')[0] as ThreadRoute;
      expect(route.modelAccountError).assertEqual('authorization_required');
      expect(route.spaceId === undefined).assertTrue();
    });

    it('returns_once_after_a_direct_connect_from_the_shared_status_application', 0, async () => {
      const input: Record<string, Object> = {};
      input['enabled'] = true;
      input['connected'] = false;
      await control(input);
      const stack = new NavPathStack();
      const settings: ThreadRoute = { botId: '', groupId: '', title: 'Settings' };
      stack.pushPathByName('settings', settings);
      const account: ThreadRoute = { botId: '', groupId: '', title: 'Models' };
      stack.pushPathByName('modelAccount', account);
      const returning = new AccountAuthorizationReturn({
        canGoBack: (): boolean => stack.size() > 0,
        back: (): void => { stack.pop(); },
        home: (): void => { stack.clear(); },
      });
      modelAccountStore.begin('space-fake');
      const off = modelAccountStore.subscribeStatus((status: ModelAccountStatusView): void => { returning.apply(status); });
      try {
        expect(await modelAccountStore.load()).assertTrue();
        expect(stack.size()).assertEqual(2);
        const direct: Record<string, Object> = {};
        direct['directConnect'] = true;
        await control(direct);
        expect(await modelAccountStore.connect()).assertEqual('');
        expect(stack.size()).assertEqual(1);
        expect(stack.getAllPathName()[0]).assertEqual('settings');
        returning.apply({ enabled: true, connected: true });
        expect(stack.size()).assertEqual(1);
      } finally {
        off();
      }
    });

    it('returns_once_after_an_ArkWeb_authorization_callback_from_the_same_status_application', 0, async () => {
      const input: Record<string, Object> = {};
      input['enabled'] = true;
      input['connected'] = false;
      await control(input);
      const stack = new NavPathStack();
      const settings: ThreadRoute = { botId: '', groupId: '', title: 'Settings' };
      stack.pushPathByName('settings', settings);
      const account: ThreadRoute = { botId: '', groupId: '', title: 'Models' };
      stack.pushPathByName('modelAccount', account);
      const returning = new AccountAuthorizationReturn({
        canGoBack: (): boolean => stack.size() > 0,
        back: (): void => { stack.pop(); },
        home: (): void => { stack.clear(); },
      });
      modelAccountStore.begin('space-fake');
      const off = modelAccountStore.subscribeStatus((status: ModelAccountStatusView): void => { returning.apply(status); });
      try {
        expect(await modelAccountStore.load()).assertTrue();
        expect((await modelAccountStore.connect()).length > 0).assertTrue();
        expect(stack.size()).assertEqual(2);
        const complete: Record<string, Object> = {};
        complete['action'] = 'completeAuthorization';
        await control(complete);
        expect(await modelAccountStore.completeAuthorization('rakazo://model-authorization')).assertTrue();
        expect(stack.size()).assertEqual(1);
        expect(stack.getAllPathName()[0]).assertEqual('settings');
      } finally {
        off();
      }
    });

    it('replays_global_recovery_when_the_real_incoming_share_store_closes', 0, async () => {
      const stack = new NavPathStack();
      const settings: ThreadRoute = { botId: '', groupId: '', title: 'Settings' };
      stack.pushPathByName('settings', settings);
      const deps: AccountAuthorizationPromptDeps = {
        signedIn: async (): Promise<boolean> => true,
        readConfig: async (): Promise<ModelAccountConfigView> => ({
          enabled: true, modelAccountOnly: true,
        }),
        readStatus: async (): Promise<ModelAccountStatusView> => ({
          enabled: true, connected: false, recovery: 'authorization_required',
        }),
        currentRoute: (): string => incomingShare.pending !== null ? 'share' : 'inbox',
        sessionKey: (): string => `${currentApiBase()}:${currentSessionGeneration()}`,
        open: (): void => {
          pushModelAccount((name: string, route: ThreadRoute): void => { stack.pushPathByName(name, route); });
        },
      };
      const prompt = new AccountAuthorizationPrompt(deps);
      const share: ShareContent = { text: 'Shared text', files: [] };
      incomingShare.show(share);
      expect(prompt.acceptStatus({ enabled: true, connected: false,
        recovery: 'authorization_required' })).assertFalse();
      let changes = 0;
      const off = incomingShare.subscribe((): void => {
        changes += 1;
        prompt.routeChanged();
      });
      try {
        incomingShare.cancel();
        expect(changes).assertEqual(1);
        expect(stack.getAllPathName()[1]).assertEqual('modelAccount');
        incomingShare.cancel();
        expect(changes).assertEqual(1);
        off();
        incomingShare.show(share);
        incomingShare.cancel();
        expect(changes).assertEqual(1);
      } finally {
        off();
        incomingShare.cancel();
        prompt.cancel();
      }
    });

    it('shares_a_deferred_config_read_and_reclassifies_the_failed_run_when_it_arrives', 0, async () => {
      const input: Record<string, Object> = {};
      input['enabled'] = true;
      input['modelAccountOnly'] = true;
      input['connected'] = true;
      input['holdNextConfig'] = true;
      await control(input);
      let notifications = 0;
      let managed = false;
      const off = modelAccountStore.subscribeConfig((): void => {
        notifications += 1;
        const config = modelAccountStore.cachedConfig('space-fake');
        managed = runErrorPresentation('401: Invalid API key',
          config?.enabled === true && config.modelAccountOnly === true).managed;
      });
      try {
        const requests: Promise<ModelAccountConfigView>[] = [];
        for (let index = 0; index < 10; index += 1) {
          requests.push(modelAccountStore.loadConfigIfNeeded('space-fake'));
        }
        for (const request of requests) expect(request === requests[0]).assertTrue();
        expect(runErrorPresentation('401: Invalid API key',
          modelAccountStore.cachedConfig('space-fake')?.modelAccountOnly === true).managed).assertFalse();
        await getJson(`${BASE}/__modelAccountWaitForConfig`, {}, 8000, 64 * 1024);
        await getJson(`${BASE}/__modelAccountReleaseConfig`, {}, 8000, 64 * 1024);
        await Promise.all(requests);
        expect(notifications).assertEqual(1);
        expect(managed).assertTrue();
        const state = await accountState();
        expect((state['state'] as Record<string, Object>)['configReads']).assertEqual(1);
        off();
        await modelAccountStore.guard('space-fake');
        expect(notifications).assertEqual(1);
      } finally {
        off();
      }
    });

    it('shares_status_only_for_the_same_server_session_and_space_key', 0, async () => {
      const input: Record<string, Object> = {};
      input['enabled'] = true;
      input['connected'] = true;
      await control(input);
      const first = modelAccountStore.requestStatus('space-fake');
      const second = modelAccountStore.requestStatus('space-fake');
      expect(second === first).assertTrue();
      await Promise.all([first, second]);
      let state = await accountState();
      let writes = state['writes'] as Object[];
      expect(writes.filter((entry: Object): boolean =>
        (entry as Record<string, Object>)['operation'] === 'status').length).assertEqual(1);
      await modelAccountStore.requestStatus('space-fake');
      state = await accountState();
      writes = state['writes'] as Object[];
      expect(writes.filter((entry: Object): boolean =>
        (entry as Record<string, Object>)['operation'] === 'status').length).assertEqual(2);
      await saveSessionToken('fake-token');
      await modelAccountStore.requestStatus('space-fake');
      await modelAccountStore.requestStatus('space-other');
      state = await accountState();
      writes = state['writes'] as Object[];
      expect(writes.filter((entry: Object): boolean =>
        (entry as Record<string, Object>)['operation'] === 'status').length).assertEqual(4);
    });
  });
}
