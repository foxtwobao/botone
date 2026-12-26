// B04a integration catalog, managed OAuth, custom sources, MCP detail and app_connect cards.
import { afterEach, beforeAll, beforeEach, describe, expect, it } from '@ohos/hypium';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { app } from '../../../main/ets/app/app-state';
import { initServerStore, switchServer } from '../../../main/ets/net/server-store';
import { clearSessionToken, saveSessionToken, setSelectedSpace } from '../../../main/ets/net/session';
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
  appMcpConnectInput,
  mcpPresetFormState,
} from '../../../main/ets/features/integrations/oauth/app-connect-rules';
import { decodeSourcePresets } from '../../../main/ets/contract/decode-integrations';
import type { AppConnectBlockView } from '../../../main/ets/thread/block-view';
import { blockView } from '../../../main/ets/thread/block-view';
import { McpOAuthController } from '../../../main/ets/features/approvals/mcp-oauth-controller';
import type { McpOAuthSetupResult } from '../../../main/ets/features/approvals/mcp-oauth-controller';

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
      await clearSessionToken();
      setSelectedSpace('');
    });

    it('loads_the_real_catalog_searches_public_servers_and_creates_scoped_sources', 0, async () => {
      const controller = new IntegrationController(integrationSender('space-fake'), 'space-fake');
      expect(await controller.load()).assertTrue();
      expect(controller.mergedCatalog().length).assertEqual(4);
      expect(controller.snapshot().connections.length).assertEqual(1);
      expect(controller.snapshot().servers.length).assertEqual(3);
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

    it('completes_managed_oauth_only_after_the_callback_and_fences_late_attempts', 0, async () => {
      const controller = new ConnectionOAuthController(
        (procedure: string, input: Record<string, Object>): Promise<Object> => rpc(procedure, input));
      const input = connectionBeginInput('connector-managed', 'gmail', 'Gmail');
      expect(await controller.begin('connections/begin', input, BASE)).assertTrue();
      expect(controller.snapshot().open).assertTrue();
      const provider = await getJson(controller.snapshot().authorizationUrl, {}, 8000, 65536);
      const match = /location\.replace\("([^"]+)"\)/.exec(provider.body);
      expect(match !== null).assertTrue();
      const target = match![1];
      const callback = await getJson(target, {}, 8000, 65536);
      expect(callback.status).assertEqual(200);
      expect(controller.callback(target)).assertTrue();
      expect(await controller.settled()).assertTrue();
      expect(controller.snapshot().status).assertEqual('connected');
      expect(controller.snapshot().row?.displayName).assertEqual('Gmail');

      const late = new ConnectionOAuthController(
        (procedure: string, body: Record<string, Object>): Promise<Object> => rpc(procedure, body));
      expect(await late.begin('connections/begin', connectionBeginInput('connector-managed', 'gmail', 'Late Gmail'), BASE)).assertTrue();
      late.cancel();
      expect(late.callback(`${BASE}/integrations/callback?connection=late`)).assertFalse();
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
      expect(await permissions.load()).assertTrue();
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
  });
}
