// B05 routine draft, display and navigation rules. These are direct ports of the Expo/core rules;
// the contract suite compares their results with @rakazo/core and validates every request with zod.
import type {
  MessagingIdentityView,
  MessagingStatusView,
  RoutineEventFilterView,
  RoutineHistoryView,
  RoutineRunCursorView,
  RoutineRunView,
  RoutineView,
} from '../../contract/decode-routines';
import type { CronLabels, CronPreset } from './routine-schedule';
import {
  cronFromPreset,
  defaultRoutineEndDay,
  formatCron,
  isEndOfZonedDay,
  isOneShotRoutineCrons,
  presetFromCron,
  routineScheduleUsesTime,
  validRoutineCrons,
  wallClock,
  zonedDateTime,
  zonedEndDateTime,
} from './routine-schedule';

export interface MobileRoutineDraft {
  name: string;
  prompt: string;
  schedules: CronPreset[];
  emailSenders: string | null;
  active: boolean;
  sendToMessagingApp?: boolean;
  timezone: string | null;
  endsOn: string;
  webhookEnabled?: boolean;
  githubEnabled?: boolean;
  messageProvider?: string | null;
  watch?: Object | null;
  useComputer?: boolean;
}

export interface RoutineRequestBody {
  botId?: string;
  routineId?: string;
  name?: string;
  prompt?: string;
  crons?: string[];
  timezone?: string;
  active?: boolean;
  notify?: boolean;
  inChat?: boolean;
  sendToMessagingApp?: boolean;
  useComputer?: boolean;
  subscriptions?: Record<string, Object>[];
  expectedSubscriptions?: Record<string, Object>[];
  eventFilters?: Object;
  watch?: Object | null;
  endsAt?: string | null;
}

export interface RoutineSaveRequest {
  kind: string;
  error: string;
  body: RoutineRequestBody | null;
}

export interface RoutineTriggerState {
  webhookEnabled: boolean;
  githubEnabled: boolean;
  messageProvider: string | null;
  watch: Object | null;
}

export interface RoutineHistoryInput {
  routineId: string;
  before?: RoutineRunCursorView;
  limit: number;
}

export interface RoutineRunDestination {
  botId: string;
  groupId: string;
}

export type RoutineTranslate = (msgid: string, values?: Record<string, string | number>) => string;

const NO_TRIGGERS: RoutineTriggerState = {
  webhookEnabled: false, githubEnabled: false, messageProvider: null, watch: null,
};

export interface MobileRoutineDraftPatch {
  name?: string;
  prompt?: string;
  schedules?: CronPreset[];
  emailSenders?: string | null;
  active?: boolean;
  sendToMessagingApp?: boolean;
  timezone?: string | null;
  endsOn?: string;
  webhookEnabled?: boolean;
  githubEnabled?: boolean;
  messageProvider?: string | null;
  watch?: Object | null;
  useComputer?: boolean;
}

export function routineTextValue(key: string, value: string | number): Record<string, string | number> {
  const values: Record<string, string | number> = {};
  values[key] = value;
  return values;
}

export function routineTextValues(firstKey: string, firstValue: string | number,
  secondKey: string, secondValue: string | number): Record<string, string | number> {
  const values = routineTextValue(firstKey, firstValue);
  values[secondKey] = secondValue;
  return values;
}

export function routineDraftWith(draft: MobileRoutineDraft, patch: MobileRoutineDraftPatch): MobileRoutineDraft {
  const next: MobileRoutineDraft = {
    name: patch.name ?? draft.name,
    prompt: patch.prompt ?? draft.prompt,
    schedules: patch.schedules ?? draft.schedules,
    emailSenders: patch.emailSenders !== undefined ? patch.emailSenders : draft.emailSenders,
    active: patch.active ?? draft.active,
    timezone: patch.timezone !== undefined ? patch.timezone : draft.timezone,
    endsOn: patch.endsOn ?? draft.endsOn,
  };
  const sendToMessagingApp = patch.sendToMessagingApp ?? draft.sendToMessagingApp;
  const webhookEnabled = patch.webhookEnabled ?? draft.webhookEnabled;
  const githubEnabled = patch.githubEnabled ?? draft.githubEnabled;
  const messageProvider = patch.messageProvider !== undefined ? patch.messageProvider : draft.messageProvider;
  const watch = patch.watch !== undefined ? patch.watch : draft.watch;
  const useComputer = patch.useComputer ?? draft.useComputer;
  if (sendToMessagingApp !== undefined) next.sendToMessagingApp = sendToMessagingApp;
  if (webhookEnabled !== undefined) next.webhookEnabled = webhookEnabled;
  if (githubEnabled !== undefined) next.githubEnabled = githubEnabled;
  if (messageProvider !== undefined) next.messageProvider = messageProvider;
  if (watch !== undefined) next.watch = watch;
  if (useComputer !== undefined) next.useComputer = useComputer;
  return next;
}

