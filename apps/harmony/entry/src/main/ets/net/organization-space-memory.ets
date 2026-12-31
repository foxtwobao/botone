// The Space this device last opened in each organization (mobile api-server's ORGANIZATION_SPACES_KEY),
// so switching back reopens it. It belongs with the selected Space: the same account session, kept
// beside it and cleared with it. A missing or damaged value reads as no memory.
import { hilog } from '@kit.PerformanceAnalysisKit';
import { assetGetString, assetPutString, assetRemoveString } from './asset-store';

const KEY = 'rakazo.org_spaces';

/** Organization id → the Space last opened in it; only string values count. */
export async function loadOrganizationSpaces(): Promise<Record<string, string>> {
  const spaces: Record<string, string> = {};
  try {
    const raw = await assetGetString(KEY);
    if (raw) {
      const parsed = JSON.parse(raw) as Record<string, Object>;
      if (parsed !== null && typeof parsed === 'object') {
        for (const key of Object.keys(parsed)) {
          const value = parsed[key];
          if (typeof value === 'string') spaces[key] = value as string;
        }
      }
    }
  } catch (err) {
    return {};
  }
  return spaces;
}

export async function rememberOrganizationSpace(spaces: Record<string, string>, organizationId: string,
  spaceId: string): Promise<void> {
  spaces[organizationId] = spaceId;
  await assetPutString(KEY, JSON.stringify(spaces));
}

/** Forgets every remembered Space; a failure is only reported, never surfaced to the caller. */
export async function clearOrganizationSpaces(): Promise<void> {
  try {
    await assetRemoveString(KEY);
  } catch (err) {
    hilog.warn(0, 'SpaceSelection', 'Could not clear the remembered organization Spaces');
  }
}
