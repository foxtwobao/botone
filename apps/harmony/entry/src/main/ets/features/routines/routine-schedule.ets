// B05 schedule rules ported from packages/core/src/routines/schedule.ts and primitives/time.ts.
// No RPC or UI imports: the contract suite executes this same file against the shared functions.

export interface CronPreset {
  freq: string;
  n: number;
  unit: string;
  time: string;
  cron: string;
}

export interface CronLeadDetail {
  lead: string;
  detail: string;
}

export interface CronLabels {
  oneTime: string;
  everyHour: string;
  cron: string;
  everyDay: string;
  weekdays: string;
  weekends: string;
  everyMonday: string;
  monthly: string;
  weekdayNames: string[];
  interval: (n: number, unit: string) => CronLeadDetail;
  atTime: (time: string) => string;
  atTimes?: (times: string[]) => string;
  onThe1stAt: (time: string) => string;
  onDayAt: (day: number, time: string) => string;
  hourAtMinute: (minute: number) => string;
  hoursAtMinute?: (hours: number, minute: number) => string;
  daySpan: (fromName: string, toName: string) => string;
  everyDays: (names: string[]) => string;
}

interface ClockValue {
  hour: number;
  minute: number;
}

export const ONCE_ROUTINE_CRON: string = '@once';
export const CRON_FREQS: string[] = ['Every hour', 'Every day', 'Weekdays', 'Every week',
  'Every month', 'Interval', 'Advanced'];
export const ROUTINE_SCHEDULE_TIMES: string[] = ['6:00 AM', '7:00 AM', '8:00 AM', '9:00 AM',
  '12:00 PM', '3:00 PM', '6:00 PM', '9:00 PM'];
const WEEKDAY_NAMES: string[] = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday',
  'Saturday'];
const WEEK_ORDER: number[] = [1, 2, 3, 4, 5, 6, 0];
const INTERVAL_AMOUNTS: number[] = [1, 2, 3, 5, 10, 15, 30, 45];
const DAY_MS: number = 86_400_000;

export function isOneShotRoutineCron(cron: string): boolean {
  return cron.trim() === ONCE_ROUTINE_CRON;
}

export function isOneShotRoutineCrons(crons: string[]): boolean {
  return crons.length === 1 && isOneShotRoutineCron(crons[0] ?? '');
}

export function hasMixedOneShotSchedule(crons: string[]): boolean {
  return crons.length > 1 && crons.some(isOneShotRoutineCron);
}

export function defaultCronPreset(): CronPreset {
  return { freq: 'Every day', n: 3, unit: 'minutes', time: '9:00 AM', cron: '' };
}

export function presetWith(preset: CronPreset, freq?: string, n?: number, unit?: string,
  time?: string, cron?: string): CronPreset {
  return {
    freq: freq ?? preset.freq,
    n: n ?? preset.n,
    unit: unit ?? preset.unit,
    time: time ?? preset.time,
    cron: cron ?? preset.cron,
  };
}

export function routineScheduleTimes(current: string): string[] {
  const times: string[] = [...ROUTINE_SCHEDULE_TIMES];
  if (times.includes(current)) return times;
  const withCurrent = [...times, current];
  withCurrent.sort((a: string, b: string): number => {
    const left = parseClock(a);
    const right = parseClock(b);
    return left.hour * 60 + left.minute - right.hour * 60 - right.minute;
  });
  return withCurrent;
}

export function routineScheduleUsesTime(frequency: string): boolean {
  return frequency !== 'Every hour' && frequency !== 'Interval' && frequency !== 'Advanced';
}

function intervalMax(unit: string): number {
  if (unit === 'hours') return 23;
  if (unit === 'days') return 31;
  return 59;
}

export function cronIntervalAmounts(unit: string, current?: number): number[] {
  const max = intervalMax(unit);
  const amounts = INTERVAL_AMOUNTS.filter((n: number): boolean => n <= max);
  if (current === undefined || current > max || amounts.includes(current)) return amounts;
  return [...amounts, current].sort((a: number, b: number): number => a - b);
}

