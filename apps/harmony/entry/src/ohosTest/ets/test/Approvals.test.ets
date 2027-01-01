// B03 approval settings, MCP decisions and ask states against the strict offline fixture.
import { afterEach, beforeAll, beforeEach, describe, expect, it } from '@ohos/hypium';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { app } from '../../../main/ets/app/app-state';
import { initServerStore, switchServer } from '../../../main/ets/net/server-store';
import { clearSessionToken, saveSessionToken, setSelectedSpace } from '../../../main/ets/net/session';
import { getJson, parseJsonObject, postJson } from '../../../main/ets/net/http';
import { asRecord } from '../../../main/ets/contract/decode';
import { setConsentPrompt } from '../../../main/ets/net/consent';
import { ApprovalController } from '../../../main/ets/features/approvals/approval-controller';
import { approvalTransport } from '../../../main/ets/features/approvals/approval-transport';
import { approvalRuleChoices, searchApprovalRuleChoices } from '../../../main/ets/features/approvals/approval-rules';
import type { ApprovalRuleChoice } from '../../../main/ets/features/approvals/approval-rules';
import { McpApprovalController, mcpAssignmentInput, mcpOAuthBeginInput } from '../../../main/ets/features/approvals/mcp-approval-controller';
import { decodeMcpServers, mcpApprovalSetup, McpOAuthController,
  mcpOAuthClientUpdateInput } from '../../../main/ets/features/approvals/mcp-oauth-controller';
import type { McpOAuthSetupResult } from '../../../main/ets/features/approvals/mcp-oauth-controller';
import { rpc } from '../../../main/ets/net/rpc';
import { blockView } from '../../../main/ets/thread/block-view';
import type { AskActionView } from '../../../main/ets/thread/block-view';
import { approvalAnswerKind } from '../../../main/ets/thread/approval-view';
import type { EmailEnvelopeView } from '../../../main/ets/thread/approval-view';

const BASE = 'http://10.0.2.2:8787';

function context(): Context {
  return abilityDelegatorRegistry.getAbilityDelegator().getAppContext().getApplicationContext();
}

function jsonBody(body: string): Record<string, Object> {
  return asRecord(parseJsonObject(body)) ?? {};
}

async function control(body: Record<string, Object>): Promise<void> {
  const response = await postJson(`${BASE}/__approvalControl`, {}, JSON.stringify(body), 8000, 65536);
  expect(response.status).assertEqual(200);
}

async function approvalsState(): Promise<Record<string, Object>> {
  const response = await getJson(`${BASE}/__approvalState`, {}, 8000, 512 * 1024);
  return jsonBody(response.body);
}

interface FixtureMcpControllers {
  assignment: McpApprovalController;
  oauth: McpOAuthController;
}

function fixtureMcpControllers(): FixtureMcpControllers {
  const assignment = new McpApprovalController(async (action: string, body: Record<string, Object>): Promise<void> => {
    await rpc(action === 'dismiss' ? 'mcp/assignments/dismiss' : 'mcp/assignments/approve', body);
  });
  const input = mcpAssignmentInput('bot-1', 'server-1', 'thread-1', 'message-1');
  const oauth = new McpOAuthController(
    (procedure: string, body: Record<string, Object>): Promise<Object> => rpc(procedure, body),
    (): Promise<boolean> => assignment.submit('approve', input),
    async (error: Object): Promise<McpOAuthSetupResult> => {
      const servers = decodeMcpServers(await rpc('mcp/servers/list', {}));
      return mcpApprovalSetup(error, 'server-1', 'https://example.com/mcp', servers);
    });
  return { assignment: assignment, oauth: oauth };
}

function oauthBeginInput(): Record<string, Object> {
  return mcpOAuthBeginInput('bot-1', 'server-1', 'thread-1', 'message-1', 'https://example.com/mcp');
}