export function routineActiveCopy(routine: RoutineView, active: boolean): RoutineView {
  const copy = JSON.parse(JSON.stringify(routine)) as RoutineView;
  copy.active = active;
  return copy;
}

/** The routine as Edit opened it; later list refreshes never change the save comparison base. */
export class RoutineEditSession {
  private id: string = '';
  private base: RoutineView | null = null;

  start(routine: RoutineView): void {
    this.id = routine.id;
    this.base = JSON.parse(JSON.stringify(routine)) as RoutineView;
  }

  clear(): void {
    this.id = '';
    this.base = null;
  }

  matches(routineId: string): boolean {
    return this.base !== null && this.id === routineId;
  }

  active(): boolean {
    return this.base !== null;
  }

  value(routineId: string): RoutineView | null {
    return this.matches(routineId) ? this.base : null;
  }
}

export function emptyRoutineDraft(): MobileRoutineDraft {
  return {
    name: '', prompt: '', schedules: [], emailSenders: null, active: true, timezone: null, endsOn: '',
  };
}

export function routineScheduleLocked(routine: RoutineView | null): boolean {
  return routine !== null && isOneShotRoutineCrons(routine.crons);
}

export function routineCopy(routine: RoutineView, name: string, now: number): RoutineView | null {
  if (isOneShotRoutineCrons(routine.crons)) return null;
  const ended = routine.endsAt !== null && Date.parse(routine.endsAt) <= now;
  const keepCreatorTriggers = routine.canUseInboundTriggers ?? routine.editable !== false;
  const copy = JSON.parse(JSON.stringify(routine)) as RoutineView;
  copy.name = name;
  copy.active = false;
  copy.endsAt = ended ? null : routine.endsAt;
  copy.webhookEnabled = keepCreatorTriggers ? routine.webhookEnabled : false;
  copy.githubEnabled = keepCreatorTriggers ? routine.githubEnabled : false;
  copy.emailSenders = keepCreatorTriggers ? routine.emailSenders : null;
  if (!keepCreatorTriggers && copy.subscriptions !== undefined) {
    copy.subscriptions = copy.subscriptions.filter((row: Record<string, Object>): boolean => row['kind'] === 'chat');
  }
  return copy;
}

function endsOnDay(routine: RoutineView): string {
  return routine.endsAt !== null ? wallClock(new Date(routine.endsAt), routine.timezone).slice(0, 10) : '';
}

export function draftFromRoutine(routine: RoutineView): MobileRoutineDraft {
  return {
    name: routine.name,
    prompt: routine.prompt,
    schedules: routine.crons.map(presetFromCron),
    emailSenders: routine.emailSenders,
    active: routine.active,
    sendToMessagingApp: routine.sendToMessagingApp ?? false,
    timezone: routine.timezone,
    endsOn: endsOnDay(routine),
  };
}

export function draftWebTriggers(source: RoutineView | null, draft: MobileRoutineDraft): RoutineTriggerState {
  const base = source ?? NO_TRIGGERS;
  return {
    webhookEnabled: draft.webhookEnabled !== undefined ? draft.webhookEnabled : base.webhookEnabled,
    githubEnabled: draft.githubEnabled === false ? false : base.githubEnabled,
    messageProvider: draft.messageProvider !== undefined ? draft.messageProvider : base.messageProvider,
    watch: draft.watch === null ? null : base.watch,
  };
}

export function routineEventTriggered(triggers: RoutineTriggerState, emailSenders: string | null): boolean {
  return Boolean(triggers.webhookEnabled || triggers.githubEnabled || triggers.messageProvider || emailSenders);
}

