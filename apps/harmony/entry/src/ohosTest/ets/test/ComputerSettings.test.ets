// B08b nullable RPC, execution configuration, paired-device HTTP and maintenance against the fixture.
import { afterEach, beforeAll, beforeEach, describe, expect, it } from '@ohos/hypium';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { app } from '../../../main/ets/app/app-state';
import { getJson, parseJsonObject, postJson } from '../../../main/ets/net/http';
import { asRecord } from '../../../main/ets/contract/decode';
import { captureContext, rpc, rpcNullable } from '../../../main/ets/net/rpc';
import { initServerStore, switchServer } from '../../../main/ets/net/server-store';
import { clearSessionToken, saveSessionToken, setSelectedSpace } from '../../../main/ets/net/session';
import { RpcError } from '../../../main/ets/net/errors';
import { computerTargetBody } from '../../../main/ets/features/computers/computer-rules';
import {
  decodeComputerUpdate, decodeComputerUpdates, decodeComputerSizeSetting, decodeExecutionConfiguration,
  decodeExecutionConnections, decodeHomeVersions,
} from '../../../main/ets/features/computers/computer-settings-rules';
import type {
  BotExecutionConfigurationView, ComputerUpdateView,
} from '../../../main/ets/features/computers/computer-settings-rules';
import { computerUpdates } from '../../../main/ets/features/computers/computer-updates-client';
import { listUserDevices, removeUserDevice } from '../../../main/ets/features/computers/user-devices';

const BASE = 'http://10.0.2.2:8787';
let stopWatch: (() => void) | null = null;

function context(): Context {
  return abilityDelegatorRegistry.getAbilityDelegator().getAppContext().getApplicationContext();
}

async function control(path: string, input: Record<string, Object>): Promise<void> {
  const response = await postJson(`${BASE}/${path}`, {}, JSON.stringify(input), 8000, 65536);
  expect(response.status).assertEqual(200);
}

async function state(): Promise<Record<string, Object>> {
  const response = await getJson(`${BASE}/__computerState`, {}, 8000, 4 * 1024 * 1024);
  return asRecord(parseJsonObject(response.body)) ?? {};
}

export default function computerSettingsTest() {
  describe('ComputerSettingsAgainstFixtureServer', () => {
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
      stopWatch?.();
      stopWatch = null;
      await clearSessionToken();
      setSelectedSpace('');
    });

    it('reads_nullable_execution_and_size_results_and_confirms_conflict_switch', 0, async () => {
      const context = await captureContext('space-fake');
      const input = computerTargetBody('bot-1');
      expect(await rpcNullable('executions/get', input, { context: context })).assertNull();
      const connections = decodeExecutionConnections(await rpc('executions/list', input, { context: context }));
      expect(connections?.length).assertEqual(1);
      const configuration: BotExecutionConfigurationView = {
        connectionId: 'connection-fixture', profileId: 'fixture-agent', revision: 1, model: null,
      };
      const configure: Record<string, Object> = {};
      configure['botId'] = 'bot-1';
      configure['configuration'] = JSON.parse(JSON.stringify(configuration)) as Object;
      configure['stopActiveRuns'] = false;
      const conflict: Record<string, Object> = {};
      conflict['executionConflict'] = true;
      await control('__computerSettings', conflict);
      try {
        await rpc('executions/configure', configure, { context: context });
        throw new Error('expected conflict');
      } catch (err) {
        expect(err instanceof RpcError).assertTrue();
        expect((err as RpcError).code).assertEqual('CONFLICT');
      }
      configure['stopActiveRuns'] = true;
      await rpc('executions/configure', configure, { context: context });
      const saved = decodeExecutionConfiguration(
        await rpcNullable('executions/get', input, { context: context }));
      expect(saved?.profileId).assertEqual('fixture-agent');

      const scope: Record<string, Object> = {};
      scope['scope'] = 'account';
      const initial = decodeComputerSizeSetting(
        await rpcNullable('cloudComputers/size/get', scope, { context: context }));
      expect(initial?.savedSize).assertEqual('standard');
      scope['size'] = 'large';
      await rpc('cloudComputers/size/set', scope, { context: context });
      const changed: Record<string, Object> = {};
      changed['scope'] = 'account';
      expect(decodeComputerSizeSetting(
        await rpcNullable('cloudComputers/size/get', changed, { context: context }))?.size).assertEqual('large');
    });

    it('lists_account_devices_without_space_header_and_removes_with_encoded_delete_and_404', 0, async () => {
      const oneDevice: Record<string, Object> = {};
      oneDevice['devices'] = JSON.parse(
        '[{"deviceId":"device / 1","name":"Office Mac","connected":true}]') as Object;
      await control('__computerSettings', oneDevice);
      expect((await listUserDevices()).length).assertEqual(1);
      await removeUserDevice('device / 1');
      let settings = asRecord((await state())['settings']);
      let requests = settings?.['deviceRequests'] as Object[];
      expect(requests.every((value: Object): boolean =>
        asRecord(value)?.['space'] === '')).assertTrue();
      expect(requests.some((value: Object): boolean =>
        asRecord(value)?.['path'] === '/api/devices/device%20%2F%201'
        && asRecord(value)?.['method'] === 'DELETE')).assertTrue();
      expect((await listUserDevices()).length).assertEqual(0);

      const gone: Record<string, Object> = {};
      gone['devices'] = JSON.parse(
        '[{"deviceId":"device-gone","name":"Offline PC","connected":false}]') as Object;
      gone['removeStatus'] = 404;
      await control('__computerSettings', gone);
      await removeUserDevice('device-gone');
      settings = asRecord((await state())['settings']);
      requests = settings?.['deviceRequests'] as Object[];
      expect(requests.some((value: Object): boolean =>
        asRecord(value)?.['path'] === '/api/devices/device-gone'
        && asRecord(value)?.['method'] === 'DELETE')).assertTrue();
      expect((await listUserDevices()).length).assertEqual(0);
    });

    it('recovers_through_the_shared_store_and_restores_home_then_dismisses_and_resets', 0, async () => {
      const broken: Record<string, Object> = {};
      broken['botId'] = 'bot-1';
      broken['state'] = 'error';
      broken['canUpdate'] = true;
      await control('__computerControl', broken);
      stopWatch = computerUpdates.watch();
      const recovery = await rpc('computer/recover', computerTargetBody('bot-1'));
      const decoded = decodeComputerUpdate(recovery);
      expect(decoded?.action).assertEqual('recover');
      await computerUpdates.start('bot-1', 'recover', async (): Promise<ComputerUpdateView> => decoded!);
      expect(computerUpdates.getSnapshot().openId).assertEqual(decoded!.id);
      const listed = decodeComputerUpdates(await rpc('computer/updates', {}));
      expect(listed?.length).assertEqual(1);
      await computerUpdates.dismiss(decoded!.id);
      expect(computerUpdates.getSnapshot().updates.length).assertEqual(0);

      const versions = decodeHomeVersions(await rpc('computer/homeVersions', computerTargetBody('bot-1')));
      expect(versions?.length).assertEqual(2);
      const restore = computerTargetBody('bot-1');
      restore['versionId'] = versions![0].id;
      await rpc('computer/restoreHomeVersion', restore);
      await rpc('computer/reset', computerTargetBody('bot-1'));
      expect(decodeComputerUpdates(await rpc('computer/updates', {}))?.length).assertEqual(0);
    });
  });
}
