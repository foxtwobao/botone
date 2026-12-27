// User-facing routine formatting. Parsing and request rules stay UI-free in routine-rules.ets.
import { currentLocale, t } from '../../i18n/i18n';
import type { RoutineRunView } from '../../contract/decode-routines';
import { localizedClock } from './routine-schedule';
import type { CronLabels, CronLeadDetail } from './routine-schedule';
import {
  messagingProviderName,
  routineRunAt,
  routineRunLateness,
  routineTextValue,
  routineTextValues,
} from './routine-rules';

export function routineTranslate(msgid: string, values?: Record<string, string | number>): string {
  return t(msgid, values);
}

function unitLabel(unit: string, singular: boolean): string {
  if (unit === 'hours') return t(singular ? 'hour' : 'hours');
  if (unit === 'days') return t(singular ? 'day' : 'days');
  return t(singular ? 'minute' : 'minutes');
}

export function routineCronLabels(): CronLabels {
  const locale = currentLocale();
  const suffix = locale === 'zh-CN' || locale === 'zh-TW';
  const separator = suffix ? '、' : ', ';
  return {
    oneTime: t('One-time'),
    everyHour: t('Every hour'),
    cron: t('Cron'),
    everyDay: t('Every day'),
    weekdays: t('Weekdays'),
    weekends: t('Weekends'),
    everyMonday: t('Every Monday'),
    monthly: t('Monthly'),
    weekdayNames: [t('Sunday'), t('Monday'), t('Tuesday'), t('Wednesday'), t('Thursday'),
      t('Friday'), t('Saturday')],
    interval: (n: number, unit: string): CronLeadDetail => {
      const unitText = unitLabel(unit, n === 1);
      if (suffix) return { lead: '', detail: t('every {n} {unit}', routineTextValues('n', n, 'unit', unitText)) };
      return { lead: t('Every'), detail: t('{n} {unit}', routineTextValues('n', n, 'unit', unitText)) };
    },
    atTime: (time: string): string => t('at {time}', routineTextValue('time', localizedClock(time, locale))),
    atTimes: (times: string[]): string => {
      const clocks = times.map((time: string): string => localizedClock(time, locale));
      return t('at {times} and {last}', routineTextValues(
        'times', clocks.slice(0, -1).join(separator), 'last', clocks[clocks.length - 1] ?? '',
      ));
    },
    onThe1stAt: (time: string): string => t('on the 1st at {time}',
      routineTextValue('time', localizedClock(time, locale))),
    onDayAt: (day: number, time: string): string => t('on day {day} at {time}',
      routineTextValues('day', day, 'time', localizedClock(time, locale))),
    hourAtMinute: (minute: number): string => t('Every hour at :{minute}',
      routineTextValue('minute', String(minute).padStart(2, '0'))),
    hoursAtMinute: (hours: number, minute: number): string => t('Every {n} hours at :{minute}',
      routineTextValues('n', hours, 'minute', String(minute).padStart(2, '0'))),
    daySpan: (from: string, to: string): string => t('{from} to {to}', routineTextValues('from', from, 'to', to)),
    everyDays: (names: string[]): string => names.length === 1
      ? t('Every {day}', routineTextValue('day', names[0] ?? ''))
      : t('Every {days} and {last}', routineTextValues(
        'days', names.slice(0, -1).join(separator), 'last', names[names.length - 1] ?? '',
      )),
  };
}

export function routineWebTriggerLabel(key: string, provider: string): string {
  if (key === 'webhookEnabled') return t('Webhook');
  if (key === 'githubEnabled') return t('Git event');
  if (key === 'messageProvider') {
    return t('{app} message', routineTextValue('app', messagingProviderName(provider)));
  }
  return t('When something changes');
}

export function runStatusLabel(status: string): string {
  if (status === 'queued') return t('Queued');
  if (status === 'leased') return t('Starting');
  if (status === 'running') return t('Running');
  if (status === 'waiting_input') return t('Needs input');
  if (status === 'waiting_takeover') return t('Needs takeover');
  if (status === 'failed') return t('Failed');
  if (status === 'cancelled') return t('Cancelled');
  if (status === 'completed') return t('Done');
  return status;
}

export function routineRunLateLabel(run: RoutineRunView): string {
  const minutes = routineRunLateness(run);
  if (minutes < 0) return '';
  if (minutes < 60) return t('Started {count}m late', routineTextValue('count', minutes));
  const hours = Math.floor(minutes / 60);
  if (hours < 24) return t('Started {count}h late', routineTextValue('count', hours));
  return t('Started {count}d late', routineTextValue('count', Math.floor(hours / 24)));
}

export function formatRoutineRunAt(run: RoutineRunView, now: Date): string {
  const at = new Date(routineRunAt(run));
  const options: Intl.DateTimeFormatOptions = {
    month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit',
  };
  if (at.getFullYear() !== now.getFullYear()) options.year = 'numeric';
  return at.toLocaleString(currentLocale(), options);
}
