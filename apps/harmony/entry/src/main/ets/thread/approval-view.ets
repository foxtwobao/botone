// Rich ask-card decoding and state, aligned with the contracts' ask block and mobile card helpers.
// Kept independent from ArkUI so settled/expired states and outgoing payloads can be port-tested.
// Verbatim zod 4.6.7's practical email expression, used by z.email() in OutgoingDraftValues.
const ZOD_EMAIL = /^(?:[A-Za-z0-9_'+\-]+\.)*[A-Za-z0-9_'+\-]*[A-Za-z0-9_+-]@(?:[A-Za-z0-9][A-Za-z0-9\-]*\.)+[A-Za-z]{2,}$/;

export interface ApprovalActionState {
  id: string;
  label: string;
  outcome?: string;
}

export interface EmailEnvelopeView {
  to: string[];
  cc: string[];
}

export interface RoutineChangeView {
  field: string;
  before: string | boolean | null;
  after: string | boolean | null;
}

export interface RoutineUpdateView {
  reason: string;
  changes: RoutineChangeView[];
}

export interface ReceiptItemView {
  name: string;
  amount: string;
}

export interface ReceiptMoreView {
  count: number;
  atLeast: boolean;
}

export interface AskReceiptView {
  button: string;
  items: ReceiptItemView[];
  more: ReceiptMoreView | null;
  amount: string;
  amountSource: string;
  total: string;
}

export interface OutgoingDraftValuesView {
  kind: string;
  to: string;
  subject: string;
  body: string;
  replyTo: string;
}

export interface OutgoingDraftView {
  source: string;
  values: OutgoingDraftValuesView;
  replyLink: string;
}

export interface InstructionUpdateView {
  botId: string;
  before: string;
  after: string;
  reason: string;
  undoVersionId: string;
}

export interface SettingsUpdateView {
  botId: string;
  before: Record<string, Object>;
  after: Record<string, Object>;
}

export interface ApprovalAskView {
  isApproval: boolean;
  answered: boolean;
  expired: boolean;
  dismissed: boolean;
  answer: string;
  nativeDelivery: string;
  site: string;
  anySite: boolean;
  detailFormat: string;
  detailMarkdown: boolean;
  detailCode: boolean;
  settled: boolean;
  email: EmailEnvelopeView | null;
  emailRecipients: string[];
  routine: RoutineUpdateView | null;
  receipt: AskReceiptView | null;
  outgoingDraft: OutgoingDraftView | null;
  instruction: InstructionUpdateView | null;
  settings: SettingsUpdateView | null;
}

export interface EmailApprovalContent {
  subject: string;
  body: string;
  long: boolean;
}

function record(value: Object | undefined): Record<string, Object> | null {
  return value !== undefined && value !== null && typeof value === 'object' && !Array.isArray(value)
    ? value as Record<string, Object> : null;
}

function text(value: Object | undefined): string {
  return typeof value === 'string' ? value as string : '';
}

function strings(value: Object | undefined): string[] {
  if (!Array.isArray(value)) return [];
  return (value as Object[]).filter((item: Object): boolean => typeof item === 'string')
    .map((item: Object): string => item as string);
}

function emailEnvelope(value: Object | undefined): EmailEnvelopeView | null {
  const source = record(value);
  if (source === null) return null;
  return { to: strings(source['to']), cc: strings(source['cc']) };
}

function routineValue(value: Object | undefined): string | boolean | null | undefined {
  if (value === null) return null;
  if (typeof value === 'string' || typeof value === 'boolean') return value as string | boolean;
  return undefined;
}

function routineUpdate(value: Object | undefined): RoutineUpdateView | null {
  const source = record(value);
  if (source === null || !Array.isArray(source['changes'])) return null;
  const changes: RoutineChangeView[] = [];
  for (const item of source['changes'] as Object[]) {
    const change = record(item);
    if (change === null) continue;
    const field = text(change['field']);
    const before = routineValue(change['before']);
    const after = routineValue(change['after']);
    if (!field || before === undefined || after === undefined) continue;
    changes.push({ field: field, before: before, after: after });
  }
  return changes.length > 0 ? { reason: text(source['reason']), changes: changes } : null;
}

function askReceipt(value: Object | undefined): AskReceiptView | null {
  const source = record(value);
  if (source === null || !Array.isArray(source['items'])) return null;
  const items: ReceiptItemView[] = [];
  for (const item of source['items'] as Object[]) {
    const row = record(item);
    if (row === null) continue;
    const name = text(row['name']);
    const amount = text(row['amount']);
    if (name && amount) items.push({ name: name, amount: amount });
  }
  let more: ReceiptMoreView | null = null;
  const moreRecord = record(source['more']);
  if (moreRecord !== null && typeof moreRecord['count'] === 'number'
    && typeof moreRecord['atLeast'] === 'boolean') {
    more = { count: moreRecord['count'] as number, atLeast: moreRecord['atLeast'] as boolean };
  }
  const amountSource = text(source['amountSource']);
  if (amountSource !== 'button' && amountSource !== 'page') return null;
  return {
    button: text(source['button']), items: items, more: more, amount: text(source['amount']),
    amountSource: amountSource, total: text(source['total']),
  };
}

function outgoingDraft(value: Object | undefined): OutgoingDraftView | null {
  const source = record(value);
  if (source === null) return null;
  const raw = record(source['values']);
  const kind = text(raw?.['kind']);
  const body = text(raw?.['body']);
  if (raw === null || (kind !== 'email' && kind !== 'message' && kind !== 'post')) return null;
  const values: OutgoingDraftValuesView = {
    kind: kind, to: text(raw['to']), subject: text(raw['subject']), body: body,
    replyTo: text(raw['replyTo']),
  };
  const sourceName = text(source['source']);
  if (!sourceName) return null;
  return { source: sourceName, values: values, replyLink: text(source['replyLink']) };
}

function instructionUpdate(value: Object | undefined): InstructionUpdateView | null {
  const source = record(value);
  if (source === null) return null;
  const botId = text(source['botId']);
  if (!botId) return null;
  return {
    botId: botId, before: text(source['before']), after: text(source['after']),
    reason: text(source['reason']), undoVersionId: text(source['undoVersionId']),
  };
}

function settingsUpdate(value: Object | undefined): SettingsUpdateView | null {
  const source = record(value);
  const before = record(source?.['before']);
  const after = record(source?.['after']);
  const botId = text(source?.['botId']);
  return source !== null && before !== null && after !== null && botId
    ? { botId: botId, before: before, after: after } : null;
}

function rawActions(value: Object | undefined): ApprovalActionState[] {
  if (!Array.isArray(value)) return [];
  const actions: ApprovalActionState[] = [];
  for (const item of value as Object[]) {
    const action = record(item);
    if (action === null) continue;
    const id = text(action['id']);
    if (id) actions.push({ id: id, label: text(action['label']) || id, outcome: text(action['outcome']) });
  }
  return actions;
}

function approvalBlock(block: Record<string, Object>, actions: ApprovalActionState[]): boolean {
  const gated = block['approvalEffectId'] === undefined && block['nativeKind'] !== 'permission';
  if (gated || actions.length === 0) return false;
  const ids = actions.map((action: ApprovalActionState): string => action.id);
  return ids.includes('allow') && ids.includes('deny')
    && ids.every((id: string): boolean => id === 'allow' || id === 'always' || id === 'deny');
}

/** Null for a plain conversational ask; non-null for permission and rich approval cards. */
export function decodeApprovalAsk(block: Record<string, Object>): ApprovalAskView | null {
  const relevant = block['approvalEffectId'] !== undefined || block['nativeKind'] === 'permission'
    || block['outgoingDraft'] !== undefined || block['instructionUpdate'] !== undefined
    || block['settingsUpdate'] !== undefined || block['routineUpdate'] !== undefined
    || block['receipt'] !== undefined || block['emailEnvelope'] !== undefined;
  if (!relevant) return null;
  const actions = rawActions(block['actions']);
  const answered = block['status'] === 'answered';
  const email = emailEnvelope(block['emailEnvelope']);
  const routine = routineUpdate(block['routineUpdate']);
  const receipt = askReceipt(block['receipt']);
  const draft = outgoingDraft(block['outgoingDraft']);
  const instruction = instructionUpdate(block['instructionUpdate']);
  const settings = settingsUpdate(block['settingsUpdate']);
  const isApproval = approvalBlock(block, actions);
  return {
    isApproval: isApproval,
    answered: answered,
    expired: block['expired'] === true,
    dismissed: block['dismissed'] === true,
    answer: text(block['answer']),
    nativeDelivery: text(block['nativeDelivery']),
    site: text(block['site']),
    anySite: block['anySite'] === true,
    detailFormat: text(block['detailFormat']),
    detailMarkdown: block['detailMarkdown'] === true && text(block['detailFormat']) !== 'code'
      && block['approvalEffectId'] === undefined && block['instructionUpdate'] === undefined,
    detailCode: text(block['detailFormat']) === 'code' || (!text(block['detailFormat'])
      && typeof block['approvalEffectId'] === 'string' && text(block['approvalEffectId']).length > 0),
    settled: answered && isApproval && draft === null && routine === null && receipt === null
      && instruction === null && settings === null,
    email: email,
    emailRecipients: strings(block['emailRecipients']),
    routine: routine,
    receipt: receipt,
    outgoingDraft: draft,
    instruction: instruction,
    settings: settings,
  };
}

export function isApprovalAccepted(approval: ApprovalAskView, actions: ApprovalActionState[]): boolean {
  return !approval.expired && approval.answer !== 'deny'
    && actions.find((action: ApprovalActionState): boolean => action.id === approval.answer)?.outcome !== 'cancelled';
}

/** A msgid selector; the UI supplies translations and arbitrary custom answer text separately. */
export function approvalAnswerKind(approval: ApprovalAskView, actions: ApprovalActionState[]): string {
  if (approval.expired) return 'Expired';
  if (approval.dismissed) return 'Dismissed';
  const selected = actions.find((action: ApprovalActionState): boolean => action.id === approval.answer);
  if (approval.isApproval && selected?.outcome === 'created') return 'Created';
  if (approval.isApproval && selected?.outcome === 'cancelled') return 'Cancelled';
  if (approval.isApproval && approval.answer === 'allow' && selected?.label === 'Apply now') return 'Approved';
  if (approval.isApproval && approval.answer === 'allow') {
    const inSpace = actions.some((action: ApprovalActionState): boolean =>
      action.label === 'Allow in this space' || action.label === 'Allow for this chat');
    return inSpace ? 'Allowed in this space' : 'Allowed once';
  }
  if (approval.isApproval && approval.answer === 'always') return 'Always allowed';
  if (approval.isApproval && approval.answer === 'deny') return 'Denied';
  return approval.answer ? 'Answered: {answer}' : 'Answered';
}

export function selectedApprovalAnswer(answer: string, actions: ApprovalActionState[]): string {
  return actions.find((action: ApprovalActionState): boolean => action.id === answer.trim())?.label ?? answer;
}

export function settledApprovalTitle(value: string): string {
  return value.replace(/\\([\\`*_{}\[\]<>()#+\-.!_|~])/g, '$1').trim()
    .replace(/^Allow\s+/i, '').replace(/\?$/, '');
}

export function emailApprovalContent(detail: string, expanded: boolean): EmailApprovalContent {
  const separator = detail.indexOf('\n\n');
  const subject = separator < 0 ? '' : detail.slice(0, separator);
  const body = separator < 0 ? detail : detail.slice(separator + 2);
  const preview = body.split('\n', 9).slice(0, 8).join('\n').slice(0, 600)
    .replace(/[\uD800-\uDBFF]$/, '');
  const long = preview.length < body.length;
  return { subject: subject, body: long && !expanded ? `${preview.trimEnd()}…` : body, long: long };
}

export function visibleReceiptItems(items: ReceiptItemView[], labels: string[]): ReceiptItemView[] {
  const own = labels.map((label: string): string => label.trim().toLocaleLowerCase()).filter(Boolean);
  return items.filter((item: ReceiptItemView): boolean => {
    const name = item.name.trim().toLocaleLowerCase();
    return !own.some((label: string): boolean => name.startsWith(label)
      && !/^[\p{L}\p{N}]/u.test(name.slice(label.length)));
  });
}

export const ALLOW_ANY_SITE_ANSWER = 'always_any_site';

/** Answers in the title menu, matching core approvalMenuAnswers. */
export function approvalMenuAnswers(approval: ApprovalAskView,
  actions: ApprovalActionState[]): string[] {
  if (!actions.some((action: ApprovalActionState): boolean => action.id === 'always')) return [];
  const answers: string[] = [];
  if (approval.routine !== null || approval.email !== null) answers.push('always');
  if (approval.anySite) answers.push(ALLOW_ANY_SITE_ANSWER);
  return answers;
}

export interface RichApprovalAnswerability {
  active: boolean;
  answerable: boolean;
  answered: boolean;
  expired: boolean;
  dismissed: boolean;
  nativeDelivery: string;
  instruction: boolean;
  hasAnswers: boolean;
}

/** Native requests answer only while pending; instruction edits are the one protected-card exception. */
export function richApprovalCanAnswer(input: RichApprovalAnswerability): boolean {
  const nativePending = !input.nativeDelivery || input.nativeDelivery === 'pending';
  return input.active && !input.answered && !input.expired && !input.dismissed && nativePending
    && (input.answerable || input.instruction) && input.hasAnswers;
}

export function outgoingDraftValid(values: OutgoingDraftValuesView): boolean {
  if (values.body.length > 16000 || values.subject.length > 998 || /[\r\n]/.test(values.subject)) return false;
  if (values.kind === 'email') {
    return values.to.length <= 254 && ZOD_EMAIL.test(values.to)
      && (values.subject.trim().length > 0 || values.body.trim().length > 0);
  }
  if (values.kind === 'message') {
    return values.to.length > 0 && values.to.length <= 254 && /^\S+$/.test(values.to)
      && values.body.trim().length > 0;
  }
  return values.kind === 'post' && values.body.trim().length > 0;
}

export function outgoingDraftAnswer(values: OutgoingDraftValuesView): string {
  const value: Record<string, Object> = {};
  value['kind'] = values.kind;
  if (values.kind !== 'post') value['to'] = values.to;
  if (values.kind === 'email') value['subject'] = values.subject;
  if (values.kind === 'post' && values.replyTo) value['replyTo'] = values.replyTo;
  value['body'] = values.body;
  const wrapper: Record<string, Object> = {};
  wrapper['outgoingDraft'] = value;
  return JSON.stringify(wrapper);
}

export function outgoingDraftStatus(approval: ApprovalAskView, canAnswer: boolean, submitted: string): string {
  const decision = approval.answered ? approval.answer : submitted;
  if (approval.expired) return 'expired';
  if (decision === 'deny') return 'discarded';
  if (decision) return 'approved';
  return canAnswer ? 'pending' : 'inactive';
}

export function undoInstructionInput(update: InstructionUpdateView): Record<string, Object> {
  const input: Record<string, Object> = {};
  input['botId'] = update.botId;
  input['versionId'] = update.undoVersionId;
  input['expectedInstructions'] = update.after;
  input['undo'] = true;
  return input;
}

export function undoSettingsInput(update: SettingsUpdateView): Record<string, Object> {
  const input: Record<string, Object> = {};
  input['botId'] = update.botId;
  for (const key of Object.keys(update.before)) input[key] = update.before[key];
  input['expectedSettings'] = update.after;
  return input;
}
