// B08b wire views and pure ports of the core/contracts computer-settings rules.
import { asRecord, readBoolean, readString } from '../../contract/decode';

export const SAME_AS_ACCOUNT_SIZE: string = 'account';
export const COMPUTER_UPDATE_STAGES: string[] = [
  'preparing', 'saving', 'recreating', 'restoring', 'reconnecting',
];
export const COMPUTER_SIZES: string[] = ['standard', 'large', 'xlarge'];
export const AWAKE_HOURS: number[] = [0, 1, 4, 8, 24];

export interface ComputerUpdateView {
  canReleaseReservation?: boolean;
  action: string;
  id: string;
  botId: string;
  name: string;
  mode: string;
  status: string;
  stage: string;
}

export interface ComputerHomeVersionView {
  id: string;
  savedAt: string;
}

export interface HomeVersionChoiceView {
  key: string;
  label: string;
}

export interface ComputerSizeSettingView {
  savedSize: string | null;
  size: string | null;
  available: string[];
  canManage: boolean;
}

export interface ComputerSizeSaveView {
  kind: string;
  size?: string | null;
}

function validSize(value: string | null): boolean {
  return value !== null && COMPUTER_SIZES.includes(value);
}

export function decodeComputerUpdates(value: Object | null | undefined): ComputerUpdateView[] | null {
  if (!Array.isArray(value)) return null;
  const updates: ComputerUpdateView[] = [];
  for (const item of value as Object[]) {
    const record = asRecord(item);
    if (record === null) return null;
    const action = readString(record, 'action');
    const id = readString(record, 'id');
    const botId = readString(record, 'botId');
    const name = readString(record, 'name');
    const mode = readString(record, 'mode');
    const status = readString(record, 'status');
    const stage = readString(record, 'stage');
    if ((action !== 'update' && action !== 'recover') || !id || !botId || name === null
      || (mode !== 'team' && mode !== 'dedicated')
      || (status === null || !['queued', 'running', 'interrupted', 'completed', 'failed'].includes(status))
      || (stage === null || !COMPUTER_UPDATE_STAGES.includes(stage))) return null;
    const update: ComputerUpdateView = {
      action: action, id: id, botId: botId, name: name, mode: mode, status: status, stage: stage,
    };
    const canRelease = record['canReleaseReservation'];
    if (canRelease !== undefined && typeof canRelease !== 'boolean') return null;
    if (typeof canRelease === 'boolean') update.canReleaseReservation = canRelease as boolean;
    updates.push(update);
  }
  return updates;
}

export function decodeComputerUpdate(value: Object | null | undefined): ComputerUpdateView | null {
  const updates = decodeComputerUpdates(value === null || value === undefined ? null : [value]);
  return updates !== null && updates.length === 1 ? updates[0] : null;
}

export function decodeHomeVersions(value: Object | null | undefined): ComputerHomeVersionView[] | null {
  if (!Array.isArray(value)) return null;
  const versions: ComputerHomeVersionView[] = [];
  for (const item of value as Object[]) {
    const record = asRecord(item);
    const id = record === null ? null : readString(record, 'id');
    const savedAt = record === null ? null : readString(record, 'savedAt');
    if (!id || savedAt === null || !Number.isFinite(Date.parse(savedAt))) return null;
    versions.push({ id: id, savedAt: savedAt });
  }
  return versions;
}

export function decodeComputerSizeSetting(value: Object | null | undefined): ComputerSizeSettingView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const savedRaw = record['savedSize'];
  const sizeRaw = record['size'];
  const savedSize = typeof savedRaw === 'string' ? savedRaw as string : null;
  const size = typeof sizeRaw === 'string' ? sizeRaw as string : null;
  const availableRaw = record['available'];
  const canManage = readBoolean(record, 'canManage');
  if ((savedRaw !== null && (typeof savedRaw !== 'string' || !validSize(savedSize)))
    || (sizeRaw !== null && (typeof sizeRaw !== 'string' || !validSize(size)))
    || !Array.isArray(availableRaw) || canManage === null) return null;
  const available: string[] = [];
  for (const item of availableRaw as Object[]) {
    if (typeof item !== 'string' || !validSize(item as string)) return null;
    available.push(item as string);
  }
  return { savedSize: savedSize, size: size, available: available, canManage: canManage };
}

export function computerUpdateStages(action: string): string[] {
  return action === 'recover' ? COMPUTER_UPDATE_STAGES.filter((stage: string): boolean => stage !== 'saving')
    : [...COMPUTER_UPDATE_STAGES];
}

export function computerUpdateNeedsAttention(update: ComputerUpdateView): boolean {
  return update.status === 'failed' || update.status === 'interrupted';
}

export function computerRepairErrorVisible(repairVisible: boolean, error: string): boolean {
  return repairVisible && error.length > 0;
}

export function computerRestoreErrorVisible(homeError: boolean, choiceCount: number, error: string): boolean {
  return !homeError && choiceCount > 0 && error.length > 0;
}

export function applySavedComputerSize(setting: ComputerSizeSettingView | null | undefined,
  size: string | null): ComputerSizeSettingView | undefined {
  if (!setting) return undefined;
  const shown = size === null || setting.available.includes(size) ? size : setting.size;
  return { savedSize: size, size: shown, available: [...setting.available], canManage: setting.canManage };
}

export function computerSizeChoice(size: string, savedSize: string | null, available: string[]): string {
  if (!available.includes(size)) return 'upgrade';
  return size === savedSize ? 'unchanged' : 'save';
}

export function computerSizeOptions(scope: string): string[] {
  return scope === 'space' ? [SAME_AS_ACCOUNT_SIZE, ...COMPUTER_SIZES] : [...COMPUTER_SIZES];
}

export function pickComputerSize(value: string, setting: ComputerSizeSettingView): ComputerSizeSaveView {
  if (value === SAME_AS_ACCOUNT_SIZE) {
    return setting.savedSize === null && setting.size === null
      ? { kind: 'unchanged' } : { kind: 'save', size: null };
  }
  if (!validSize(value)) return { kind: 'unchanged' };
  const choice = computerSizeChoice(value, setting.savedSize, setting.available);
  return choice === 'unchanged' ? { kind: 'unchanged' } : { kind: choice, size: value };
}

export function homeVersionChoices(versions: ComputerHomeVersionView[], locale: string): HomeVersionChoiceView[] {
  const options: Intl.DateTimeFormatOptions = { dateStyle: 'medium', timeStyle: 'short' };
  const format = new Intl.DateTimeFormat(locale || undefined, options);
  return versions.map((version: ComputerHomeVersionView): HomeVersionChoiceView => ({
    key: version.id, label: format.format(new Date(version.savedAt)),
  }));
}

/** ArkTS object fields cannot use a null literal; JSON preserves the wire's explicit null. */
export function nullableObject(value: string | null): Object {
  if (value !== null) return value;
  const record: Record<string, Object> = JSON.parse('{"value":null}') as Record<string, Object>;
  return record['value'];
}