export function clampIntervalAmount(n: number, unit: string): number {
  if (n <= intervalMax(unit)) return n;
  const amounts = cronIntervalAmounts(unit);
  return amounts[amounts.length - 1] ?? 1;
}

function parseClock(time: string): ClockValue {
  const parts = time.split(':');
  const rawH = parts[0] ?? '9';
  const rest = parts[1] ?? '00';
  const minute = Number(rest.slice(0, 2));
  let hour = Number(rawH);
  if (/pm/i.test(time) && hour < 12) hour += 12;
  if (/am/i.test(time) && hour === 12) hour = 0;
  return { hour: hour, minute: minute };
}

function formatClock(hour: number, minute: number): string {
  const period = hour >= 12 ? 'PM' : 'AM';
  const h12 = hour % 12 === 0 ? 12 : hour % 12;
  return `${h12}:${String(minute).padStart(2, '0')} ${period}`;
}

export function localizedClock(time: string, locale: string): string {
  if (!/^\d{1,2}:\d{2}(?:\s[AP]M)?$/i.test(time)) return time;
  const parsed = parseClock(time);
  const rawHour = Number(time.split(':')[0]);
  if (parsed.minute > 59 || parsed.hour > 23 || (/[AP]M/i.test(time) && (rawHour < 1 || rawHour > 12))) {
    return time;
  }
  try {
    return new Intl.DateTimeFormat(locale, { hour: 'numeric', minute: '2-digit' })
      .format(new Date(2000, 0, 1, parsed.hour, parsed.minute));
  } catch {
    return time;
  }
}

export function cronFromPreset(input: CronPreset): string {
  const advancedCron = input.cron.trim();
  if (input.freq === 'Advanced') {
    if (advancedCron && isOneShotRoutineCron(advancedCron)) return ONCE_ROUTINE_CRON;
    return advancedCron || '*/3 * * * *';
  }
  if (input.freq === 'Every hour') return '0 * * * *';
  if (input.freq === 'Interval') {
    const n = Number.isFinite(input.n) && input.n > 0 ? input.n : 5;
    if (input.unit === 'days') return `0 0 */${n} * *`;
    if (input.unit === 'hours') return `0 */${n} * * *`;
    return `*/${n} * * * *`;
  }
  const clock = parseClock(input.time || '9:00 AM');
  if (input.freq === 'Weekdays') return `${clock.minute} ${clock.hour} * * 1-5`;
  if (input.freq === 'Every week') return `${clock.minute} ${clock.hour} * * 1`;
  if (input.freq === 'Every month') return `${clock.minute} ${clock.hour} 1 * *`;
  return `${clock.minute} ${clock.hour} * * *`;
}

function stepValue(expression: string): number | null {
  const match = /^\*\/(\d+)$/.exec(expression);
  if (!match) return null;
  const n = Number(match[1]);
  return Number.isFinite(n) && n > 0 ? n : null;
}

function isInt(expression: string): boolean {
  return /^\d+$/.test(expression);
}

function isCronClock(minute: string, hour: string): boolean {
  return isInt(minute) && Number(minute) <= 59 && isInt(hour) && Number(hour) <= 23;
}

