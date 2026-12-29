// B08a computer controllers against the strict offline fixture. ArkWeb rendering and taps are
// covered by smoke.mjs; these tests exercise real RPC, decoders and lifecycle cleanup.
import { afterEach, beforeAll, beforeEach, describe, expect, it } from '@ohos/hypium';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { app } from '../../../main/ets/app/app-state';
import { initServerStore, switchServer } from '../../../main/ets/net/server-store';
import { clearSessionToken, saveSessionToken, setSelectedSpace } from '../../../main/ets/net/session';
import { getJson, parseJsonObject, postJson } from '../../../main/ets/net/http';
import { asRecord } from '../../../main/ets/contract/decode';
import { rpc } from '../../../main/ets/net/rpc';
import { queryCache } from '../../../main/ets/query/query-cache';
import { computerSessionDeps, computerSessionTimers } from '../../../main/ets/features/computers/computer-client';
import { ComputerSession } from '../../../main/ets/features/computers/computer-session';
import type { ComputerStatusView } from '../../../main/ets/features/computers/computer-rules';
import {
  ComputerReconnect, answerableComputerMessageIds, computerCardCanAnswer, computerPreviewBody,
  computerReleaseBody, computerTargetBody, decodeComputerStatus, embeddableScreenUrl, releaseComputerCard,
} from '../../../main/ets/features/computers/computer-rules';
import type { ComputerCardReleaseRequest } from '../../../main/ets/features/computers/computer-rules';
import type { ThreadSnapshot } from '../../../main/ets/thread/thread-snapshot';
import { blockView, TIER_FULL, TIER_PLACEHOLDER } from '../../../main/ets/thread/block-view';
import { ComputerOrientationController } from '../../../main/ets/features/computers/computer-orientation';
import type { ComputerOrientationHost } from '../../../main/ets/features/computers/computer-orientation';

const BASE = 'http://10.0.2.2:8787';
let mounted: ComputerSession | null = null;

function context(): Context {
  return abilityDelegatorRegistry.getAbilityDelegator().getAppContext().getApplicationContext();
}

async function control(input: Record<string, Object>): Promise<void> {
  const response = await postJson(`${BASE}/__computerControl`, {}, JSON.stringify(input), 8000, 65536);
  expect(response.status).assertEqual(200);
}

async function state(): Promise<Record<string, Object>> {
  const response = await getJson(`${BASE}/__computerState`, {}, 8000, 4 * 1024 * 1024);
  return asRecord(parseJsonObject(response.body)) ?? {};
}

async function until(check: () => boolean | Promise<boolean>): Promise<void> {
  for (let attempt = 0; attempt < 250; attempt += 1) {
    if (await check()) return;
    await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 20); });
  }
  throw new Error('Computer fixture condition did not arrive');
}

function computerOf(body: Record<string, Object>, botId: string = 'bot-1'): Record<string, Object> {
  const computers = asRecord(body['computers']);
  const computer = computers === null ? null : asRecord(computers[botId]);
  if (computer === null) throw new Error('Missing computer fixture');
  return computer;
}

async function mount(): Promise<ComputerSession> {
  const session = new ComputerSession(computerSessionDeps(), computerSessionTimers());
  mounted = session;
  session.start('bot-1');
  await session.refresh(true);
  return session;
}

function cardSnapshot(status: string, userId: string): ThreadSnapshot {
  return {
    threadId: 'thread-1', cursor: 1, olderCursor: null,
    messages: [{
      id: 'message-1', threadId: 'thread-1', role: 'bot', runId: 'run-1',
      blocks: [{ 'kind': 'computer', 'state': 'Needs you', 'text': 'Sign in' }],
      createdAt: '2026-12-28T00:00:00.000Z',
    }],
    run: null,
    activeRuns: [{
      id: 'run-1', botId: 'bot-1', threadId: 'thread-1', taskId: 'run-1', status: status,
      trigger: 'user', routineId: null, userId: userId, modelProvider: null, modelId: null,
      error: null, startedAt: null, completedAt: null, createdAt: '2026-12-28T00:00:00.000Z',
    }],
  };
}

