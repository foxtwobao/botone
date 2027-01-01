// B05 routine wire views. Every consumed field is guarded; malformed rows fail the read instead
// of leaking a partial write into the editor. Fields the mobile editor does not consume stay out.
import { asRecord, readBoolean, readOptionalText, readString } from './decode';

export interface RoutineWhereView {
  field: string;
  values: string[];
}

export interface RoutineEventFilterView {
  trigger: string;
  contains: string[];
  where: RoutineWhereView[];
}

export interface RoutineRunsAsView {
  name: string;
  isViewer: boolean;
}

export interface RoutineView {
  id: string;
  botId: string;
  name: string;
  prompt: string;
  crons: string[];
  timezone: string;
  active: boolean;
  notify: boolean;
  inChat: boolean;
  sendToMessagingApp?: boolean;
  webhookEnabled: boolean;
  githubEnabled: boolean;
  messageProvider: string | null;
  emailSenders: string | null;
  eventFilters: RoutineEventFilterView[];
  subscriptions?: Record<string, Object>[];
  /** Opaque web-created watch, kept byte-for-byte when a copy or unrelated edit is saved. */
  watch: Object | null;
  lastRunAt: string | null;
  nextRunAt: string | null;
  endsAt: string | null;
  scheduleDelayed?: boolean;
  createdAt: string;
  editable?: boolean;
  canUseInboundTriggers?: boolean;
  runsAs?: RoutineRunsAsView | null;
  useComputer?: boolean;
}

function strings(value: Object | undefined): string[] | null {
  if (!Array.isArray(value)) return null;
  const result: string[] = [];
  for (const item of value as Object[]) {
    if (typeof item !== 'string') return null;
    result.push(item as string);
  }
  return result;
}

function optionalBoolean(record: Record<string, Object>, key: string): boolean | null | undefined {
  const value = record[key];
  if (value === undefined) return undefined;
  return typeof value === 'boolean' ? value as boolean : null;
}

function eventFilters(value: Object | undefined): RoutineEventFilterView[] | null {
  if (value === undefined) return [];
  const record = asRecord(value);
  if (record === null) return null;
  const result: RoutineEventFilterView[] = [];
  for (const trigger of ['webhook', 'git', 'email', 'chat', 'watch']) {
    const raw = record[trigger];
    if (raw === undefined) continue;
    const filter = asRecord(raw);
    if (filter === null) return null;
    const containsRaw = filter['contains'];
    const contains = containsRaw === undefined ? [] : strings(containsRaw);
    if (contains === null || (containsRaw !== undefined && contains.length === 0)) return null;
    const where: RoutineWhereView[] = [];
    const whereRaw = filter['where'];
    if (whereRaw !== undefined) {
      const whereRecord = asRecord(whereRaw);
      if (whereRecord === null) return null;
      const fields = Object.keys(whereRecord);
      if (fields.length === 0) return null;
      for (const field of fields) {
        const values = strings(whereRecord[field]);
        if (values === null || values.length === 0) return null;
        const row: RoutineWhereView = { field: field, values: values };
        where.push(row);
      }
    }
    if (contains.length === 0 && where.length === 0) return null;
    const view: RoutineEventFilterView = { trigger: trigger, contains: contains, where: where };
    result.push(view);
  }
  return result;
}