export function presetFromCron(cron: string): CronPreset {
  const base = defaultCronPreset();
  const trimmed = cron.trim();
  if (isOneShotRoutineCron(trimmed)) return presetWith(base, 'Advanced', undefined, undefined, undefined, ONCE_ROUTINE_CRON);
  const parts = trimmed.split(/\s+/);
  if (parts.length !== 5) return presetWith(base, 'Advanced', undefined, undefined, undefined, trimmed);
  const minute = parts[0] ?? '*';
  const hour = parts[1] ?? '*';
  const day = parts[2] ?? '*';
  const month = parts[3] ?? '*';
  const dow = parts[4] ?? '*';
  if (month !== '*') return presetWith(base, 'Advanced', undefined, undefined, undefined, trimmed);
  const minuteStep = stepValue(minute);
  const hourStep = stepValue(hour);
  const dayStep = stepValue(day);
  if (minute === '0' && hour === '*' && day === '*' && dow === '*') {
    return presetWith(base, 'Every hour');
  }
  if (minuteStep && hour === '*' && day === '*' && dow === '*') {
    return presetWith(base, 'Interval', minuteStep, 'minutes');
  }
  if (minute === '0' && hourStep && day === '*' && dow === '*') {
    return presetWith(base, 'Interval', hourStep, 'hours');
  }
  if (minute === '0' && hour === '0' && dayStep && dow === '*') {
    return presetWith(base, 'Interval', dayStep, 'days');
  }
  if (!isCronClock(minute, hour)) return presetWith(base, 'Advanced', undefined, undefined, undefined, trimmed);
  const time = formatClock(Number(hour), Number(minute));
  if (day === '*' && dow === '1-5') return presetWith(base, 'Weekdays', undefined, undefined, time);
  if (day === '*' && dow === '1') return presetWith(base, 'Every week', undefined, undefined, time);
  if (day === '1' && dow === '*') return presetWith(base, 'Every month', undefined, undefined, time);
  if (day === '*' && dow === '*') return presetWith(base, 'Every day', undefined, undefined, time);
  return presetWith(base, 'Advanced', undefined, undefined, undefined, trimmed);
}

export function describeCronPreset(preset: CronPreset, labels: CronLabels): CronLeadDetail {
  if (preset.freq === 'Interval') return labels.interval(preset.n, preset.unit);
  if (preset.freq === 'Every hour') return { lead: labels.everyHour, detail: '' };
  if (preset.freq === 'Advanced') return { lead: labels.cron, detail: preset.cron || '*/3 * * * *' };
  if (preset.freq === 'Weekdays') return { lead: labels.weekdays, detail: labels.atTime(preset.time) };
  if (preset.freq === 'Every week') return { lead: labels.everyMonday, detail: labels.atTime(preset.time) };
  if (preset.freq === 'Every month') return { lead: labels.monthly, detail: labels.onThe1stAt(preset.time) };
  return { lead: labels.everyDay, detail: labels.atTime(preset.time) };
}

export function formatSchedule(preset: CronPreset, labels: CronLabels): string {
  const described = describeCronPreset(preset, labels);
  return [described.lead, described.detail].filter(Boolean).join(' ');
}

function ordinal(n: number): string {
  if (n >= 11 && n <= 13) return `${n}th`;
  return `${n}${['th', 'st', 'nd', 'rd'][n % 10] ?? 'th'}`;
}

function cronHours(field: string): number[] | null {
  const hours = new Set<number>();
  for (const part of field.split(',')) {
    const hour = Number(part);
    if (!isInt(part) || hour > 23) return null;
    hours.add(hour);
  }
  return Array.from(hours).sort((a: number, b: number): number => a - b);
}

function cronWeekdays(field: string): Set<number> | null {
  const days = new Set<number>();
  for (const part of field.split(',')) {
    const match = /^(\d+)(?:-(\d+))?$/.exec(part);
    if (!match) return null;
    const from = Number(match[1]);
    const to = match[2] === undefined ? from : Number(match[2]);
    if (from > to || to > 7) return null;
    for (let day = from; day <= to; day++) days.add(day % 7);
  }
  return days;
}

function describeWeekdays(days: Set<number>, labels: CronLabels): string {
  if (days.size === 7) return labels.everyDay;
  if (days.size === 5 && !days.has(0) && !days.has(6)) return labels.weekdays;
  if (days.size === 2 && days.has(0) && days.has(6)) return labels.weekends;
  const ordered = WEEK_ORDER.filter((day: number): boolean => days.has(day));
  const names = ordered.map((day: number): string => labels.weekdayNames[day] ?? WEEKDAY_NAMES[day] ?? '');
  const firstIndex = WEEK_ORDER.indexOf(ordered[0] ?? 0);
  const lastIndex = WEEK_ORDER.indexOf(ordered[ordered.length - 1] ?? 0);
  if (names.length >= 3 && lastIndex - firstIndex === names.length - 1) {
    return labels.daySpan(names[0] ?? '', names[names.length - 1] ?? '');
  }
  return labels.everyDays(names);
}