export default function computerTest() {
  describe('ComputerAgainstFixtureServer', () => {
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
    });

    afterEach(async () => {
      mounted?.dispose();
      mounted = null;
      await clearSessionToken();
      setSelectedSpace('');
      queryCache.clear();
    });

    it('loads_running_status_screen_and_takeover_then_releases_the_held_lease', 0, async () => {
      const session = await mount();
      expect(session.status?.state).assertEqual('running');
      expect(session.screenUrl?.includes('/__computerScreen')).assertTrue();
      expect(embeddableScreenUrl(session.screenUrl, BASE)?.startsWith(BASE)).assertTrue();
      expect(await session.openComputer(true)).assertTrue();
      expect(session.hasControl()).assertTrue();
      expect(session.loadedScreenUrl?.includes('view_only=false')).assertTrue();
      expect(session.open).assertTrue();
      await session.closeComputer();
      const fixture = computerOf(await state());
      const releases = fixture['releases'] as Object[];
      expect(releases.length).assertEqual(1);
      expect((releases[0] as Record<string, Object>)['leaseId']).assertEqual('lease-bot-1-1');
      expect(session.open).assertFalse();
    });

    it('polls_new_status_without_a_signal_and_refreshes_on_foreground', 0, async () => {
      const session = await mount();
      const waiting: Record<string, Object> = {};
      waiting['botId'] = 'bot-1';
      waiting['takeoverRequested'] = true;
      await control(waiting);
      await until((): boolean => session.status?.takeoverRequested === true);
      expect(session.status?.takeoverRequested).assertTrue();
      session.setForeground(false);
      waiting['takeoverRequested'] = false;
      await control(waiting);
      session.setForeground(true);
      await until((): boolean => session.status?.takeoverRequested === false);
      expect(session.status?.takeoverRequested).assertFalse();
    });

    it('answers_only_own_waiting_computer_run_and_blocks_direct_release_writes', 0, async () => {
      const own = cardSnapshot('waiting_takeover', 'user-fake');
      const other = cardSnapshot('waiting_takeover', 'user-other');
      const ended = cardSnapshot('completed', 'user-fake');
      expect(answerableComputerMessageIds(own, 'user-fake').has('message-1')).assertTrue();
      expect(answerableComputerMessageIds(other, 'user-fake').has('message-1')).assertFalse();
      expect(answerableComputerMessageIds(ended, 'user-fake').has('message-1')).assertFalse();
      let sends = 0;
      const send = async (_body: Record<string, Object>): Promise<Object> => {
        sends += 1;
        const response: Record<string, Object> = {};
        return response;
      };
      const request: ComputerCardReleaseRequest = {
        state: 'Needs you', canRelease: true, botId: 'bot-1', runId: 'run-1',
        readOnly: false, reason: 'done',
      };
      expect(await releaseComputerCard(request, send)).assertTrue();
      const otherRequest: ComputerCardReleaseRequest = {
        state: request.state,
        canRelease: answerableComputerMessageIds(other, 'user-fake').has('message-1'),
        botId: request.botId, runId: request.runId, readOnly: false, reason: request.reason,
      };
      expect(await releaseComputerCard(otherRequest, send)).assertFalse();
      const endedRequest: ComputerCardReleaseRequest = {
        state: request.state,
        canRelease: answerableComputerMessageIds(ended, 'user-fake').has('message-1'),
        botId: request.botId, runId: request.runId, readOnly: false, reason: request.reason,
      };
      expect(await releaseComputerCard(endedRequest, send)).assertFalse();
      const archivedRequest: ComputerCardReleaseRequest = {
        state: request.state, canRelease: true, botId: request.botId, runId: request.runId,
        readOnly: true, reason: request.reason,
      };
      expect(await releaseComputerCard(archivedRequest, send)).assertFalse();
      expect(sends).assertEqual(1);
    });

    it('boots_an_asleep_computer_switches_private_mode_and_cleans_disk', 0, async () => {
      const sleeping: Record<string, Object> = {};
      sleeping['botId'] = 'bot-1';
      sleeping['state'] = 'suspended';
      await control(sleeping);
      const session = await mount();
      expect(session.status?.state).assertEqual('suspended');
      expect(await session.openComputer(false)).assertTrue();
      expect(session.status?.state).assertEqual('running');
      const switched = await session.setMode('dedicated');
      if (!switched) throw new Error(`Mode switch failed: ${session.error}; state=${session.status?.state ?? 'null'}; mode=${session.status?.mode ?? 'null'}`);
      expect(switched).assertTrue();
      await until((): boolean => session.status?.state === 'running');
      expect(session.status?.mode).assertEqual('dedicated');
      const disk: Record<string, Object> = {};
      disk['botId'] = 'bot-1';
      disk['diskFullPercent'] = 90;
      await control(disk);
      await session.refresh(true);
      expect(session.status?.diskFullPercent).assertEqual(90);
      session.dismissDiskWarning();
      expect(session.status?.diskFullPercent === undefined).assertTrue();
      const consent: Record<string, Object> = {};
      consent['scope'] = 'fake-consent-scope';
      consent['version'] = '2026-11-12';
      consent['keys'] = ['model-key', 'memory-key'];
      await rpc('aiConsent/allow', consent);
      expect(await session.cleanUpDisk()).assertTrue();
      const fixture = computerOf(await state());
      expect(fixture['mode']).assertEqual('dedicated');
      expect(fixture['diskDismissedPercent']).assertEqual(90);
      const response = await getJson(`${BASE}/__requests`, {}, 8000, 4 * 1024 * 1024);
      const requests = parseJsonObject(response.body)?.['requests'] as Object[];
      expect(requests.some((entry: Object): boolean =>
        (entry as Record<string, Object>)['path'] === '/rpc/threads/send')).assertTrue();
    });

    it('shows_allowance_without_retry_and_recovers_an_ordinary_boot_failure', 0, async () => {
      const allowance: Record<string, Object> = {};
      allowance['botId'] = 'bot-1';
      allowance['state'] = 'suspended';
      allowance['failNextBoot'] = 'allowance';
      await control(allowance);
      const session = await mount();
      expect(await session.openComputer(false).catch((): boolean => false)).assertFalse();
      expect(session.error).assertEqual('No computer hours left.');
      expect(session.canRetry()).assertFalse();
      const failure: Record<string, Object> = {};
      failure['botId'] = 'bot-1';
      failure['failNextBoot'] = 'failure';
      await control(failure);
      expect(await session.retryBoot().catch((): boolean => false)).assertFalse();
      expect(session.error).assertEqual('');
      expect(session.canRetry()).assertTrue();
      expect(await session.retryBoot()).assertTrue();
      expect(session.status?.state).assertEqual('running');
      expect(session.canRetry()).assertFalse();
    });

    it('refuses_another_members_lease_then_takes_control_when_free', 0, async () => {
      const input: Record<string, Object> = {};
      input['botId'] = 'bot-1';
      input['control'] = 'other';
      await control(input);
      const session = await mount();
      expect(session.status?.controlledByOther).assertTrue();
      expect(await session.openComputer(true).catch((): boolean => false)).assertFalse();
      expect(session.error).assertEqual('Someone else is using this computer');
      expect(session.hasControl()).assertFalse();
      input['control'] = 'none';
      await control(input);
      await session.refresh(true);
      expect(await session.openComputer(true)).assertTrue();
      expect(session.hasControl()).assertTrue();
    });

    it('changes_keep_awake_hours_and_restores_automatic_sleep', 0, async () => {
      const session = await mount();
      expect(session.status?.awakeUntil === null).assertTrue();
      expect(await session.keepAwake(4)).assertTrue();
      expect(typeof session.status?.awakeUntil).assertEqual('string');
      expect(computerOf(await state())['awakeHours']).assertEqual(4);
      expect(await session.keepAwake(0)).assertTrue();
      expect(session.status?.awakeUntil === null).assertTrue();
      expect(computerOf(await state())['awakeHours']).assertEqual(0);
    });

    it('hands_a_real_boot_deadline_to_status_without_a_second_boot', 0, async () => {
      const input: Record<string, Object> = {};
      input['botId'] = 'bot-1';
      input['state'] = 'suspended';
      input['bootDelayMs'] = 300;
      await control(input);
      const deps = computerSessionDeps();
      deps.call = (proc: string, body: Record<string, Object>, timeoutMs?: number): Promise<Object> =>
        rpc(proc, body, { timeoutMs: proc === 'computer/boot' ? 50 : timeoutMs });
      const session = new ComputerSession(deps, computerSessionTimers());
      mounted = session;
      session.start('bot-1');
      await session.refresh(true);
      expect(await session.openComputer(false)).assertFalse();
      expect(session.error).assertEqual('');
      await until((): boolean => session.status?.state === 'running');
      expect(computerOf(await state())['bootAttempts']).assertEqual(1);
      expect(session.canRetry()).assertFalse();
    });

    it('decodes_computer_cards_and_sends_only_allowed_release_payloads', 0, async () => {
      const raw: Record<string, Object> = {};
      raw['kind'] = 'computer';
      raw['state'] = 'Needs you';
      raw['text'] = 'Please sign in';
      const view = blockView(raw);
      expect(view.tier).assertEqual(TIER_FULL);
      expect(view.computer?.state).assertEqual('Needs you');
      expect(view.computer?.text).assertEqual('Please sign in');
      expect(computerCardCanAnswer('Needs you', true, 'bot-1', 'run-1', false)).assertTrue();
      expect(computerCardCanAnswer('Needs you', true, 'bot-1', 'run-1', true)).assertFalse();
      expect(computerCardCanAnswer('Needs you', false, 'bot-1', 'run-1', false)).assertFalse();
      await rpc('computer/preview', computerPreviewBody('bot-1', 'run-1'));
      await rpc('computer/release', computerReleaseBody('bot-1', 'skipped', 'run-1'));
      const fixture = computerOf(await state());
      const releases = fixture['releases'] as Object[];
      expect(releases.length).assertEqual(1);
      expect((releases[0] as Record<string, Object>)['reason']).assertEqual('skipped');
      expect((releases[0] as Record<string, Object>)['runId']).assertEqual('run-1');
      const missing: Record<string, Object> = {};
      missing['kind'] = 'computer';
      missing['text'] = 'Missing state';
      expect(blockView(missing).tier).assertEqual(TIER_PLACEHOLDER);
    });

    it('uses_the_reconnect_budget_and_restores_orientation_exactly_once', 0, async () => {
      const reconnect = new ComputerReconnect();
      expect(reconnect.report('failed', 0)).assertEqual('error');
      expect(reconnect.report('connected', 1)).assertEqual('none');
      expect(reconnect.report('disconnected', 2)).assertEqual('reconnect');
      expect(reconnect.delayMs()).assertEqual(1000);
      reconnect.loaded();
      expect(reconnect.report('failed', 3)).assertEqual('reconnect');
      expect(reconnect.delayMs()).assertEqual(2000);
      const applied: number[] = [];
      const host: ComputerOrientationHost = {
        read: (): number => 1,
        apply: async (value: number): Promise<void> => { applied.push(value); },
      };
      const orientation = new ComputerOrientationController();
      await orientation.landscape(host);
      await orientation.restore();
      await orientation.restore();
      expect(JSON.stringify(applied)).assertEqual('[2,1]');
    });

    it('bounds_renderer_recovery_and_clears_it_on_manual_retry', 0, async () => {
      const session = await mount();
      expect(await session.openComputer(false)).assertTrue();
      session.onRendererLost();
      session.onRendererLost();
      session.onRendererLost();
      expect(session.screenError).assertEqual('');
      session.onRendererLost();
      expect(session.screenError.length > 0).assertTrue();
      await session.reloadScreen(true);
      expect(session.screenError).assertEqual('');
    });

    it('drops_late_status_after_dispose_and_stops_heartbeat_writes', 0, async () => {
      const session = await mount();
      await until((): boolean => session.heartbeatCount > 0);
      session.noteInput();
      const before = computerOf(await state())['heartbeatCount'] as number;
      session.dispose();
      mounted = null;
      await session.refresh(true);
      const after = computerOf(await state())['heartbeatCount'] as number;
      expect(after).assertEqual(before);
      expect(session.isActive()).assertFalse();
      expect(session.status === null).assertTrue();
      expect(decodeComputerStatus(await rpc('computer/status', computerTargetBody('bot-1')))?.state)
        .assertEqual('running');
    });
  });
}