export function decodeRoutine(json: Object | null): RoutineView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const id = readString(record, 'id');
  const botId = readString(record, 'botId');
  const name = readString(record, 'name');
  const prompt = readString(record, 'prompt');
  const crons = strings(record['crons']);
  const timezone = readString(record, 'timezone');
  const active = readBoolean(record, 'active');
  const notify = readBoolean(record, 'notify');
  const inChatRaw = record['inChat'];
  const inChat = inChatRaw === undefined ? false : typeof inChatRaw === 'boolean' ? inChatRaw as boolean : null;
  const sendToMessagingApp = optionalBoolean(record, 'sendToMessagingApp');
  const webhookEnabled = readBoolean(record, 'webhookEnabled');
  const githubEnabled = readBoolean(record, 'githubEnabled');
  const messageProvider = readOptionalText(record, 'messageProvider');
  const emailRaw = record['emailSenders'];
  const emailSenders = emailRaw === undefined || emailRaw === null ? null
    : typeof emailRaw === 'string' && (emailRaw === 'owner' || emailRaw === 'domain') ? emailRaw as string : undefined;
  const filters = eventFilters(record['eventFilters']);
  const watchRaw = record['watch'];
  const watch = watchRaw === null ? null : asRecord(watchRaw);
  const lastRunAt = readOptionalText(record, 'lastRunAt');
  const nextRunAt = readOptionalText(record, 'nextRunAt');
  const endsAt = readOptionalText(record, 'endsAt');
  const scheduleDelayed = optionalBoolean(record, 'scheduleDelayed');
  const createdAt = readString(record, 'createdAt');
  const editable = optionalBoolean(record, 'editable');
  const canUseInboundTriggers = optionalBoolean(record, 'canUseInboundTriggers');
  const useComputer = optionalBoolean(record, 'useComputer');
  if (!id || !botId || name === null || prompt === null || crons === null || timezone === null
    || active === null || notify === null || inChat === null || sendToMessagingApp === null
    || webhookEnabled === null || githubEnabled === null
    || messageProvider === undefined || emailSenders === undefined || filters === null
    || watch === null && watchRaw !== null || lastRunAt === undefined || nextRunAt === undefined
    || endsAt === undefined || scheduleDelayed === null || createdAt === null || editable === null
    || canUseInboundTriggers === null || useComputer === null) {
    return null;
  }
  const view: RoutineView = {
    id: id, botId: botId, name: name, prompt: prompt, crons: crons, timezone: timezone,
    active: active, notify: notify, inChat: inChat, webhookEnabled: webhookEnabled,
    githubEnabled: githubEnabled, messageProvider: messageProvider, emailSenders: emailSenders,
    eventFilters: filters, watch: watch, lastRunAt: lastRunAt, nextRunAt: nextRunAt, endsAt: endsAt,
    createdAt: createdAt,
  };
  const subscriptions = record['subscriptions'];
  if (subscriptions !== undefined) {
    if (!Array.isArray(subscriptions)) return null;
    const rows: Record<string, Object>[] = [];
    for (const value of subscriptions as Object[]) {
      const row = asRecord(value);
      if (row === null || !readString(row, 'kind')) return null;
      rows.push(row);
    }
    view.subscriptions = rows;
  }
  if (sendToMessagingApp !== undefined) view.sendToMessagingApp = sendToMessagingApp;
  if (scheduleDelayed !== undefined) view.scheduleDelayed = scheduleDelayed;
  if (editable !== undefined) view.editable = editable;
  if (canUseInboundTriggers !== undefined) view.canUseInboundTriggers = canUseInboundTriggers;
  if (useComputer !== undefined) view.useComputer = useComputer;
  const runsAsRaw = record['runsAs'];
  if (runsAsRaw === null) {
    view.runsAs = null;
  } else if (runsAsRaw !== undefined) {
    const runsAs = asRecord(runsAsRaw);
    const runsAsName = runsAs === null ? null : readString(runsAs, 'name');
    const isViewer = runsAs === null ? null : readBoolean(runsAs, 'isViewer');
    if (runsAsName === null || isViewer === null) return null;
    const runsAsView: RoutineRunsAsView = { name: runsAsName, isViewer: isViewer };
    view.runsAs = runsAsView;
  }
  return view;
}

export function decodeRoutines(json: Object | null): RoutineView[] | null {
  if (!Array.isArray(json)) return null;
  const result: RoutineView[] = [];
  for (const item of json as Object[]) {
    const routine = decodeRoutine(item);
    if (routine === null) return null;
    result.push(routine);
  }
  result.sort((a: RoutineView, b: RoutineView): number => {
    const byCreated = Date.parse(a.createdAt) - Date.parse(b.createdAt);
    return byCreated || a.id.localeCompare(b.id);
  });
  return result;
}

export interface RoutineRunView {
  id: string;
  botId: string;
  groupId: string | null;
  status: string;
  error: string | null;
  createdAt: string;
  startedAt: string | null;
  lateSince: string | null;
  completedAt: string | null;
  messageId: string | null;
}

export interface RoutineRunCursorView {
  id: string;
  createdAt: string;
}

export interface RoutineHistoryView {
  runs: RoutineRunView[];
  nextCursor: RoutineRunCursorView | null;
}

const RUN_STATUSES: string[] = ['queued', 'leased', 'running', 'waiting_input', 'waiting_takeover',
  'completed', 'failed', 'cancelled'];

export function decodeRoutineRun(json: Object | null): RoutineRunView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const id = readString(record, 'id');
  const botId = readString(record, 'botId');
  const groupId = readOptionalText(record, 'groupId');
  const status = readString(record, 'status');
  const error = readOptionalText(record, 'error');
  const createdAt = readString(record, 'createdAt');
  const startedAt = readOptionalText(record, 'startedAt');
  const lateSince = readOptionalText(record, 'lateSince');
  const completedAt = readOptionalText(record, 'completedAt');
  const messageId = readOptionalText(record, 'messageId');
  if (!id || !botId || groupId === undefined || status === null || !RUN_STATUSES.includes(status)
    || error === undefined || createdAt === null || startedAt === undefined || lateSince === undefined
    || completedAt === undefined || messageId === undefined) return null;
  const view: RoutineRunView = {
    id: id, botId: botId, groupId: groupId, status: status, error: error, createdAt: createdAt,
    startedAt: startedAt, lateSince: lateSince, completedAt: completedAt, messageId: messageId,
  };
  return view;
}