export function routineDraftEventTriggered(draft: MobileRoutineDraft, source: RoutineView | null): boolean {
  return routineEventTriggered(draftWebTriggers(source, draft), draft.emailSenders)
    || (source?.subscriptions ?? []).some((row: Record<string, Object>): boolean =>
      row['kind'] === 'event' || row['kind'] === 'app');
}

export function routineRepeats(crons: string[], watching: boolean): boolean {
  return watching || (crons.length > 0 && !isOneShotRoutineCrons(crons));
}

export function routineCanEnd(crons: string[], watching: boolean, eventTriggered: boolean): boolean {
  return !eventTriggered && routineRepeats(crons, watching);
}

export function routineDraftEndsAt(endsOn: string, repeats: boolean, timezone: string): string | null {
  if (!repeats || !endsOn) return null;
  return zonedEndDateTime(endsOn, timezone)?.toISOString() ?? null;
}

export function routineEndUpdate(routine: RoutineView, endsOn: string, repeats: boolean): RoutineRequestBody {
  const body: RoutineRequestBody = {};
  const endsAt = routineDraftEndsAt(endsOn, repeats, routine.timezone);
  if (endsAt === null) {
    if (routine.endsAt !== null) body.endsAt = null;
    return body;
  }
  if (endsOn === endsOnDay(routine)) return body;
  const saved = routine.endsAt !== null ? new Date(routine.endsAt) : null;
  if (saved === null || isEndOfZonedDay(saved, routine.timezone)) {
    body.endsAt = endsAt;
    return body;
  }
  const time = wallClock(saved, routine.timezone).slice(11);
  const moved = zonedDateTime(`${endsOn}T${time}`, routine.timezone);
  body.endsAt = moved?.toISOString() ?? endsAt;
  return body;
}

export function routineComputerUpdate(routine: RoutineView, useComputer: boolean | undefined,
  name: string, prompt: string): RoutineRequestBody {
  const body: RoutineRequestBody = {};
  if (routine.useComputer === undefined) return body;
  const on = useComputer ?? routine.useComputer;
  if (on !== routine.useComputer) {
    body.useComputer = on;
    if (on) body.prompt = prompt;
    return body;
  }
  if (on && (prompt !== routine.prompt || name !== routine.name)) {
    body.useComputer = true;
    body.prompt = prompt;
  }
  return body;
}

function sameCrons(a: string[], b: string[]): boolean {
  return a.length === b.length && a.every((cron: string, index: number): boolean => cron === b[index]);
}

function mergeBody(target: RoutineRequestBody, patch: RoutineRequestBody): void {
  if (patch.name !== undefined) target.name = patch.name;
  if (patch.prompt !== undefined) target.prompt = patch.prompt;
  if (patch.crons !== undefined) target.crons = patch.crons;
  if (patch.active !== undefined) target.active = patch.active;
  if (patch.sendToMessagingApp !== undefined) target.sendToMessagingApp = patch.sendToMessagingApp;
  if (patch.useComputer !== undefined) target.useComputer = patch.useComputer;
  if (patch.watch !== undefined) target.watch = patch.watch;
  if (patch.endsAt !== undefined) target.endsAt = patch.endsAt;
}

export function routineChanges(draft: MobileRoutineDraft, routine: RoutineView): RoutineRequestBody {
  const body: RoutineRequestBody = {};
  const crons = draft.schedules.map(cronFromPreset);
  const savedCrons = draftFromRoutine(routine).schedules.map(cronFromPreset);
  const name = draft.name !== routine.name ? draft.name.trim() : undefined;
  const prompt = draft.prompt !== routine.prompt ? draft.prompt.trim() : undefined;
  if (name !== undefined) body.name = name;
  if (prompt !== undefined) body.prompt = prompt;
  if (!routineScheduleLocked(routine) && !sameCrons(crons, savedCrons)) body.crons = crons;
  if (draft.active !== routine.active) body.active = draft.active;
  if (draft.sendToMessagingApp !== undefined
    && draft.sendToMessagingApp !== (routine.sendToMessagingApp ?? false)) {
    body.sendToMessagingApp = draft.sendToMessagingApp;
  }
  const kept = draftWebTriggers(routine, draft);
  if (kept.webhookEnabled !== routine.webhookEnabled || kept.githubEnabled !== routine.githubEnabled
    || kept.messageProvider !== routine.messageProvider || draft.emailSenders !== routine.emailSenders) {
    body.subscriptions = subscriptionRows(routine, kept, draft.emailSenders);
    body.expectedSubscriptions = routine.subscriptions
      ?? subscriptionRows(routine, draftWebTriggers(routine, emptyRoutineDraft()), routine.emailSenders);
  }
  if (draft.watch === null && routine.watch !== null) body.watch = null;
  mergeBody(body, routineEndUpdate(routine, draft.endsOn,
    routineCanEnd(routineScheduleLocked(routine) ? routine.crons : crons,
      draft.watch !== null && routine.watch !== null, routineDraftEventTriggered(draft, routine))));
  mergeBody(body, routineComputerUpdate(routine, draft.useComputer, name ?? routine.name,
    prompt ?? routine.prompt));
  return body;
}

