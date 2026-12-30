// Port of core user-device-client: account-scoped HTTP, not RPC. A 404 list is empty and a 404
// removal is already gone; malformed successful bodies fail closed instead of rendering raw data.
import { asRecord, readBoolean, readString } from '../../contract/decode';

export const USER_DEVICE_PATH: string = '/api/devices';

export interface UserDeviceSummaryView {
  deviceId: string;
  name: string;
  platform?: string;
  connected: boolean;
  bound?: boolean;
}

export interface UserPhoneSummaryView {
  deviceId: string;
  name: string;
}

export interface UserDeviceListView {
  devices: UserDeviceSummaryView[];
  phones: UserPhoneSummaryView[];
}

export interface UserDeviceResponseView {
  ok: boolean;
  status: number;
  readBody: () => Promise<Object | null>;
}

export type UserDeviceRequest = (path: string, method: string) => Promise<UserDeviceResponseView>;

export function decodeUserDeviceList(value: Object | null | undefined): UserDeviceListView | null {
  const record = asRecord(value);
  const devicesRaw = record?.['devices'];
  if (record === null || !Array.isArray(devicesRaw)) return null;
  const devices: UserDeviceSummaryView[] = [];
  for (const item of devicesRaw as Object[]) {
    const device = asRecord(item);
    if (device === null) return null;
    const deviceId = readString(device, 'deviceId');
    const name = readString(device, 'name');
    const connected = readBoolean(device, 'connected');
    if (!deviceId || name === null || connected === null) return null;
    const view: UserDeviceSummaryView = { deviceId: deviceId, name: name, connected: connected };
    const platform = device['platform'];
    const bound = device['bound'];
    if (platform !== undefined && typeof platform !== 'string') return null;
    if (bound !== undefined && typeof bound !== 'boolean') return null;
    if (typeof platform === 'string') view.platform = platform as string;
    if (typeof bound === 'boolean') view.bound = bound as boolean;
    devices.push(view);
  }
  const phones: UserPhoneSummaryView[] = [];
  const phonesRaw = record['phones'];
  if (phonesRaw !== undefined) {
    if (!Array.isArray(phonesRaw)) return null;
    for (const item of phonesRaw as Object[]) {
      const phone = asRecord(item);
      const deviceId = phone === null ? null : readString(phone, 'deviceId');
      const name = phone === null ? null : readString(phone, 'name');
      if (!deviceId || name === null) return null;
      phones.push({ deviceId: deviceId, name: name });
    }
  }
  return { devices: devices, phones: phones };
}

export async function listPairedDevicesWith(request: UserDeviceRequest,
  failureMessage: string): Promise<UserDeviceListView> {
  const response = await request(USER_DEVICE_PATH, 'GET');
  if (response.status === 404) return { devices: [], phones: [] };
  if (!response.ok) throw new Error(failureMessage);
  try {
    const decoded = decodeUserDeviceList(await response.readBody());
    if (decoded === null) throw new Error(failureMessage);
    return decoded;
  } catch (err) {
    throw new Error(failureMessage);
  }
}

export async function listUserDevicesWith(request: UserDeviceRequest,
  failureMessage: string): Promise<UserDeviceSummaryView[]> {
  return (await listPairedDevicesWith(request, failureMessage)).devices;
}

export async function removeUserDeviceWith(request: UserDeviceRequest, deviceId: string,
  failureMessage: string): Promise<void> {
  const response = await request(`${USER_DEVICE_PATH}/${encodeURIComponent(deviceId)}`, 'DELETE');
  if (!response.ok && response.status !== 404) throw new Error(failureMessage);
}
