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
import { RoutinesController, RoutineRunsController } from '../../../main/ets/features/routines/routine-controller';
import {
  addRoutineTrigger,
  draftFromRoutine,
  routineCopy,
  routineDraftEventTriggered,
  routineRunDestination,
  routineScheduleLocked,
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
      draft.rememberItems = true;
      draft.sendToMessagingApp = false;
      const saved = await controller.save(draft, base, null, 'UTC');
      expect(saved.ok).assertTrue();
      expect(saved.routine!.useComputer).assertTrue();
      expect(saved.routine!.rememberItems).assertTrue();
      expect(saved.routine!.sendToMessagingApp).assertFalse();
      const withEvent = addRoutineTrigger(draft, 'webhook');
      expect(withEvent.useComputer).assertFalse();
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