function bodyChanged(body: RoutineRequestBody): boolean {
  return Object.keys(body as Object).length > 0;
}

export function routineDraftChanged(draft: MobileRoutineDraft, routine: RoutineView | null): boolean {
  if (routine !== null) return bodyChanged(routineChanges(draft, routine));
  return Boolean(draft.name.trim() || draft.prompt.trim() || draft.schedules.length
    || draft.emailSenders || draft.webhookEnabled || draft.messageProvider);
}

function watchNarrowable(watch: Object | null): boolean {
  if (watch === null) return false;
  const record = watch as Record<string, Object>;
  const kind = record['kind'];
  const track = record['track'];
  return kind === 'mcp' || ((kind === 'tool' || kind === 'command') && Array.isArray(track)
    && (track as Object[]).length > 0);
}

function filterInput(entries: RoutineEventFilterView[], source: RoutineView | null,
  kept: RoutineTriggerState, emailSenders: string | null): Record<string, Object> {
  const output: Record<string, Object> = {};
  for (const entry of entries) {
    const active = entry.trigger === 'webhook' ? kept.webhookEnabled
      : entry.trigger === 'git' ? kept.githubEnabled
        : entry.trigger === 'email' ? Boolean(emailSenders)
          : entry.trigger === 'chat' ? Boolean(kept.messageProvider)
            && kept.messageProvider === source?.messageProvider
            : entry.trigger === 'watch' ? watchNarrowable(kept.watch) : false;
    if (!active) continue;
    const filter: Record<string, Object> = {};
    if (entry.contains.length > 0) filter['contains'] = entry.contains;
    if (entry.where.length > 0) {
      const where: Record<string, Object> = {};
      for (const row of entry.where) where[row.field] = row.values;
      filter['where'] = where;
    }
    output[entry.trigger] = filter;
  }
  return output;
}

function subscriptionRow(kind: string, filters: Record<string, Object>): Record<string, Object> {
  const row: Record<string, Object> = {};
  row['kind'] = kind;
  const filter = filters[kind] as Record<string, Object> | undefined;
  if (filter !== undefined) {
    for (const key of Object.keys(filter)) row[key] = filter[key];
  }
  return row;
}

// The editor changes legacy triggers only. Retain Space events and app subscriptions intact.
function subscriptionRows(source: RoutineView | null, kept: RoutineTriggerState, emailSenders: string | null,
  filters: Record<string, Object> = filterInput(source?.eventFilters ?? [], source, kept, emailSenders)): Record<string, Object>[] {
  const rows: Record<string, Object>[] = [];
  if (kept.webhookEnabled) rows.push(subscriptionRow('webhook', filters));
  if (kept.githubEnabled) rows.push(subscriptionRow('git', filters));
  if (emailSenders) {
    const email = subscriptionRow('email', filters);
    email['senders'] = emailSenders;
    rows.push(email);
  }
  if (kept.messageProvider) {
    const chat = subscriptionRow('chat', filters);
    chat['provider'] = kept.messageProvider;
    rows.push(chat);
  }
  for (const kind of ['event', 'app']) {
    for (const row of source?.subscriptions ?? []) {
      if (row['kind'] === kind) rows.push(row);
    }
  }
  return rows;
}

function saveError(error: string): RoutineSaveRequest {
  return { kind: 'error', error: error, body: null };
}

