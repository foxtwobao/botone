// B05 routines controllers against the strict in-memory fixture server.
import { afterEach, beforeAll, beforeEach, describe, expect, it } from '@ohos/hypium';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { app } from '../../../main/ets/app/app-state';
import { initServerStore, switchServer } from '../../../main/ets/net/server-store';
import { clearSessionToken, saveSessionToken, setSelectedSpace } from '../../../main/ets/net/session';
import { clearLastBot } from '../../../main/ets/net/last-bot';
import { getJson, parseJsonObject, postJson } from '../../../main/ets/net/http';
import { asRecord } from '../../../main/ets/contract/decode';
import { rpc } from '../../../main/ets/net/rpc';
import { integrationSender } from '../../../main/ets/features/integrations/catalog/integration-transport';
import type { IntegrationSend } from '../../../main/ets/features/integrations/catalog/integration-transport';
import { RoutinesController, RoutineRunsController } from '../../../main/ets/features/routines/routine-controller';
import { decodeRoutine } from '../../../main/ets/contract/decode-routines';
import type { RoutineView } from '../../../main/ets/contract/decode-routines';
import {
  addRoutineTrigger,
  draftFromRoutine,
  routineCopy,
  routineDraftEventTriggered,
  routineRunDestination,
  routineScheduleLocked,
  RoutineEditSession,
} from '../../../main/ets/features/routines/routine-rules';
import type { MobileRoutineDraft } from '../../../main/ets/features/routines/routine-rules';
import { routineEventMsgid } from '../../../main/ets/thread/block-view';
import { defaultCronPreset, presetWith } from '../../../main/ets/features/routines/routine-schedule';

const BASE = 'http://10.0.2.2:8787';

function context(): Context {
  return abilityDelegatorRegistry.getAbilityDelegator().getAppContext().getApplicationContext();
}

async function routineState(): Promise<Record<string, Object>> {
  const response = await getJson(`${BASE}/__routineState`, {}, 8000, 1024 * 1024);
  expect(response.status).assertEqual(200);
  return asRecord(parseJsonObject(response.body)) ?? {};
}

async function control(jsonBody: string): Promise<void> {
  const response = await postJson(`${BASE}/__routineControl`, {}, jsonBody, 8000, 65536);
  expect(response.status).assertEqual(200);
}

function dailyPreset() {
  return defaultCronPreset();
}

class ObjectDeferred {
  promise: Promise<Object>;
  private resolveValue: (value: Object) => void = (_value: Object): void => {};

  constructor() {
    this.promise = new Promise<Object>((resolve: (value: Object) => void): void => {
      this.resolveValue = resolve;
    });
  }

  resolve(value: Object): void {
    this.resolveValue(value);
  }
}

function routineJson(id: string, active: boolean): Object {
  return JSON.parse(`{"id":"${id}","botId":"bot-1","name":"${id}","prompt":"Do it",` +
    `"crons":["0 9 * * *"],"timezone":"UTC","active":${active},"notify":true,"inChat":false,` +
    `"webhookEnabled":false,"githubEnabled":false,"messageProvider":null,"emailSenders":null,` +
    `"eventFilters":{},"watch":null,"lastRunAt":null,"nextRunAt":null,"endsAt":null,` +
    `"createdAt":"2026-12-20T09:00:00.000Z"}`) as Object;
}

function routineView(id: string, active: boolean): RoutineView {
  const routine = decodeRoutine(routineJson(id, active));
  if (routine === null) throw new Error('test routine does not decode');
  return routine;
}

function historyJson(ids: string[], hasNext: boolean): Object {
  const rows = ids.map((id: string): string => `{"id":"${id}","botId":"bot-1","groupId":null,` +
    `"status":"completed","error":null,"createdAt":"2026-12-27T09:00:00.000Z",` +
    `"startedAt":"2026-12-27T09:00:00.000Z","lateSince":null,` +
    `"completedAt":"2026-12-27T09:01:00.000Z","messageId":null}`).join(',');
  const last = ids[ids.length - 1] ?? '';
  const cursor = hasNext ? `{"id":"${last}","createdAt":"2026-12-27T09:00:00.000Z"}` : 'null';
  return JSON.parse(`{"runs":[${rows}],"nextCursor":${cursor}}`) as Object;
}

async function flushMicrotasks(): Promise<void> {
  await Promise.resolve();
  await Promise.resolve();
}

