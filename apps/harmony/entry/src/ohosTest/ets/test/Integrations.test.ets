// B04a integration catalog, managed OAuth, custom sources, MCP detail and app_connect cards.
import { afterEach, beforeAll, beforeEach, describe, expect, it } from '@ohos/hypium';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { app } from '../../../main/ets/app/app-state';
import { currentApiBase, initServerStore, switchServer } from '../../../main/ets/net/server-store';
import { clearSessionToken, saveSessionToken, selectedSpaceId, setSelectedSpace } from '../../../main/ets/net/session';
import { getJson, parseJsonObject, postJson } from '../../../main/ets/net/http';
import { asRecord } from '../../../main/ets/contract/decode';
import { rpc } from '../../../main/ets/net/rpc';
import { IntegrationController } from '../../../main/ets/features/integrations/catalog/integration-controller';
import { integrationSender } from '../../../main/ets/features/integrations/catalog/integration-transport';
import { McpServerController } from '../../../main/ets/features/integrations/mcp/mcp-server-controller';
import {
  mcpDraftText,
  remoteMcpServerEdit,
} from '../../../main/ets/features/integrations/mcp/mcp-rules';
import type { McpToolDraft } from '../../../main/ets/features/integrations/mcp/mcp-rules';
import { ToolPermissionsController } from '../../../main/ets/features/integrations/permissions/tool-permissions-controller';
import { appToolPermissionDisabled } from '../../../main/ets/features/integrations/permissions/tool-permission-rules';
import { ToolSourceController } from '../../../main/ets/features/integrations/sources/tool-source-controller';
import {
  beginSourceForm,
  sourceFormIds,
  sourceFormText,
} from '../../../main/ets/features/integrations/sources/source-form-rules';
import {
  ConnectionOAuthController,
  connectionBeginInput,
} from '../../../main/ets/features/integrations/oauth/connection-oauth';
import {
  DeviceFlowController,
  appConnectAccountState,
  appConnectParentState,
  appMcpConnectInput,
  mcpPresetFormState,
} from '../../../main/ets/features/integrations/oauth/app-connect-rules';
import type { AppConnectAccountRuleInput } from '../../../main/ets/features/integrations/oauth/app-connect-rules';
import { decodeSourcePresets } from '../../../main/ets/contract/decode-integrations';
import type { AppConnectBlockView } from '../../../main/ets/thread/block-view';
import { blockView } from '../../../main/ets/thread/block-view';
import { McpOAuthController, MCP_OAUTH_NOT_REQUESTED, decodeMcpServer, mcpOAuthClientUpdateInput } from '../../../main/ets/features/approvals/mcp-oauth-controller';
import type { McpOAuthSetupResult } from '../../../main/ets/features/approvals/mcp-oauth-controller';
import { mcpOAuthBeginInput } from '../../../main/ets/features/approvals/mcp-approval-controller';
import { notifyCatalogAppConnected } from '../../../main/ets/features/integrations/catalog/connection-actions';
import { clearLastBot, loadLastBotId, saveLastBotId } from '../../../main/ets/net/last-bot';

const BASE = 'http://10.0.2.2:8787';

function context(): Context {
  return abilityDelegatorRegistry.getAbilityDelegator().getAppContext().getApplicationContext();
}

async function integrationState(): Promise<Record<string, Object>> {
  const response = await getJson(`${BASE}/__integrationState`, {}, 8000, 1024 * 1024);
  expect(response.status).assertEqual(200);
  return asRecord(parseJsonObject(response.body)) ?? {};
}

function appCard(): AppConnectBlockView {
  return {
    kind: 'app_connect', organizationConnectionId: '', accountParentId: '', accountServerId: '',
    connectorId: 'mcp_preset', provider: 'fixture-oauth', name: 'Fixture OAuth', description: 'Browser sign-in',
    logo: null, status: 'pending',
  };
}

