// User-facing computer copy, ported from @rakazo/i18n/computer-usage.
import { currentLocale, t } from '../../i18n/i18n';
import { AWAKE_HOURS, computerUpdateNeedsAttention } from './computer-settings-rules';
import type { ComputerUpdateView } from './computer-settings-rules';

export interface AwakeChoiceView {
  hours: number;
  value: string;
  label: string;
}

export interface AwakeChoicesView {
  label: string;
  detail: string;
  current: string;
  options: AwakeChoiceView[];
}

export function computerUpdateStageLabel(stage: string): string {
  if (stage === 'preparing') return t('Getting ready');
  if (stage === 'saving') return t('Saving your workspace');
  if (stage === 'recreating') return t('Recreating the computer');
  if (stage === 'restoring') return t('Restoring your workspace');
  return t('Reconnecting');
}

export function computerUpdateTitle(update: ComputerUpdateView): string {
  if (computerUpdateNeedsAttention(update)) {
    return update.action === 'recover' ? t('Recovery failed') : t('Update failed');
  }
  if (update.action === 'recover') {
    return update.mode === 'team' ? t('Recovering Team Computer')
      : t('Recovering {name}’s Computer', { 'name': update.name });
  }
  return update.mode === 'team' ? t('Updating Team Computer')
    : t('Updating {name}’s Computer', { 'name': update.name });
}

export function computerRecoveryMessage(update: ComputerUpdateView): string {
  return update.status === 'interrupted'
    ? t('Recovery is unavailable until the previous operation has stopped.')
    : t('Recovery restores the last saved workspace. Unsaved work may be lost.');
}

export function computerSizeLabel(size: string): string {
  if (size === 'large') return t('Large (uses {rate}× hours)', { 'rate': 2 });
  if (size === 'xlarge') return t('Extra large (uses {rate}× hours)', { 'rate': 4 });
  return t('Standard');
}

export function awakeChoices(until: string | null): AwakeChoicesView {
  const options: Intl.DateTimeFormatOptions = { weekday: 'short', hour: 'numeric', minute: '2-digit' };
  const time = until ? new Intl.DateTimeFormat(currentLocale() || 'en', options).format(new Date(until)) : '';
  const choices: AwakeChoiceView[] = AWAKE_HOURS.map((hours: number): AwakeChoiceView => ({
    hours: hours,
    value: String(hours),
    label: hours === 0 ? t('Automatic sleep') : hours === 1 ? t('1 hour') : t('{hours} hours', { 'hours': hours }),
  }));
  return {
    label: t('Keep computer awake'),
    detail: t('Uses computer hours while idle.'),
    current: time ? t('Until {time}', { 'time': time }) : t('Automatic sleep'),
    options: choices,
  };
}