function describeCronFields(cron: string, labels: CronLabels): string | null {
  const parts = cron.trim().split(/\s+/);
  const minute = parts[0] ?? '';
  const hour = parts[1] ?? '';
  const day = parts[2] ?? '';
  const month = parts[3] ?? '';
  const dow = parts[4] ?? '';
  if (parts.length !== 5 || month !== '*' || !isInt(minute) || Number(minute) > 59) return null;
  const m = Number(minute);
  if (hour === '*' && day === '*' && dow === '*') return m >= 1 ? labels.hourAtMinute(m) : null;
  const step = stepValue(hour);
  if (step && day === '*' && dow === '*') {
    return labels.hoursAtMinute !== undefined && step >= 2 && step < 24 && 24 % step === 0 && m >= 1
      ? labels.hoursAtMinute(step, m) : null;
  }
  if (day === '*') {
    const hours = cronHours(hour);
    const firstHour = hours?.[0];
    if (!hours || firstHour === undefined) return null;
    const days = dow === '*' ? undefined : cronWeekdays(dow);
    if (days === null) return null;
    const lead = days ? describeWeekdays(days, labels) : labels.everyDay;
    const detail = hours.length === 1 ? labels.atTime(formatClock(firstHour, m))
      : labels.atTimes?.(hours.map((value: number): string => formatClock(value, m)));
    if (detail === undefined) return null;
    return days ? `${lead} ${detail}` : [lead, detail].filter(Boolean).join(' ');
  }
  if (dow === '*' && isInt(day) && Number(day) >= 1 && Number(day) <= 31 && isCronClock(minute, hour)) {
    return `${labels.monthly} ${labels.onDayAt(Number(day), formatClock(Number(hour), m))}`;
  }
  return null;
}

export function formatCron(cron: string, labels: CronLabels): string {
  if (isOneShotRoutineCron(cron)) return labels.oneTime;
  return describeCronFields(cron, labels) ?? formatSchedule(presetFromCron(cron), labels);
}

const MONTH_NAMES: string[] = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT',
  'NOV', 'DEC'];
const DOW_NAMES: string[] = ['SUN', 'MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT'];

function namedValue(value: string, names: string[]): number | null {
  const upper = value.toUpperCase();
  const index = names.indexOf(upper);
  return index >= 0 ? index : null;
}

function fieldAtom(value: string, min: number, max: number, names: string[]): number | null {
  if (isInt(value)) {
    const parsed = Number(value);
    return parsed >= min && parsed <= max ? parsed : null;
  }
  const named = namedValue(value, names);
  return named === null ? null : named + min;
}