export default function routinesTest() {
  const cancellations: (() => void)[] = [];
  const track = (cancel: () => void): void => { cancellations.push(cancel); };

  describe('RoutinesAgainstFixtureServer', () => {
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
      while (cancellations.length) cancellations.pop()!();
      await clearLastBot();
      await clearSessionToken();
      setSelectedSpace('');
    });

    it('loads_lists_toggles_and_rolls_back_without_losing_rows', 0, async () => {
      const controller = new RoutinesController(integrationSender('space-fake'), 'bot-1');
      track((): void => { controller.cancel(); });
      expect(await controller.load()).assertTrue();
      expect(controller.snapshot().routines.length).assertEqual(5);
      expect(controller.snapshot().routines[0].id).assertEqual('routine-daily');
      const daily = controller.routine('routine-daily')!;
      expect(await controller.setActive(daily, false)).assertTrue();
      expect(controller.routine(daily.id)!.active).assertFalse();
      let state = await routineState();
      let rows = state['routines'] as Record<string, Object>[];
      expect(rows.find((row): boolean => row['id'] === daily.id)!['active']).assertFalse();

      await control('{"failWrites":true}');
      expect(await controller.setActive(controller.routine(daily.id)!, true)).assertFalse();
      expect(controller.routine(daily.id)!.active).assertFalse();
      expect(controller.snapshot().actionError.length > 0).assertTrue();
      await control('{"failWrites":false,"failReads":true}');
      expect(await controller.load()).assertFalse();
      expect(controller.snapshot().routines.length).assertEqual(5);
      expect(controller.snapshot().error.length > 0).assertTrue();
      await control('{"failReads":false}');
      expect(await controller.load()).assertTrue();
      state = await routineState();
      rows = state['routines'] as Record<string, Object>[];
      expect(rows.length).assertEqual(5);
    });

    it('creates_edits_and_preserves_watch_and_github_triggers', 0, async () => {
      const controller = new RoutinesController(integrationSender('space-fake'), 'bot-1');
      track((): void => { controller.cancel(); });
      expect(await controller.load()).assertTrue();
      const daily = controller.routine('routine-daily')!;
      const renamed = draftFromRoutine(daily);
      renamed.name = 'Renamed daily';
      expect((await controller.save(renamed, daily, null, 'UTC')).ok).assertTrue();
      let state = await routineState();
      let rows = state['routines'] as Record<string, Object>[];
      let savedDaily = rows.find((row): boolean => row['id'] === daily.id)!;
      expect(savedDaily['name']).assertEqual('Renamed daily');
      expect(savedDaily['githubEnabled']).assertTrue();
      expect(savedDaily['webhookEnabled']).assertTrue();

      const watched = controller.routine('routine-watch')!;
      const watchDraft = draftFromRoutine(watched);
      watchDraft.name = 'Renamed watcher';
      expect((await controller.save(watchDraft, watched, null, 'UTC')).ok).assertTrue();
      state = await routineState();
      rows = state['routines'] as Record<string, Object>[];
      const savedWatch = rows.find((row): boolean => row['id'] === watched.id)!;
      expect(savedWatch['name']).assertEqual('Renamed watcher');
      expect((savedWatch['watch'] as Record<string, Object>)['kind']).assertEqual('http');

      const created = draftFromRoutine(controller.routine('routine-once')!);
      created.name = 'Evening review';
      created.prompt = 'Review the evening.';
      created.schedules = [dailyPreset(), presetWith(dailyPreset(), 'Advanced', undefined, undefined, undefined, '15 2 * * 1,3')];
      created.endsOn = '2027-02-01';
      const result = await controller.save(created, null, null, 'UTC');
      expect(result.ok).assertTrue();
      expect(result.created).assertTrue();
      state = await routineState();
      rows = state['routines'] as Record<string, Object>[];
      const inserted = rows.find((row): boolean => row['id'] === result.routine!.id)!;
      expect((inserted['crons'] as string[]).length).assertEqual(2);
      expect(inserted['endsAt']).assertEqual('2027-02-01T23:59:59.999Z');

      const invalid = draftFromRoutine(controller.routine('routine-once')!);
      invalid.name = 'Invalid cron';
      invalid.schedules = [presetWith(dailyPreset(), 'Advanced', undefined, undefined, undefined, 'not cron')];
      const refused = await controller.save(invalid, null, null, 'UTC');
      expect(refused.ok).assertFalse();
      expect(refused.error).assertEqual('cron');
    });

    it('copies_shared_routines_and_locks_one_shot_schedules', 0, async () => {
      const controller = new RoutinesController(integrationSender('space-fake'), 'bot-1');
      track((): void => { controller.cancel(); });
      expect(await controller.load()).assertTrue();
      const shared = controller.routine('routine-shared')!;
      const copied = routineCopy(shared, 'Team digest (copy)', Date.now())!;
      expect(copied.active).assertFalse();
      expect(copied.webhookEnabled).assertFalse();
      expect(copied.githubEnabled).assertFalse();
      const created = await controller.save(draftFromRoutine(copied), null, copied, 'UTC');
      expect(created.ok).assertTrue();
      expect(created.created).assertTrue();
      expect(created.routine!.active).assertFalse();
      expect(created.routine!.webhookEnabled).assertFalse();

      const once = controller.routine('routine-once')!;
      expect(routineScheduleLocked(once)).assertTrue();
      expect(routineCopy(once, 'Not allowed', Date.now()) === null).assertTrue();
      const changed = draftFromRoutine(once);
      changed.prompt = 'Changed one-shot';
      const updated = await controller.save(changed, once, null, 'UTC');
      expect(updated.ok).assertTrue();
      expect(updated.routine!.crons.join(',')).assertEqual('@once');
      expect(updated.routine!.prompt).assertEqual('Changed one-shot');
    });

    it('loads_email_messaging_and_saves_computer_preferences', 0, async () => {
      const controller = new RoutinesController(integrationSender('space-fake'), 'bot-1');
      track((): void => { controller.cancel(); });
      expect(await controller.load()).assertTrue();
      expect(await controller.loadAuxiliary()).assertTrue();
      expect(controller.snapshot().email?.address).assertEqual('alpha@example.com');
      expect(controller.snapshot().ownerDomain).assertEqual('example.com');
      expect(controller.snapshot().messagingApp).assertEqual('Slack');
      expect(controller.snapshot().chatApps.join(',')).assertEqual('slack');

      const base = controller.routine('routine-computer')!;
      const draft = draftFromRoutine(base);
      draft.useComputer = true;
      draft.sendToMessagingApp = false;
      const saved = await controller.save(draft, base, null, 'UTC');
      expect(saved.ok).assertTrue();
      expect(saved.routine!.useComputer).assertTrue();
      expect(saved.routine!.sendToMessagingApp).assertFalse();
      const withEvent = addRoutineTrigger(draft, 'webhook');
      expect(withEvent.useComputer).assertTrue();
      expect(routineDraftEventTriggered(withEvent, base)).assertTrue();
      const state = await routineState();
      const writes = state['writes'] as Record<string, Object>[];
      const update = writes.filter((row): boolean => row['procedure'] === '/rpc/routines/update').pop()!;
      expect((update['input'] as Record<string, Object>)['prompt']).assertEqual(base.prompt);
    });

    it('runs_now_and_pages_history_with_failures_and_destinations', 0, async () => {
      const controller = new RoutinesController(integrationSender('space-fake'), 'bot-1');
      track((): void => { controller.cancel(); });
      expect(await controller.load()).assertTrue();
      expect((await controller.runNow('routine-daily'))!.runId).assertEqual('run-test-1');
      await control('{"testRunError":true}');
      expect(await controller.runNow('routine-daily') === null).assertTrue();
      expect(controller.snapshot().actionError.length > 0).assertTrue();
      await control('{"testRunError":false}');

      const history = new RoutineRunsController(integrationSender('space-fake'), 'routine-daily');
      track((): void => { history.cancel(); });
      expect(await history.load()).assertTrue();
      expect(history.snapshot().runs.length).assertEqual(5);
      expect(history.snapshot().nextCursor !== null).assertTrue();
      expect(await history.loadOlder()).assertTrue();
      expect(history.snapshot().runs.length).assertEqual(8);
      expect(new Set<string>(history.snapshot().runs.map((run): string => run.id)).size).assertEqual(8);
      expect(history.snapshot().nextCursor === null).assertTrue();
      const failed = history.snapshot().runs.find((run): boolean => run.status === 'failed')!;
      expect(failed.error!.includes('rate limit')).assertTrue();
      expect(routineRunDestination(failed) === null).assertTrue();
      const replied = history.snapshot().runs.find((run): boolean => run.id === 'run-test-1')!;
      expect(routineRunDestination(replied)!.botId).assertEqual('bot-1');
      const grouped = history.snapshot().runs.find((run): boolean => run.id === 'run-daily-1')!;
      expect(routineRunDestination(grouped)!.groupId).assertEqual('group-1');

      await control('{"historyError":true}');
      expect(await history.load()).assertFalse();
      expect(history.snapshot().runs.length).assertEqual(8);
      await control('{"historyError":false}');
      expect(await history.load()).assertTrue();
    });

    it('installs_market_template_and_enables_its_routine', 0, async () => {
      const install: Record<string, Object> = {};
      install['slug'] = 'topic-watch';
      install['version'] = 2;
      await rpc('botMarketplace/install', install);
      const controller = new RoutinesController(integrationSender('space-fake'), 'market-topic-watch');
      track((): void => { controller.cancel(); });
      expect(await controller.load()).assertTrue();
      expect(controller.snapshot().routines.length).assertEqual(1);
      const routine = controller.snapshot().routines[0];
      expect(routine.name).assertEqual('Weekly digest');
      expect(routine.active).assertFalse();
      expect(routine.crons.join(',')).assertEqual('0 9 * * 1');
      expect(await controller.setActive(routine, true)).assertTrue();
      const state = await routineState();
      const rows = state['routines'] as Record<string, Object>[];
      expect(rows.find((row): boolean => row['id'] === routine.id)!['active']).assertTrue();
    });

    it('fixture_rejects_invalid_cron_and_missing_required_fields', 0, async () => {
      let refused = false;
      try {
        const input: Record<string, Object> = {};
        input['botId'] = 'bot-1';
        input['name'] = 'Bad schedule';
        input['prompt'] = 'Do it';
        input['crons'] = ['not cron'];
        input['timezone'] = 'UTC';
        await rpc('routines/create', input);
      } catch {
        refused = true;
      }
      expect(refused).assertTrue();
      refused = false;
      try {
        const input: Record<string, Object> = {};
        input['routineId'] = 'routine-daily';
        input['name'] = '';
        await rpc('routines/update', input);
      } catch {
        refused = true;
      }
      expect(refused).assertTrue();
    });

    it('freezes_the_edit_baseline_when_an_external_refresh_replaces_the_routine', 0, async () => {
      const controller = new RoutinesController(integrationSender('space-fake'), 'bot-1');
      track((): void => { controller.cancel(); });
      expect(await controller.load()).assertTrue();
      const initial = controller.routine('routine-daily')!;
      const session = new RoutineEditSession();
      session.start(initial);
      const draft = draftFromRoutine(session.value(initial.id)!);
      draft.name = 'Renamed';
      const external: Record<string, Object> = {};
      external['routineId'] = initial.id;
      external['prompt'] = 'Edited elsewhere';
      external['crons'] = ['0 10 * * *'];
      external['active'] = false;
      await rpc('routines/update', external);
      expect(await controller.load()).assertTrue();
      expect(controller.routine(initial.id)!.prompt).assertEqual('Edited elsewhere');
      const saved = await controller.save(draft, session.value(initial.id), null, 'UTC');
      expect(saved.ok).assertTrue();
      const state = await routineState();
      const writes = state['writes'] as Record<string, Object>[];
      const input = writes.filter((row): boolean => row['procedure'] === '/rpc/routines/update').pop()!['input'] as Record<string, Object>;
      expect(input['routineId']).assertEqual(initial.id);
      expect(input['name']).assertEqual('Renamed');
      expect(input['prompt']).assertUndefined();
      expect(input['crons']).assertUndefined();
      expect(input['active']).assertUndefined();
      expect(saved.routine!.prompt).assertEqual('Edited elsewhere');
      expect(saved.routine!.crons.join(',')).assertEqual('0 10 * * *');
      expect(saved.routine!.active).assertFalse();
      session.clear();
      expect(session.active()).assertFalse();
      expect(session.value(initial.id)).assertNull();
    });

    it('claims_a_missing_email_address_and_saves_an_email_trigger', 0, async () => {
      await control('{"emailBotId":"bot-1","emailAddress":null}');
      const controller = new RoutinesController(integrationSender('space-fake'), 'bot-1');
      track((): void => { controller.cancel(); });
      expect(await controller.load()).assertTrue();
      expect(await controller.loadAuxiliary()).assertTrue();
      expect(controller.snapshot().email!.domain).assertEqual('example.com');
      expect(controller.snapshot().email!.address).assertNull();
      let refused = false;
      try {
        const invalid: Record<string, Object> = {};
        invalid['botId'] = 'bot-1';
        invalid['name'] = 'not ok!';
        await rpc('bots/claimEmailAddress', invalid);
      } catch {
        refused = true;
      }
      expect(refused).assertTrue();
      expect(await controller.claimEmailAddress('claimed-alpha')).assertEqual('claimed-alpha@example.com');
      expect(controller.snapshot().email!.address).assertEqual('claimed-alpha@example.com');
      const base = controller.routine('routine-computer')!;
      const draft = addRoutineTrigger(draftFromRoutine(base), 'email');
      const saved = await controller.save(draft, base, null, 'UTC');
      expect(saved.ok).assertTrue();
      expect(saved.routine!.emailSenders).assertEqual('owner');
      const state = await routineState();
      const emails = state['emails'] as Record<string, Object>;
      expect((emails['bot-1'] as Record<string, Object>)['address']).assertEqual('claimed-alpha@example.com');
      const writes = state['writes'] as Record<string, Object>[];
      const input = writes.filter((row): boolean => row['procedure'] === '/rpc/routines/update').pop()!['input'] as Record<string, Object>;
      const subscriptions = input['subscriptions'] as Record<string, Object>[];
      expect(subscriptions[0]['kind']).assertEqual('email');
      expect(subscriptions[0]['senders']).assertEqual('owner');
    });

    it('does_not_let_an_older_list_read_roll_back_a_successful_active_write', 0, async () => {
      const stale = new ObjectDeferred();
      const write = new ObjectDeferred();
      const refresh = new ObjectDeferred();
      const initialRows = [routineJson('daily', true), routineJson('computer', false)] as Object;
      const updatedRows = [routineJson('daily', false), routineJson('computer', false)] as Object;
      let reads = 0;
      const send: IntegrationSend = (procedure: string, _input: Record<string, Object>): Promise<Object> => {
        if (procedure === 'routines/list') {
          reads += 1;
          if (reads === 1) return Promise.resolve(initialRows);
          if (reads === 2) return stale.promise;
          return refresh.promise;
        }
        if (procedure === 'routines/update') return write.promise;
        throw new Error(`unexpected ${procedure}`);
      };
      const controller = new RoutinesController(send, 'bot-1');
      track((): void => { controller.cancel(); });
      expect(await controller.load()).assertTrue();
      const staleRead = controller.load();
      const toggling = controller.setActive(controller.routine('daily')!, false);
      expect(controller.routine('daily')!.active).assertFalse();
      write.resolve(routineJson('daily', false));
      expect(await toggling).assertTrue();
      expect(reads).assertEqual(3);
      stale.resolve(initialRows);
      expect(await staleRead).assertFalse();
      expect(controller.routine('daily')!.active).assertFalse();
      refresh.resolve(updatedRows);
      await flushMicrotasks();
      expect(controller.snapshot().loading).assertFalse();
      expect(controller.routine('daily')!.active).assertFalse();
    });

    it('does_not_resurrect_a_deleted_row_when_an_older_list_read_arrives', 0, async () => {
      const stale = new ObjectDeferred();
      const write = new ObjectDeferred();
      const refresh = new ObjectDeferred();
      const initialRows = [routineJson('daily', true), routineJson('computer', false)] as Object;
      const updatedRows = [routineJson('computer', false)] as Object;
      let reads = 0;
      const send: IntegrationSend = (procedure: string, _input: Record<string, Object>): Promise<Object> => {
        if (procedure === 'routines/list') {
          reads += 1;
          if (reads === 1) return Promise.resolve(initialRows);
          if (reads === 2) return stale.promise;
          return refresh.promise;
        }
        if (procedure === 'routines/remove') return write.promise;
        throw new Error(`unexpected ${procedure}`);
      };
      const controller = new RoutinesController(send, 'bot-1');
      track((): void => { controller.cancel(); });
      expect(await controller.load()).assertTrue();
      const staleRead = controller.load();
      const removing = controller.remove('daily');
      write.resolve(JSON.parse('{"ok":true}') as Object);
      expect(await removing).assertTrue();
      expect(controller.routine('daily')).assertNull();
      expect(reads).assertEqual(3);
      stale.resolve(initialRows);
      expect(await staleRead).assertFalse();
      expect(controller.routine('daily')).assertNull();
      refresh.resolve(updatedRows);
      await flushMicrotasks();
      expect(controller.routine('daily')).assertNull();
      expect(controller.routine('computer') !== null).assertTrue();
    });

    it('coalesces_reads_during_overlapping_writes_without_leaking_a_reload', 0, async () => {
      const stale = new ObjectDeferred();
      const dailyWrite = new ObjectDeferred();
      const computerWrite = new ObjectDeferred();
      const refresh = new ObjectDeferred();
      const initialRows = [routineJson('daily', true), routineJson('computer', false)] as Object;
      const updatedRows = [routineJson('daily', false), routineJson('computer', true)] as Object;
      let reads = 0;
      const send: IntegrationSend = (procedure: string, input: Record<string, Object>): Promise<Object> => {
        if (procedure === 'routines/list') {
          reads += 1;
          if (reads === 1) return Promise.resolve(initialRows);
          if (reads === 2) return stale.promise;
          if (reads === 3) return refresh.promise;
          return Promise.resolve(updatedRows);
        }
        if (procedure === 'routines/update') {
          return input['routineId'] === 'daily' ? dailyWrite.promise : computerWrite.promise;
        }
        throw new Error(`unexpected ${procedure}`);
      };
      const controller = new RoutinesController(send, 'bot-1');
      track((): void => { controller.cancel(); });
      expect(await controller.load()).assertTrue();
      const staleRead = controller.load();
      const daily = controller.setActive(controller.routine('daily')!, false);
      const computer = controller.setActive(controller.routine('computer')!, true);
      expect(await controller.load()).assertFalse();
      expect(reads).assertEqual(2);
      dailyWrite.resolve(routineJson('daily', false));
      expect(await daily).assertTrue();
      expect(reads).assertEqual(2);
      stale.resolve(initialRows);
      expect(await staleRead).assertFalse();
      expect(controller.routine('daily')!.active).assertFalse();
      expect(controller.routine('computer')!.active).assertTrue();
      computerWrite.resolve(routineJson('computer', true));
      expect(await computer).assertTrue();
      expect(reads).assertEqual(3);
      refresh.resolve(updatedRows);
      await flushMicrotasks();
      expect(reads).assertEqual(3);
      expect(controller.routine('daily')!.active).assertFalse();
      expect(controller.routine('computer')!.active).assertTrue();
      expect(await controller.load()).assertTrue();
      expect(reads).assertEqual(4);
    });

    it('resets_older_pagination_on_refresh_and_ignores_the_late_old_page', 0, async () => {
      const oldPage = new ObjectDeferred();
      const refreshedPage = new ObjectDeferred();
      const newOlderPage = new ObjectDeferred();
      let calls = 0;
      const send: IntegrationSend = (procedure: string, _input: Record<string, Object>): Promise<Object> => {
        if (procedure !== 'routines/history') throw new Error(`unexpected ${procedure}`);
        calls += 1;
        if (calls === 1) return Promise.resolve(historyJson(['initial'], true));
        if (calls === 2) return oldPage.promise;
        if (calls === 3) return refreshedPage.promise;
        return newOlderPage.promise;
      };
      const history = new RoutineRunsController(send, 'routine-daily');
      track((): void => { history.cancel(); });
      expect(await history.load()).assertTrue();
      const staleOlder = history.loadOlder();
      expect(history.snapshot().loadingOlder).assertTrue();
      const refreshing = history.load();
      refreshedPage.resolve(historyJson(['fresh'], true));
      expect(await refreshing).assertTrue();
      expect(history.snapshot().loadingOlder).assertFalse();
      const nextOlder = history.loadOlder();
      expect(history.snapshot().loadingOlder).assertTrue();
      oldPage.resolve(historyJson(['stale-old'], false));
      expect(await staleOlder).assertFalse();
      expect(history.snapshot().loadingOlder).assertTrue();
      expect(history.snapshot().runs.map((run): string => run.id).join(',')).assertEqual('fresh');
      newOlderPage.resolve(historyJson(['fresh-older'], false));
      expect(await nextOlder).assertTrue();
      expect(history.snapshot().loadingOlder).assertFalse();
      expect(history.snapshot().runs.map((run): string => run.id).join(',')).assertEqual('fresh,fresh-older');
      expect(history.snapshot().nextCursor).assertNull();
    });

    it('maps_every_routine_event_to_the_upstream_msgid', 0, async () => {
      const changes = ['created', 'updated', 'enabled', 'disabled', 'deleted', 'ended'];
      const expected = ['Created routine "{name}"', 'Updated routine "{name}"', 'Enabled routine "{name}"',
        'Disabled routine "{name}"', 'Deleted routine "{name}"', 'Routine "{name}" ended'];
      for (let index = 0; index < changes.length; index++) {
        expect(routineEventMsgid(changes[index])).assertEqual(expected[index]);
      }
      expect(routineEventMsgid('archived')).assertEqual('');
    });
  });
}