export default function integrationsTest() {
  describe('IntegrationsAgainstFixtureServer', () => {
    beforeAll(async () => {
      app.detach();
      await initServerStore(context());
      await switchServer(BASE, {});
    });

    beforeEach(async () => {
      await getJson(`${BASE}/__reset`, {}, 8000, 64 * 1024);
      await saveSessionToken('fake-token');
      setSelectedSpace('space-fake');
    });

    afterEach(async () => {
      await clearLastBot();
      await clearSessionToken();
      setSelectedSpace('');
    });

    it('keeps_last_seen_plugin_catalog_when_marketplace_refresh_fails', 0, async () => {
      const realSend = integrationSender('space-fake');
      let failMarket = false;
      const wrappedSend = (procedure: string, input: Record<string, Object>): Promise<Object> => {
        if (failMarket && procedure === 'marketplace/catalog') return Promise.reject(new Error('registry offline'));
        return realSend(procedure, input);
      };
      const controller = new IntegrationController(wrappedSend, 'space-fake');
      expect(await controller.load()).assertTrue();
      const firstCount = controller.snapshot().entries.length;
      const firstName = firstCount > 0 ? controller.snapshot().entries[0].name : '';
      expect(firstCount > 0).assertTrue();

      failMarket = true;
      expect(await controller.load()).assertTrue();
      expect(controller.snapshot().entries.length).assertEqual(firstCount);
      expect(controller.snapshot().entries[0].name).assertEqual(firstName);
      expect(controller.snapshot().unavailableRegistries.length > 0).assertTrue();

      failMarket = true;
      const firstFailController = new IntegrationController(wrappedSend, 'space-fake');
      expect(await firstFailController.load()).assertTrue();
      expect(firstFailController.snapshot().unavailableRegistries.length > 0).assertTrue();
      failMarket = false;
      expect(await firstFailController.load()).assertTrue();
      expect(firstFailController.snapshot().unavailableRegistries.length).assertEqual(0);
      expect(firstFailController.snapshot().entries.length).assertEqual(firstCount);
    });

    it('scoped_last_bot_requires_matching_space_id', 0, async () => {
      const userId = app.me?.userId ?? 'fake-user';
      const apiBase = currentApiBase();
      setSelectedSpace('space-second');
      try {
        expect(selectedSpaceId()).assertEqual('space-second');
        expect(await saveLastBotId('bot-space-two', selectedSpaceId(), userId, apiBase)).assertTrue();
        expect(await loadLastBotId(userId, selectedSpaceId(), apiBase)).assertEqual('bot-space-two');
        expect(await loadLastBotId(userId, '', apiBase)).assertEqual('');
        expect(await loadLastBotId(userId, 'space-fake', apiBase)).assertEqual('');
      } finally {
        await clearLastBot();
        setSelectedSpace('space-fake');
      }
    });

    it('loads_the_real_catalog_searches_public_servers_and_creates_scoped_sources', 0, async () => {
      const controller = new IntegrationController(integrationSender('space-fake'), 'space-fake');
      expect(await controller.load()).assertTrue();
      expect(controller.mergedCatalog().length).assertEqual(4);
      expect(controller.snapshot().connections.length).assertEqual(1);
      expect(controller.snapshot().servers.length).assertEqual(4);
      expect(controller.snapshot().presets.length).assertEqual(4);
      expect(controller.organizationName()).assertEqual('Fake Organization');
      expect(await controller.searchPublic('public')).assertTrue();
      expect(controller.snapshot().publicServers.length).assertEqual(1);
      expect(controller.snapshot().publicServers[0].source).assertEqual('https://public.example.com/mcp');

      let form = beginSourceForm('mcp');
      form = sourceFormText(form, 'name', 'Research MCP');
      form = sourceFormText(form, 'url', 'https://research.example.com/mcp');
      form = sourceFormText(form, 'auth', 'bearer');
      form = sourceFormText(form, 'credential', 'fake-secret');
      form = sourceFormIds(form, 'spaces', ['space-fake']);
      form = sourceFormIds(form, 'bots', ['bot-1']);
      const created = await controller.createSource(form);
      expect(created.ok).assertTrue();
      const state = await integrationState();
      const writes = state['writes'] as Record<string, Object>[];
      const write = writes[writes.length - 1];
      expect(write['procedure']).assertEqual('/rpc/mcp/servers/createInSpaces');
      const input = write['input'] as Record<string, Object>;
      expect((input['config'] as Record<string, Object>)['secret']).assertEqual('fake-secret');
      expect((input['access'] as Record<string, Object>)['allBots']).assertFalse();
    });

    it('completes_managed_oauth_through_an_external_opener_and_fences_late_attempts', 0, async () => {
      let opened = '';
      const controller = new ConnectionOAuthController(
        (procedure: string, input: Record<string, Object>): Promise<Object> => rpc(procedure, input),
        async (authorizationUrl: string): Promise<boolean> => {
          opened = authorizationUrl;
          const provider = await getJson(authorizationUrl, {}, 8000, 65536);
          const match = /location\.replace\("([^"]+)"\)/.exec(provider.body);
          expect(match !== null).assertTrue();
          const callback = await getJson(match![1], {}, 8000, 65536);
          expect(callback.status).assertEqual(200);
          return true;
        });
      const input = connectionBeginInput('connector-managed', 'gmail', 'Gmail');
      expect(await controller.begin('connections/begin', input)).assertTrue();
      expect(opened.includes('/fake-connection-oauth')).assertTrue();
      expect(await controller.settled()).assertTrue();
      expect(controller.snapshot().status).assertEqual('connected');
      expect(controller.snapshot().row?.displayName).assertEqual('Gmail');

      const late = new ConnectionOAuthController(
        (procedure: string, body: Record<string, Object>): Promise<Object> => rpc(procedure, body),
        async (_authorizationUrl: string): Promise<boolean> => true);
      expect(await late.begin('connections/begin', connectionBeginInput('connector-managed', 'gmail', 'Late Gmail'))).assertTrue();
      late.cancel();
      expect(await late.settled()).assertFalse();
      const state = await integrationState();
      const writes = state['writes'] as Record<string, Object>[];
      const completions = writes.filter((row: Record<string, Object>): boolean => row['procedure'] === '/rpc/connections/complete');
      expect(completions.some((row: Record<string, Object>): boolean => row['status'] === 'connected')).assertTrue();
    });

    it('saves_mcp_revisions_accounts_tools_and_space_access_through_the_fixture', 0, async () => {
      const controller = new McpServerController(integrationSender('space-fake'));
      expect(await controller.load()).assertTrue();
      const original = controller.server('server-org')!;
      let draft = remoteMcpServerEdit(original);
      draft = mcpDraftText(draft, 'name', 'Research Team');
      draft = mcpDraftText(draft, 'oauthScope', 'read write');
      expect(await controller.save(original, draft, controller.savedAccess(original.id))).assertTrue();
      const saved = controller.server(original.id)!;
      expect(saved.name).assertEqual('Research Team');
      expect(saved.revision).assertEqual(original.revision + 1);
      expect(saved.oauthClientId).assertEqual(original.oauthClientId);

      const staleDraft = mcpDraftText(remoteMcpServerEdit(original), 'name', 'Stale write');
      expect(await controller.save(original, staleDraft, controller.savedAccess(original.id))).assertFalse();
      expect(controller.snapshot().error.length > 0).assertTrue();
      expect(await controller.test(saved.id)).assertTrue();
      expect(controller.server(saved.id)?.healthStatus).assertEqual('ok');
      expect(await controller.loadTools(saved.id)).assertTrue();
      expect(controller.snapshot().tools.length).assertEqual(2);
      const toolDraft: McpToolDraft = { revision: saved.revision, all: false, names: ['SHARED_SEARCH'] };
      expect(await controller.saveOrganizationTools(saved, toolDraft)).assertTrue();
      expect(controller.server(saved.id)?.organizationTools?.length).assertEqual(1);

      const parent = controller.server(saved.id)!;
      let accountDraft = remoteMcpServerEdit(parent);
      accountDraft = mcpDraftText(accountDraft, 'name', 'Work');
      accountDraft = mcpDraftText(accountDraft, 'headerName', 'x-api-key');
      accountDraft = mcpDraftText(accountDraft, 'headerValue', 'fake-secret');
      const account = await controller.addAccount(parent, accountDraft);
      expect(account !== null).assertTrue();
      expect(account?.accountOfId).assertEqual(parent.id);
      expect(account?.headerKeys.includes('x-api-key')).assertTrue();
      expect(await controller.setAvailability(parent.id, false, ['space-fake'])).assertTrue();
      expect(controller.snapshot().spaceAccess?.servers[0].availability.allSpaces).assertFalse();
    });

    it('writes_app_tool_permissions_and_tool_source_availability_then_removes_the_source', 0, async () => {
      const mcp = new McpServerController(integrationSender('space-fake'));
      expect(await mcp.load()).assertTrue();
      expect(await mcp.loadTools('server-org')).assertTrue();
      const key = mcp.snapshot().tools[0].approvalKey;
      const permissions = new ToolPermissionsController(integrationSender('space-fake'));
      let controlled = await postJson(`${BASE}/__integrationControl`, {},
        JSON.stringify({ permissionMode: 'never' }), 8000, 65536);
      expect(controlled.status).assertEqual(200);
      expect(await permissions.load()).assertTrue();
      expect(permissions.snapshot().effective?.mode).assertEqual('never');
      expect(appToolPermissionDisabled(permissions.snapshot().effective?.mode ?? '', 'always_allow')).assertTrue();
      expect(appToolPermissionDisabled(permissions.snapshot().effective?.mode ?? '', 'require_approval')).assertTrue();
      expect(appToolPermissionDisabled(permissions.snapshot().effective?.mode ?? '', 'deny')).assertFalse();
      expect(appToolPermissionDisabled(permissions.snapshot().effective?.mode ?? '', 'default')).assertFalse();
      controlled = await postJson(`${BASE}/__integrationControl`, {},
        JSON.stringify({ permissionMode: 'ask' }), 8000, 65536);
      expect(controlled.status).assertEqual(200);
      expect(await permissions.load()).assertTrue();
      expect(appToolPermissionDisabled(permissions.snapshot().effective?.mode ?? '', 'always_allow')).assertFalse();
      expect(await permissions.change(key, 'require_approval')).assertTrue();
      expect(permissions.snapshot().effective?.rules.some((rule): boolean => rule.matchValue === key)).assertTrue();
      expect(await permissions.change(key, 'default')).assertTrue();
      expect(permissions.snapshot().effective?.rules.some((rule): boolean => rule.matchValue === key)).assertFalse();

      const sources = new ToolSourceController(integrationSender('space-fake'));
      expect(await sources.load()).assertTrue();
      expect(sources.source('install-api')?.name).assertEqual('Team API');
      expect(await sources.setAvailability('install-api', false, ['space-fake'])).assertTrue();
      expect(sources.source('install-api')?.availability?.allSpaces).assertFalse();
      expect(await sources.remove('install-api')).assertTrue();
      expect(sources.source('install-api') === null).assertTrue();
    });

    it('decodes_app_connect_cards_and_runs_preset_oauth_and_device_flow_controllers', 0, async () => {
      const card = appCard();
      const view = blockView(asRecord(card)!);
      expect(view.tier).assertEqual('full');
      expect(view.appConnect?.provider).assertEqual('fixture-oauth');
      const invalid: Record<string, Object> = { 'kind': 'app_connect', 'provider': 'broken' };
      expect(blockView(invalid).tier).assertEqual('placeholder');

      const presets = decodeSourcePresets(await rpc('capabilities/sourcePresets', {}))!;
      const oauth = presets.find((preset): boolean => preset.id === 'fixture-oauth')!;
      let approved = false;
      const controller = new McpOAuthController(
        (procedure: string, input: Record<string, Object>): Promise<Object> => rpc(procedure, input),
        async (): Promise<boolean> => { approved = true; return true; },
        async (_error: Object): Promise<McpOAuthSetupResult> => ({ server: null, readOnly: false }));
      const form = mcpPresetFormState(oauth, '', '');
      const result = asRecord(await rpc('mcp/servers/connect', appMcpConnectInput(oauth, form.endpoint, card,
        'bot-1', 'thread-1', 'message-1', '', '', false, true)));
      const signIn = asRecord(result?.['signIn'])!;
      expect(signIn['status']).assertEqual('authorization_required');
      expect(controller.adopt(signIn['sessionId'] as string, signIn['authorizationUrl'] as string)).assertTrue();
      expect(await controller.callback('fake-code', signIn['sessionId'] as string, '', '')).assertTrue();
      expect(approved).assertTrue();

      const device = new DeviceFlowController(
        (procedure: string, input: Record<string, Object>): Promise<Object> => rpc(procedure, input),
        async (_milliseconds: number): Promise<boolean> => true);
      expect(await device.begin('fixture-device')).assertTrue();
      expect(device.snapshot().userCode).assertEqual('FAKE-CODE');
      expect(await device.settled()).assertTrue();
      expect(device.snapshot().connected).assertTrue();
      const state = await integrationState();
      const writes = state['writes'] as Record<string, Object>[];
      expect(writes.some((row: Record<string, Object>): boolean => row['procedure'] === '/rpc/mcp/oauth/complete')).assertTrue();
      expect(writes.some((row: Record<string, Object>): boolean => row['procedure'] === '/rpc/onboarding/appConnected')).assertFalse();
    });

    it('uses_a_disconnected_saved_parent_directly_until_add_another_is_explicit', 0, async () => {
      const controller = new IntegrationController(integrationSender('space-fake'), 'space-fake');
      expect(await controller.load()).assertTrue();
      const parent = controller.snapshot().servers.find((server): boolean => server.id === 'server-parent')!;
      expect(parent.oauthStatus).assertEqual('none');
      expect(parent.oauthClientId).assertEqual('saved-client');
      const base: AppConnectAccountRuleInput = {
        parentId: parent.id, accountId: '', missingAccount: false, explicitAdding: false,
        existing: parent.enabled && parent.oauthStatus === 'connected', accountName: '',
        editClient: false, useExisting: false,
      };
      const direct = appConnectAccountState(base);
      expect(direct.adding).assertFalse();
      expect(direct.missingName).assertFalse();
      expect(direct.createAccount).assertFalse();
      expect(direct.requestAccountId).assertEqual(parent.id);
      const card = appCard();
      card.accountParentId = parent.id;
      const presets = decodeSourcePresets(await rpc('capabilities/sourcePresets', {}))!;
      const preset = presets.find((item): boolean => item.id === 'fixture-oauth')!;
      const form = mcpPresetFormState(preset, '', '');
      const directInput = appMcpConnectInput(preset, form.endpoint, card, 'bot-1', 'thread-1', 'message-1',
        direct.requestAccountId, '', false, true, direct.createAccount);
      const directAccount = asRecord(directInput['account'])!;
      expect(directAccount['id']).assertEqual(parent.id);
      expect(directAccount['addName'] === undefined).assertTrue();

      base.explicitAdding = true;
      expect(appConnectAccountState(base).missingName).assertTrue();
      base.accountName = 'Work';
      const adding = appConnectAccountState(base);
      expect(adding.adding).assertTrue();
      expect(adding.createAccount).assertTrue();
      const addInput = appMcpConnectInput(preset, form.endpoint, card, 'bot-1', 'thread-1', 'message-1',
        adding.requestAccountId, 'Work', false, true, adding.createAccount);
      expect(asRecord(addInput['account'])!['addName']).assertEqual('Work');
      base.accountName = '';
      base.existing = true;
      base.useExisting = true;
      const existing = appConnectAccountState(base);
      expect(existing.createAccount).assertFalse();
      expect(existing.requestAccountId).assertEqual(parent.id);

      const loading = appConnectParentState({
        parentId: parent.id, boundAccountId: '', accountsLoaded: false, accountsLoading: true,
      });
      expect(loading.needsParent).assertTrue();
      expect(loading.loadingParent).assertTrue();
      expect(loading.retryParent).assertFalse();
      const failed = appConnectParentState({
        parentId: parent.id, boundAccountId: '', accountsLoaded: false, accountsLoading: false,
      });
      expect(failed.loadingParent).assertFalse();
      expect(failed.retryParent).assertTrue();
    });

    it('rejects_not_requested_after_client_setup_without_completing_the_app_card', 0, async () => {
      const controlled = await postJson(`${BASE}/__integrationControl`, {},
        JSON.stringify({ mcpBeginStatus: 'not_requested' }), 8000, 65536);
      expect(controlled.status).assertEqual(200);
      const integrations = new IntegrationController(integrationSender('space-fake'), 'space-fake');
      expect(await integrations.load()).assertTrue();
      const server = integrations.snapshot().servers.find((item): boolean => item.id === 'server-parent')!;
      const oauthServer = decodeMcpServer(server)!;
      const update = mcpOAuthClientUpdateInput(oauthServer, {
        clientId: 'saved-client', clientSecret: '', scope: 'read', authorizationParams: '',
      });
      const begin = mcpOAuthBeginInput('bot-1', server.id, 'thread-1', 'message-1', server.endpoint);
      const card = asRecord(begin['card'])!;
      card['appProvider'] = 'fixture-oauth';
      let approved = false;
      const oauth = new McpOAuthController(
        (procedure: string, input: Record<string, Object>): Promise<Object> => rpc(procedure, input),
        async (): Promise<boolean> => { approved = true; return true; },
        async (_error: Object): Promise<McpOAuthSetupResult> => ({ server: null, readOnly: false }));
      expect(await oauth.saveAndBegin(update, begin, 'error')).assertFalse();
      expect(oauth.snapshot().error).assertEqual(MCP_OAUTH_NOT_REQUESTED);
      expect(oauth.snapshot().open).assertFalse();
      expect(approved).assertFalse();
      const state = await integrationState();
      const writes = state['writes'] as Record<string, Object>[];
      expect(writes.some((row: Record<string, Object>): boolean => row['procedure'] === '/rpc/onboarding/appConnected')).assertFalse();
      oauth.cancel();
    });

    it('notifies_onboarding_with_the_last_bot_and_skips_missing_or_stale_context', 0, async () => {
      expect(await saveLastBotId('bot-1', 'space-fake', 'user-fake', BASE)).assertTrue();
      expect(await loadLastBotId('user-fake', 'space-fake', BASE)).assertEqual('bot-1');
      expect(await loadLastBotId('user-fake', 'space-other', BASE)).assertEqual('');
      const integrations = new IntegrationController(integrationSender('space-fake'), 'space-fake');
      expect(await integrations.load()).assertTrue();
      const item = integrations.mergedCatalog().find((candidate): boolean => candidate.slug === 'gmail')!;
      const sent = await notifyCatalogAppConnected(integrationSender('space-fake'),
        async (): Promise<string> => await loadLastBotId('user-fake', 'space-fake', BASE),
        item, '', (): boolean => true, (): boolean => true);
      expect(sent).assertTrue();
      let state = await integrationState();
      let writes = state['writes'] as Record<string, Object>[];
      const notification = writes.find((row: Record<string, Object>): boolean => row['procedure'] === '/rpc/onboarding/appConnected')!;
      const input = notification['input'] as Record<string, Object>;
      expect(input['botId']).assertEqual('bot-1');
      expect(input['provider']).assertEqual('gmail');
      expect(input['connectorId']).assertEqual('connector-managed');
      expect(input['organizationConnectionId'] === undefined).assertTrue();

      await clearLastBot();
      expect(await notifyCatalogAppConnected(integrationSender('space-fake'),
        async (): Promise<string> => await loadLastBotId('user-fake', 'space-fake', BASE),
        item, '', (): boolean => true, (): boolean => true)).assertFalse();
      expect(await notifyCatalogAppConnected(integrationSender('space-fake'), async (): Promise<string> => 'bot-1',
        item, '', (): boolean => false, (): boolean => true)).assertFalse();
      state = await integrationState();
      writes = state['writes'] as Record<string, Object>[];
      expect(writes.filter((row: Record<string, Object>): boolean => row['procedure'] === '/rpc/onboarding/appConnected').length)
        .assertEqual(1);
    });
  });
}
