// Authenticated account HTTP adapter for paired devices. No Space header: this list belongs to the
// account, matching fetchAuthenticatedAccountJson on mobile.
import { http } from '@kit.NetworkKit';
import { parseJsonObject, requestJson, RPC_TIMEOUT_MS } from '../../net/http';
import { authHeaders } from '../../net/rpc';
import { currentApiBase } from '../../net/server-store';
import { currentSessionGeneration } from '../../net/session';
import { t } from '../../i18n/i18n';
import { listUserDevicesWith, removeUserDeviceWith } from './user-device-client';
import type { UserDeviceRequest, UserDeviceResponseView, UserDeviceSummaryView } from './user-device-client';

const MAX_USER_DEVICE_RESPONSE_BYTES: number = 64 * 1024;

function requestAt(base: string, generation: number): UserDeviceRequest {
  return async (path: string, method: string): Promise<UserDeviceResponseView> => {
    const headers: Record<string, string> = await authHeaders(null);
    if (base !== currentApiBase() || generation !== currentSessionGeneration()) throw new Error('Account changed');
    headers['origin'] = 'rakazo://';
    const response = await requestJson(method === 'DELETE' ? http.RequestMethod.DELETE : http.RequestMethod.GET,
      `${base}${path}`, headers, null, RPC_TIMEOUT_MS, MAX_USER_DEVICE_RESPONSE_BYTES);
    if (base !== currentApiBase() || generation !== currentSessionGeneration()) throw new Error('Account changed');
    return {
      ok: response.status >= 200 && response.status < 300,
      status: response.status,
      readBody: async (): Promise<Object | null> => {
        if (base !== currentApiBase() || generation !== currentSessionGeneration()) throw new Error('Account changed');
        return parseJsonObject(response.body);
      },
    };
  };
}

export function listUserDevices(): Promise<UserDeviceSummaryView[]> {
  return listUserDevicesWith(requestAt(currentApiBase(), currentSessionGeneration()), t('Could not load'));
}

export function removeUserDevice(deviceId: string): Promise<void> {
  return removeUserDeviceWith(requestAt(currentApiBase(), currentSessionGeneration()), deviceId, t('Could not remove'));
}