export function decodeRoutineHistory(json: Object | null): RoutineHistoryView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const rawRuns = record['runs'];
  if (!Array.isArray(rawRuns)) return null;
  const runs: RoutineRunView[] = [];
  for (const item of rawRuns as Object[]) {
    const run = decodeRoutineRun(item);
    if (run === null) return null;
    runs.push(run);
  }
  const cursorRaw = record['nextCursor'];
  let cursor: RoutineRunCursorView | null = null;
  if (cursorRaw !== null) {
    const recordCursor = asRecord(cursorRaw);
    const id = recordCursor === null ? null : readString(recordCursor, 'id');
    const createdAt = recordCursor === null ? null : readString(recordCursor, 'createdAt');
    if (!id || createdAt === null) return null;
    const value: RoutineRunCursorView = { id: id, createdAt: createdAt };
    cursor = value;
  }
  const view: RoutineHistoryView = { runs: runs, nextCursor: cursor };
  return view;
}

export interface BotEmailView {
  domain: string;
  address: string | null;
}

export function decodeBotEmail(json: Object | null): BotEmailView | null {
  if (json === null) return null;
  const record = asRecord(json);
  if (record === null) return null;
  const domain = readString(record, 'domain');
  const address = readOptionalText(record, 'address');
  if (domain === null || address === undefined) return null;
  const view: BotEmailView = { domain: domain, address: address };
  return view;
}

export function decodeClaimedEmailAddress(json: Object | null): string | null {
  const record = asRecord(json);
  return record === null ? null : readString(record, 'address');
}

export interface MessagingIdentityView {
  botId: string;
  provider: string;
  replyOnly: boolean;
  workspaceSpaceId: string;
}

export interface MessagingStatusView {
  providers: string[];
  identities: MessagingIdentityView[];
  channelBots: MessagingIdentityView[];
  workspaceProviders: string[];
}

function messagingIdentity(json: Object | null): MessagingIdentityView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const botId = readString(record, 'botId');
  const provider = readString(record, 'provider');
  const replyOnly = record['replyOnly'] === true;
  const workspace = readOptionalText(record, 'workspaceSpaceId');
  if (!botId || provider === null || workspace === undefined) return null;
  const view: MessagingIdentityView = {
    botId: botId, provider: provider, replyOnly: replyOnly, workspaceSpaceId: workspace ?? '',
  };
  return view;
}

export function decodeMessagingStatus(json: Object | null): MessagingStatusView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const providers = strings(record['providers']);
  const identitiesRaw = record['identities'];
  if (providers === null || !Array.isArray(identitiesRaw)) return null;
  const identities: MessagingIdentityView[] = [];
  for (const item of identitiesRaw as Object[]) {
    const identity = messagingIdentity(item);
    if (identity === null) return null;
    identities.push(identity);
  }
  const channelBots: MessagingIdentityView[] = [];
  const channelsRaw = record['channelBots'];
  if (channelsRaw !== undefined) {
    if (!Array.isArray(channelsRaw)) return null;
    for (const item of channelsRaw as Object[]) {
      const channel = messagingIdentity(item);
      if (channel === null) return null;
      channelBots.push(channel);
    }
  }
  const workspaceRaw = record['workspaceProviders'];
  const workspaceProviders = workspaceRaw === undefined ? [] : strings(workspaceRaw);
  if (workspaceProviders === null) return null;
  const view: MessagingStatusView = {
    providers: providers, identities: identities, channelBots: channelBots,
    workspaceProviders: workspaceProviders,
  };
  return view;
}

export function decodeMessagingInstallations(json: Object | null): MessagingIdentityView[] | null {
  const record = asRecord(json);
  const installations = record === null ? null : record['installations'];
  if (!Array.isArray(installations)) return null;
  const result: MessagingIdentityView[] = [];
  for (const item of installations as Object[]) {
    const row = asRecord(item);
    const botId = row === null ? null : readString(row, 'botId');
    const provider = row === null ? null : readString(row, 'provider');
    if (!botId || provider === null) return null;
    const view: MessagingIdentityView = {
      botId: botId, provider: provider, replyOnly: false, workspaceSpaceId: 'workspace',
    };
    result.push(view);
  }
  return result;
}

export interface RoutineTestRunView {
  runId: string;
  groupId: string | null;
}

export function decodeRoutineTestRun(json: Object | null): RoutineTestRunView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const runId = readString(record, 'runId');
  const groupId = readOptionalText(record, 'groupId');
  if (!runId || groupId === undefined) return null;
  const view: RoutineTestRunView = { runId: runId, groupId: groupId };
  return view;
}

export function decodeAccountEmail(json: Object | null): string | null {
  const record = asRecord(json);
  if (record === null) return null;
  const email = readString(record, 'email');
  if (email === null || !email.includes('@')) return null;
  return email.slice(email.lastIndexOf('@') + 1);
}

export function decodeWebhookReady(json: Object | null): boolean {
  const record = asRecord(json);
  if (record === null) return false;
  return readString(record, 'path') !== null && readBoolean(record, 'webhookConfigured') === true;
}
