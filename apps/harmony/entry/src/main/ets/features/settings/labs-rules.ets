// B10: the finished features an account opts into from Settings (contracts labs.ts, i18n
// workspace-apps.ts). The saved list may hold features this release no longer knows: only the
// known ones are listed, and a switch keeps the others.
import { t } from '../../i18n/i18n';

export const LAB_FEATURES: string[] = ['dashboard', 'mail', 'calendar'];

export function hasLab(stored: string[] | null | undefined, feature: string): boolean {
  return stored?.includes(feature) ?? false;
}

/** The saved list, keeping only features this release still knows. */
export function parseLabs(stored: string[] | null | undefined): string[] {
  return LAB_FEATURES.filter((feature: string): boolean => hasLab(stored, feature));
}

/** The account's choices after one switch moved. */
export function withLab(stored: string[] | null | undefined, feature: string, enabled: boolean): string[] {
  return LAB_FEATURES.filter((lab: string): boolean => lab === feature ? enabled : hasLab(stored, lab));
}

export function labToggleInput(feature: string, enabled: boolean): Record<string, Object> {
  const toggle: Record<string, Object> = { 'feature': feature, 'enabled': enabled };
  const body: Record<string, Object> = { 'labToggle': toggle };
  return body;
}

export function labTitle(feature: string): string {
  return feature === 'dashboard' ? t('Dashboard') : feature === 'mail' ? t('Mail') : t('Calendar');
}

export function labDetail(feature: string): string {
  if (feature === 'dashboard') {
    return t('Review and answer pending approval cards across your bots in one place');
  }
  if (feature === 'mail') {
    return t('Read, reply to, and approve your bots\' email conversations');
  }
  return t('A unified calendar of dated records, routines, and meetings');
}