function validCronField(field: string, min: number, max: number, names: string[], special: string): boolean {
  if (!field) return false;
  for (const part of field.split(',')) {
    const stepped = part.split('/');
    if (stepped.length > 2) return false;
    if (stepped.length === 2 && (!isInt(stepped[1] ?? '') || Number(stepped[1]) <= 0)) return false;
    const base = stepped[0] ?? '';
    if (base === '*' || base === '?') {
      if (base === '?' && special !== 'day' && special !== 'dow') return false;
      continue;
    }
    const range = base.split('-');
    if (range.length === 2) {
      const from = fieldAtom(range[0] ?? '', min, max, names);
      const to = fieldAtom(range[1] ?? '', min, max, names);
      if (from === null || to === null || from > to) return false;
      continue;
    }
    if (fieldAtom(base, min, max, names) !== null) continue;
    if (special === 'day' && /^(L|LW|L-\d{1,2}|\d{1,2}W)$/i.test(base)) continue;
    if (special === 'dow' && /^[0-7]#[1-5]$/.test(base)) continue;
    return false;
  }
  return true;
}

/** Five-field cron validation for the editor. The server remains the authority for execution. */
export function validCronExpression(cron: string): boolean {
  if (isOneShotRoutineCron(cron)) return true;
  const parts = cron.trim().split(/\s+/);
  return parts.length === 5
    && validCronField(parts[0] ?? '', 0, 59, [], '')
    && validCronField(parts[1] ?? '', 0, 23, [], '')
    && validCronField(parts[2] ?? '', 1, 31, [], 'day')
    && validCronField(parts[3] ?? '', 1, 12, MONTH_NAMES, '')
    && validCronField(parts[4] ?? '', 0, 7, DOW_NAMES, 'dow');
}

export function validRoutineCrons(crons: string[], allowOneShot: boolean): boolean {
  if (hasMixedOneShotSchedule(crons)) return false;
  if (!allowOneShot && crons.some(isOneShotRoutineCron)) return false;
  return crons.every(validCronExpression);
}

function cronFieldValues(field: string, min: number, max: number, names: string[]): number[] | null {
  if (!validCronField(field, min, max, names, min === 1 && max === 31 ? 'day' : min === 0 && max === 7 ? 'dow' : '')) {
    return null;
  }
  const values = new Set<number>();
  for (const part of field.split(',')) {
    const stepped = part.split('/');
    const step = stepped.length === 2 ? Number(stepped[1]) : 1;
    const base = stepped[0] ?? '';
    let from = min;
    let to = max;
    if (base !== '*' && base !== '?') {
      const range = base.split('-');
      const first = fieldAtom(range[0] ?? '', min, max, names);
      const last = range.length === 2 ? fieldAtom(range[1] ?? '', min, max, names) : first;
      if (first === null || last === null) return null;
      from = first;
      to = last;
    }
    for (let value = from; value <= to; value += step) values.add(value === 7 && max === 7 ? 0 : value);
  }
  return Array.from(values).sort((a: number, b: number): number => a - b);
}

interface CronFields {
  minutes: number[];
  hours: number[];
  days: number[];
  months: number[];
  weekdays: number[];
  anyDay: boolean;
  anyWeekday: boolean;
}

function cronFields(cron: string): CronFields | null {
  const parts = cron.trim().split(/\s+/);
  const minutes = cronFieldValues(parts[0] ?? '', 0, 59, []);
  const hours = cronFieldValues(parts[1] ?? '', 0, 23, []);
  const days = cronFieldValues(parts[2] ?? '', 1, 31, []);
  const months = cronFieldValues(parts[3] ?? '', 1, 12, MONTH_NAMES);
  const weekdays = cronFieldValues(parts[4] ?? '', 0, 7, DOW_NAMES);
  if (!minutes || !hours || !days || !months || !weekdays) return null;
  return {
    minutes: minutes, hours: hours, days: days, months: months, weekdays: weekdays,
    anyDay: (parts[2] ?? '') === '*' || (parts[2] ?? '') === '?',
    anyWeekday: (parts[4] ?? '') === '*' || (parts[4] ?? '') === '?',
  };
}

function cronMatches(fields: CronFields, wall: number): boolean {
  const date = new Date(wall);
  if (!fields.months.includes(date.getUTCMonth() + 1) || !fields.hours.includes(date.getUTCHours())
    || !fields.minutes.includes(date.getUTCMinutes())) return false;
  const dayMatch = fields.days.includes(date.getUTCDate());
  const weekdayMatch = fields.weekdays.includes(date.getUTCDay());
  if (!fields.anyDay && !fields.anyWeekday) return dayMatch || weekdayMatch;
  return dayMatch && weekdayMatch;
}

function validTimezoneOrUtc(timezone: string): string {
  try {
    new Intl.DateTimeFormat('en-US', { timeZone: timezone }).format();
    return timezone;
  } catch {
    return 'UTC';
  }
}

function zoneOffset(instant: number, zone: string): number {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit',
    minute: '2-digit', second: '2-digit', hourCycle: 'h23',
  }).formatToParts(new Date(instant));
  const values: Record<string, number> = {};
  for (const part of parts) {
    if (part.type !== 'literal') values[part.type] = Number(part.value);
  }
  const wall = Date.UTC(values['year'] ?? 1970, (values['month'] ?? 1) - 1, values['day'] ?? 1,
    values['hour'] ?? 0, values['minute'] ?? 0, values['second'] ?? 0);
  return wall - Math.floor(instant / 1000) * 1000;
}

function wallTime(instant: number, zone: string): number {
  return instant + zoneOffset(instant, zone);
}