export default function approvalsTest() {
  describe('ApprovalsAgainstFixtureServer', () => {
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
    });

    afterEach(async () => {
      setConsentPrompt(null);
      await clearSessionToken();
      setSelectedSpace('');
    });

    it('reads_and_writes_modes_and_rules_with_failures_preserved', 0, async () => {
      const controller = new ApprovalController(approvalTransport);
      controller.configure('account', '');
      await controller.load();
      expect(controller.snapshot().settings?.mode).assertEqual('ask');
      expect(controller.snapshot().rules?.length).assertEqual(3);
      expect(await controller.setMode('never')).assertTrue();
      expect(controller.snapshot().settings?.mode).assertEqual('never');
      expect(controller.snapshot().settings?.awayMode).assertEqual('ask');

      const shell = controller.snapshot().rules!.find((rule): boolean => rule.matchValue === 'shell')!;
      expect(await controller.changeRule(shell, 'always_allow')).assertTrue();
      expect(controller.snapshot().rules!.find((rule): boolean => rule.matchValue === 'shell')?.effect)
        .assertEqual('always_allow');
      await control({ 'failNextRule': true });
      expect(await controller.changeRule(shell, 'deny')).assertFalse();
      expect(controller.snapshot().rules!.find((rule): boolean => rule.matchValue === 'shell')?.effect)
        .assertEqual('always_allow');
      expect(controller.snapshot().error.length > 0).assertTrue();
      expect(await controller.changeRule(shell, 'deny')).assertTrue();

      const browser = controller.snapshot().rules!.find((rule): boolean => rule.id === 'rule-browser')!;
      expect(await controller.removeRule(browser)).assertTrue();
      expect(controller.snapshot().rules!.some((rule): boolean => rule.id === 'rule-browser')).assertFalse();

      await control({ 'failNextMode': true });
      expect(await controller.setMode('ask')).assertFalse();
      expect(controller.snapshot().settings?.mode).assertEqual('never');
      expect(await controller.setMode('ask')).assertTrue();
    });

    it('pins_space_overrides_without_using_the_global_selection', 0, async () => {
      setSelectedSpace('space-other');
      const controller = new ApprovalController(approvalTransport);
      controller.configure('space', 'space-fake');
      await controller.load();
      expect(controller.snapshot().followingAccount).assertTrue();
      expect(controller.snapshot().settings === null).assertTrue();
      expect(await controller.setMode('ask')).assertFalse();

      const override = await postJson(`${BASE}/__modelScript`, {}, JSON.stringify({ overrides: ['confirmations'] }),
        8000, 65536);
      expect(override.status).assertEqual(200);
      await controller.load();
      expect(controller.snapshot().followingAccount).assertFalse();
      expect(controller.snapshot().settings?.mode).assertEqual('auto');
      expect(controller.snapshot().rules?.length).assertEqual(1);
      expect(await controller.setMode('ask')).assertTrue();
      const state = await approvalsState();
      const writes = state['writes'] as Record<string, Object>[];
      expect(writes[writes.length - 1]['space']).assertEqual('space-fake');
      expect(writes[writes.length - 1]['scope']).assertEqual('space');
    });

    it('adds_a_structured_choice_as_always_ask_without_duplicates', 0, async () => {
      const controller = new ApprovalController(approvalTransport);
      controller.configure('account', '');
      await controller.load();
      const available = approvalRuleChoices(controller.snapshot().rules ?? []);
      expect(available.some((choice): boolean => choice.matchValue === 'shell')).assertFalse();
      const matches = searchApprovalRuleChoices(available, 'write file');
      expect(matches.length).assertEqual(1);
      const choice: ApprovalRuleChoice = matches[0];
      expect(await controller.addRule(choice)).assertTrue();
      expect(controller.snapshot().rules!.filter((rule): boolean => rule.matchValue === 'write_file').length)
        .assertEqual(1);
      expect(controller.snapshot().rules!.find((rule): boolean => rule.matchValue === 'write_file')?.effect)
        .assertEqual('require_approval');
      expect(await controller.addRule(choice)).assertTrue();
      expect(controller.snapshot().rules!.filter((rule): boolean => rule.matchValue === 'write_file').length)
        .assertEqual(1);
    });

    it('sends_mcp_assignment_decisions_and_retries_a_failure', 0, async () => {
      const input = mcpAssignmentInput('bot-1', 'server-1', 'thread-1', 'message-1');
      const approved = new McpApprovalController(async (action: string, body: Record<string, Object>): Promise<void> => {
        await rpc(action === 'dismiss' ? 'mcp/assignments/dismiss' : 'mcp/assignments/approve', body);
      });
      expect(await approved.submit('approve', input)).assertTrue();
      expect(approved.status('pending')).assertEqual('connected');
      expect(approved.status('dismissed')).assertEqual('dismissed');
      approved.sync('pending');
      expect(approved.status('pending')).assertEqual('pending');

      await control({ 'failNextMcp': true });
      const dismissed = new McpApprovalController(async (action: string, body: Record<string, Object>): Promise<void> => {
        await rpc(action === 'dismiss' ? 'mcp/assignments/dismiss' : 'mcp/assignments/approve', body);
      });
      expect(await dismissed.submit('dismiss', input)).assertFalse();
      expect(dismissed.status('pending')).assertEqual('pending');
      expect(dismissed.snapshot().pending).assertFalse();
      expect(dismissed.snapshot().error.length > 0).assertTrue();
      expect(await dismissed.submit('dismiss', input)).assertTrue();
      expect(dismissed.status('pending')).assertEqual('dismissed');
      const state = await approvalsState();
      const decisions = state['decisions'] as Record<string, Object>[];
      expect(decisions.length).assertEqual(2);
      expect(decisions[0]['threadId']).assertEqual('thread-1');
      expect(decisions[1]['action']).assertEqual('dismiss');
    });

    it('completes_fixture_oauth_and_cancels_a_late_callback', 0, async () => {
      await control({ 'oauthMode': 'required' });
      const success = fixtureMcpControllers();
      expect(await success.oauth.begin(oauthBeginInput())).assertTrue();
      expect(success.oauth.snapshot().open).assertTrue();
      expect(success.oauth.snapshot().authorizationUrl.includes('/fake-mcp-oauth')).assertTrue();
      const session = success.oauth.snapshot().sessionId;
      expect(await success.oauth.callback('fake-code', session, '', '')).assertTrue();
      expect(success.assignment.status('pending')).assertEqual('connected');

      const cancelled = fixtureMcpControllers();
      expect(await cancelled.oauth.begin(oauthBeginInput())).assertTrue();
      const cancelledSession = cancelled.oauth.snapshot().sessionId;
      cancelled.oauth.cancel();
      expect(await cancelled.oauth.callback('late-code', cancelledSession, '', '')).assertFalse();
      const state = await approvalsState();
      const completions = state['oauthCompletes'] as Record<string, Object>[];
      const decisions = state['decisions'] as Record<string, Object>[];
      expect(completions.length).assertEqual(1);
      expect(decisions.length).assertEqual(1);
    });

    it('approves_a_not_requested_assignment_without_reopening_oauth', 0, async () => {
      const controllers = fixtureMcpControllers();
      expect(await controllers.oauth.begin(oauthBeginInput())).assertTrue();
      expect(controllers.assignment.status('pending')).assertEqual('connected');
      expect(controllers.oauth.snapshot().open).assertFalse();
      const state = await approvalsState();
      const completions = state['oauthCompletes'] as Record<string, Object>[];
      const decisions = state['decisions'] as Record<string, Object>[];
      expect(completions.length).assertEqual(0);
      expect(decisions.length).assertEqual(1);
    });

    it('saves_a_required_oauth_client_and_retries_begin', 0, async () => {
      await control({ 'oauthMode': 'client_required' });
      const controllers = fixtureMcpControllers();
      expect(await controllers.oauth.begin(oauthBeginInput())).assertFalse();
      const server = controllers.oauth.snapshot().setup;
      expect(server !== null).assertTrue();
      const update = mcpOAuthClientUpdateInput(server!, {
        clientId: 'fixture-client', clientSecret: '', scope: 'read', authorizationParams: 'prompt=consent',
      });
      expect(await controllers.oauth.saveAndBegin(update, oauthBeginInput())).assertTrue();
      expect(controllers.oauth.snapshot().open).assertTrue();
      expect(controllers.oauth.snapshot().setup?.revision).assertEqual(2);
      controllers.oauth.cancel();
      const state = await approvalsState();
      const updates = state['oauthClientUpdates'] as Record<string, Object>[];
      const begins = state['oauthBegins'] as Record<string, Object>[];
      expect(updates.length).assertEqual(1);
      expect(begins.length).assertEqual(2);
    });

    it('maps_settled_expired_dismissed_and_rich_ask_states', 0, async () => {
      const actions: AskActionView[] = [
        { 'id': 'allow', 'label': 'Allow' }, { 'id': 'deny', 'label': 'Deny' },
      ];
      const settled = blockView({
        'kind': 'ask', 'text': 'Allow shell?', 'approvalEffectId': 'effect-1', 'status': 'answered',
        'answer': 'allow', 'actions': actions,
      });
      expect(settled.ask?.approval?.settled).assertTrue();
      expect(approvalAnswerKind(settled.ask!.approval!, settled.ask!.actions)).assertEqual('Allowed once');
      const expired = blockView({
        'kind': 'ask', 'text': 'Allow shell?', 'approvalEffectId': 'effect-1', 'status': 'answered',
        'answer': 'allow', 'expired': true, 'actions': actions,
      });
      expect(expired.ask?.answerable).assertFalse();
      expect(approvalAnswerKind(expired.ask!.approval!, expired.ask!.actions)).assertEqual('Expired');
      const dismissed = blockView({
        'kind': 'ask', 'text': 'Allow shell?', 'approvalEffectId': 'effect-1', 'status': 'answered',
        'answer': 'deny', 'dismissed': true, 'actions': actions,
      });
      expect(dismissed.ask?.answerable).assertFalse();
      expect(approvalAnswerKind(dismissed.ask!.approval!, dismissed.ask!.actions)).assertEqual('Dismissed');
      const envelope: EmailEnvelopeView = { to: ['ada@example.com'], cc: [] };
      const rich = blockView({
        'kind': 'ask', 'text': 'Send email?', 'approvalEffectId': 'effect-1', 'status': 'pending',
        'detail': 'Subject\n\nBody', 'emailEnvelope': envelope,
        'emailRecipients': ['ada@example.com'], 'actions': actions,
      });
      expect(rich.ask?.approval?.email?.to.length).assertEqual(1);
      expect(rich.ask?.approval?.settled).assertFalse();
    });
  });
}