export function routineSaveRequest(draft: MobileRoutineDraft, routine: RoutineView | null,
  botId: string, timezone: string, copyOf: RoutineView | null): RoutineSaveRequest {
  const name = draft.name.trim();
  const prompt = draft.prompt.trim();
  if (!name) return saveError('name');
  if (!prompt) return saveError('prompt');
  const crons = draft.schedules.map(cronFromPreset);
  if (!validRoutineCrons(crons, routineScheduleLocked(routine))) return saveError('cron');
  const source = routine ?? copyOf;
  const kept = draftWebTriggers(source, draft);
  if (crons.length === 0 && kept.watch === null && !routineDraftEventTriggered(draft, source)) {
    return saveError('trigger');
  }
  if (routine !== null) {
    const body = routineChanges(draft, routine);
    if (!bodyChanged(body)) return { kind: 'unchanged', error: '', body: null };
    body.routineId = routine.id;
    return { kind: 'update', error: '', body: body };
  }
  const zone = draft.timezone ?? timezone;
  const endsAt = routineDraftEndsAt(draft.endsOn,
    routineCanEnd(crons, kept.watch !== null, routineDraftEventTriggered(draft, copyOf)), zone);
  const body: RoutineRequestBody = {
    botId: botId,
    name: name,
    prompt: prompt,
    crons: crons,
    timezone: zone,
    active: draft.active,
    notify: source?.notify ?? true,
  };
  if (draft.sendToMessagingApp !== undefined) body.sendToMessagingApp = draft.sendToMessagingApp;
  if (endsAt !== null) body.endsAt = endsAt;
  const filters = filterInput(source?.eventFilters ?? [], source, kept, draft.emailSenders);
  body.subscriptions = subscriptionRows(source, kept, draft.emailSenders, filters);
  if (source !== null) {
    body.watch = kept.watch;
    body.inChat = source.inChat;
    if (kept.watch !== null && filters['watch'] !== undefined) {
      const watch = JSON.parse(JSON.stringify(kept.watch)) as Record<string, Object>;
      watch['filter'] = filters['watch'];
      body.watch = watch;
      const eventFilters: Record<string, Object> = {};
      eventFilters['watch'] = filters['watch'];
      body.eventFilters = eventFilters;
    }
  }
  return { kind: 'create', error: '', body: body };
}

export function addRoutineTrigger(draft: MobileRoutineDraft, key: string): MobileRoutineDraft {
  if (key === 'schedule') {
    const preset: CronPreset = { freq: 'Every day', n: 3, unit: 'minutes', time: '9:00 AM', cron: '' };
    return routineDraftWith(draft, { schedules: [...draft.schedules, preset] });
  }
  if (key === 'email') return routineDraftWith(draft, { emailSenders: 'owner' });
  if (key === 'webhook') return routineDraftWith(draft, { webhookEnabled: true });
  if (key.startsWith('chat:')) {
    return routineDraftWith(draft, { messageProvider: key.slice('chat:'.length) });
  }
  return draft;
}

export function removeRoutineTrigger(draft: MobileRoutineDraft, key: string): MobileRoutineDraft {
  if (key === 'webhookEnabled') return routineDraftWith(draft, { webhookEnabled: false });
  if (key === 'githubEnabled') return routineDraftWith(draft, { githubEnabled: false });
  if (key === 'messageProvider') return routineDraftWith(draft, { messageProvider: null });
  if (key === 'watch') return routineDraftWith(draft, { watch: null });
  if (key === 'email') return routineDraftWith(draft, { emailSenders: null });
  return draft;
}

export function routineWebTriggerKeys(routine: RoutineTriggerState): string[] {
  const keys: string[] = [];
  if (routine.webhookEnabled) keys.push('webhookEnabled');
  if (routine.githubEnabled) keys.push('githubEnabled');
  if (routine.messageProvider) keys.push('messageProvider');
  if (routine.watch !== null) keys.push('watch');
  return keys;
}