function instantOfWallTime(wall: number, zone: string): number {
  const before = wall - zoneOffset(wall - DAY_MS, zone);
  const after = wall - zoneOffset(wall + DAY_MS, zone);
  let earlier = Math.min(before, after);
  let later = Math.max(before, after);
  if (wallTime(earlier, zone) === wall) return earlier;
  if (wallTime(later, zone) === wall) return later;
  const offsetBeforeGap = zoneOffset(earlier, zone);
  while (later - earlier > 1) {
    const middle = Math.floor((earlier + later) / 2);
    if (zoneOffset(middle, zone) === offsetBeforeGap) earlier = middle;
    else later = middle;
  }
  return later;
}

export function wallClock(instant: Date, timezone: string): string {
  const zone = validTimezoneOrUtc(timezone);
  const wall = new Date(wallTime(instant.getTime(), zone));
  const pad = (value: number): string => String(value).padStart(2, '0');
  return `${wall.getUTCFullYear()}-${pad(wall.getUTCMonth() + 1)}-${pad(wall.getUTCDate())}T${pad(wall.getUTCHours())}:${pad(wall.getUTCMinutes())}:${pad(wall.getUTCSeconds())}`;
}

export function isEndOfZonedDay(instant: Date, timezone: string): boolean {
  return wallClock(instant, timezone).endsWith('T23:59:59');
}

export function zonedDateTime(value: string, timezone: string): Date | null {
  const match = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2}))?(?:\.(\d+))?$/.exec(value.trim());
  if (!match) return null;
  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  const hour = Number(match[4]);
  const minute = Number(match[5]);
  const second = Number(match[6] ?? '0');
  const ms = match[7] ? Math.floor(Number(`0.${match[7]}`) * 1000) : 0;
  const wall = Date.UTC(year, month - 1, day, hour, minute, second, ms);
  const check = new Date(wall);
  if (check.getUTCFullYear() !== year || check.getUTCMonth() !== month - 1 || check.getUTCDate() !== day
    || check.getUTCHours() !== hour || check.getUTCMinutes() !== minute || check.getUTCSeconds() !== second) {
    return null;
  }
  return new Date(instantOfWallTime(wall, validTimezoneOrUtc(timezone)));
}

export function zonedEndDateTime(value: string, timezone: string): Date | null {
  const text = value.trim();
  return /^\d{4}-\d{2}-\d{2}$/.test(text) ? zonedDateTime(`${text}T23:59:59.999`, timezone)
    : zonedDateTime(text, timezone);
}

export function nextCronDate(cron: string, from: Date, timezone: string): Date | null {
  if (!validCronExpression(cron) || isOneShotRoutineCron(cron)) return null;
  const fields = cronFields(cron);
  if (fields === null) return null;
  const zone = validTimezoneOrUtc(timezone);
  let wall = Math.floor(wallTime(from.getTime(), zone) / 60_000) * 60_000 + 60_000;
  const limit = wall + 5 * 366 * DAY_MS;
  while (wall <= limit) {
    if (cronMatches(fields, wall)) {
      const next = instantOfWallTime(wall, zone);
      if (next > from.getTime()) return new Date(next);
    }
    wall += 60_000;
  }
  return null;
}

export function nextCronDateAcross(crons: string[], from: Date, timezone: string): Date | null {
  let earliest: Date | null = null;
  for (const cron of crons) {
    if (isOneShotRoutineCron(cron)) continue;
    const next = nextCronDate(cron, from, timezone);
    if (next !== null && (earliest === null || next.getTime() < earliest.getTime())) earliest = next;
  }
  return earliest;
}

export function defaultRoutineEndDay(crons: string[], timezone: string, now: Date): string {
  const weekAhead = new Date(now.getTime() + 7 * DAY_MS);
  const next = nextCronDateAcross(crons, now, timezone);
  const later = next !== null && next.getTime() > weekAhead.getTime() ? next : weekAhead;
  return wallClock(later, timezone).slice(0, 10);
}

export function deviceTimeZone(): string {
  try {
    return Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC';
  } catch {
    return 'UTC';
  }
}