export function messagingProviderName(provider: string): string {
  const telegram = /^telegram-(.+)$/.exec(provider)?.[1];
  if (telegram) return `Telegram (${telegram})`;
  const photon = /^photon-(.+)$/.exec(provider)?.[1];
  if (photon) return `iMessage (${photon})`;
  if (provider === 'sendblue' || provider === 'linq') return 'iMessage';
  if (provider === 'linq-whatsapp' || provider === 'whatsapp') return 'WhatsApp';
  if (provider === 'slack') return 'Slack';
  if (provider === 'telegram') return 'Telegram';
  if (provider === 'lark') return 'Feishu';
  if (provider === 'photon') return 'iMessage (Photon)';
  if (provider === 'teams') return 'Microsoft Teams';
  return provider;
}

export function routineMessagingApp(botId: string, identities: MessagingIdentityView[]): string {
  const identity = identities.find((item: MessagingIdentityView): boolean => item.botId === botId && !item.replyOnly);
  return identity ? messagingProviderName(identity.provider) : '';
}

export function chatConnections(status: MessagingStatusView | null,
  installations: MessagingIdentityView[]): MessagingIdentityView[] {
  if (status === null) return installations;
  const retired = status.workspaceProviders;
  const identities = status.identities.filter((identity: MessagingIdentityView): boolean =>
    Boolean(identity.workspaceSpaceId) || !retired.includes(identity.provider));
  return [...identities, ...installations, ...status.channelBots];
}

export function botChatApps(botId: string, connections: MessagingIdentityView[], receiving: string[]): string[] {
  const names = new Set<string>();
  const apps: string[] = [];
  for (const connection of connections) {
    const name = messagingProviderName(connection.provider);
    if (connection.botId !== botId || !receiving.includes(connection.provider) || names.has(name)) continue;
    names.add(name);
    apps.push(connection.provider);
  }
  return apps;
}

function quotedEventPhrases(phrases: string[], locale: string): string {
  const quoted = phrases.map((phrase: string): string => `"${phrase}"`);
  if (quoted.length < 2) return quoted.join('');
  if (locale === 'en') return `${quoted.slice(0, -1).join(', ')} or ${quoted[quoted.length - 1] ?? ''}`;
  if (locale.startsWith('zh')) return quoted.join('或');
  return quoted.join(', ');
}

function routineEventFilterText(trigger: string, filter: RoutineEventFilterView | undefined,
  locale: string, translate: RoutineTranslate): string {
  if (filter === undefined) return '';
  const parts: string[] = [];
  if (filter.contains.length > 0) parts.push(quotedEventPhrases(filter.contains, locale));
  for (const row of filter.where) {
    const whole = trigger === 'email' && row.field === 'from' || trigger === 'chat'
      || trigger === 'git' && ['action', 'repository', 'pull_request', 'from', 'branch', 'result'].includes(row.field);
    let label = row.field;
    if (trigger === 'chat' && row.field === 'from') {
      parts.push(translate('Specific sender'));
      continue;
    }
    else if (row.field === 'from') label = translate(trigger === 'git' ? 'user' : 'sender');
    else if (row.field === 'pull_request') label = translate('pull request');
    else if (row.field === 'result') label = translate('CI result');
    else if (row.field === 'authenticated') label = translate('signed');
    else if (['subject', 'reply', 'attachments', 'channel', 'action', 'repository', 'branch'].includes(row.field)) {
      label = translate(row.field);
    }
    const accepted = quotedEventPhrases(row.values, locale);
    parts.push(whole ? translate('{label} is {accepted}', routineTextValues('label', label, 'accepted', accepted))
      : translate('{label} has {accepted}', routineTextValues('label', label, 'accepted', accepted)));
  }
  return parts.join('; ');
}

export function routineFilter(routine: RoutineView, trigger: string): RoutineEventFilterView | undefined {
  return routine.eventFilters.find((filter: RoutineEventFilterView): boolean => filter.trigger === trigger);
}

function narrowed(label: string, trigger: string, routine: RoutineView, locale: string,
  translate: RoutineTranslate): string {
  const words = routineEventFilterText(trigger, routineFilter(routine, trigger), locale, translate);
  return words ? translate('{label} with {words}', routineTextValues('label', label, 'words', words)) : label;
}

export function routineTriggerNames(routine: RoutineView, locale: string,
  translate: RoutineTranslate): string[] {
  const rows: string[] = [];
  if (routine.webhookEnabled) rows.push(narrowed(translate('Webhook'), 'webhook', routine, locale, translate));
  if (routine.githubEnabled) rows.push(narrowed(translate('Git event'), 'git', routine, locale, translate));
  if (routine.messageProvider) {
    const app = messagingProviderName(routine.messageProvider);
    rows.push(narrowed(translate('{app} message', routineTextValue('app', app)), 'chat', routine, locale, translate));
  }
  if (routine.emailSenders) {
    rows.push(narrowed(translate('When an email arrives'), 'email', routine, locale, translate));
  }
  if (routine.watch !== null) rows.push(narrowed(translate('When something changes'), 'watch', routine, locale, translate));
  return rows;
}

export function formatRoutineEnd(endsAt: string, timezone: string, locale: string, now: Date): string {
  const end = new Date(endsAt);
  const sameYear = wallClock(end, timezone).slice(0, 4) === wallClock(now, timezone).slice(0, 4);
  const options: Intl.DateTimeFormatOptions = { timeZone: timezone, month: 'short', day: 'numeric' };
  if (!sameYear) options.year = 'numeric';
  if (!isEndOfZonedDay(end, timezone)) {
    options.hour = 'numeric';
    options.minute = '2-digit';
  }
  return end.toLocaleString(locale, options);
}

function routineTriggers(routine: RoutineView, locale: string, translate: RoutineTranslate,
  labels: CronLabels, now: Date): string {
  const parts = routine.crons.map((cron: string): string => formatCron(cron, labels));
  parts.push(...routineTriggerNames(routine, locale, translate));
  if (routine.endsAt !== null) {
    const end = formatRoutineEnd(routine.endsAt, routine.timezone, locale, now);
    parts.push(translate('until {end}', routineTextValue('end', end)));
  }
  return parts.join(', ');
}

export function routineRowDetail(routine: RoutineView, deviceZone: string, locale: string,
  translate: RoutineTranslate, labels: CronLabels, now: Date): string {
  const triggers = routineTriggers(routine, locale, translate, labels, now);
  const schedule = triggers && routine.timezone !== deviceZone ? `${triggers} (${routine.timezone})` : triggers;
  const state = routine.active ? routine.scheduleDelayed === true ? translate('Schedule delayed') : ''
    : translate('Paused');
  const owner = routine.runsAs && !routine.runsAs.isViewer ? routine.runsAs.name : '';
  return [schedule, state, owner].filter(Boolean).join(', ');
}

export function routineTriggerRows(routine: RoutineView, deviceZone: string, locale: string,
  translate: RoutineTranslate, labels: CronLabels): string[] {
  const zone = routine.timezone === deviceZone ? '' : ` (${routine.timezone})`;
  const rows = routine.crons.map((cron: string): string => `${formatCron(cron, labels)}${zone}`);
  rows.push(...routineTriggerNames(routine, locale, translate));
  return rows;
}

export function routineHistoryPage(routineId: string, before: RoutineRunCursorView | null): RoutineHistoryInput {
  if (before !== null) return { routineId: routineId, before: before, limit: 20 };
  return { routineId: routineId, limit: 5 };
}

export function mergeRoutineRunPages(pages: RoutineHistoryView[]): RoutineRunView[] {
  const seen = new Set<string>();
  const runs: RoutineRunView[] = [];
  for (const page of pages) {
    for (const run of page.runs) {
      if (seen.has(run.id)) continue;
      seen.add(run.id);
      runs.push(run);
    }
  }
  return runs;
}

export function routineRunDestination(run: RoutineRunView): RoutineRunDestination | null {
  if (run.messageId === null) return null;
  return { botId: run.groupId === null ? run.botId : '', groupId: run.groupId ?? '' };
}

export function routineRunLateness(run: RoutineRunView): number {
  if (run.lateSince === null || run.startedAt === null) return -1;
  return Math.floor((Date.parse(run.startedAt) - Date.parse(run.lateSince)) / 60_000);
}

export function routineRunAt(run: RoutineRunView): string {
  return run.startedAt ?? run.createdAt;
}

export function routineDefaultEndDay(draft: MobileRoutineDraft, now: Date, deviceZone: string): string {
  const zone = draft.timezone ?? deviceZone;
  return defaultRoutineEndDay(draft.schedules.map(cronFromPreset), zone, now);
}

export function scheduleNeedsTime(preset: CronPreset): boolean {
  return routineScheduleUsesTime(preset.freq);
}
