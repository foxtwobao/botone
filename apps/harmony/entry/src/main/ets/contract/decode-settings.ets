// B10 settings wire views: what Settings reads about the account's usage, plan allowances and
// billing, and the spending limit, payment wallet and trusted link sites. Guarded like
// contract/decode: a consumed field that is missing or mistyped fails its row (null), a field no
// screen consumes is ignored, and an optional field that is absent reads as its neutral value.
import {
  asRecord,
  readBoolean,
  readNumber,
  readOptionalBooleanValue,
  readOptionalNumberValue,
  readOptionalStringList,
  readOptionalText,
  readString,
} from './decode';

export interface UsageFigureView {
  inputTokens: number | null;
  outputTokens: number | null;
  totalTokens: number | null;
  costUsd: number | null;
  modelCalls: number | null;
  /** The figures that add up only the calls that reported them. */
  partial: string[];
}

/** Usage adds up by provider and model ID (core usageModelKey). */
export interface UsageModelIdentityView {
  provider: string;
  model: string;
}

export interface UsageModelRowView extends UsageModelIdentityView, UsageFigureView {}

export interface UsageSummaryView extends UsageFigureView {
  runs: number;
  models: UsageModelRowView[];
}

export interface PlanWindowView {
  period: string;
  usedPercent: number;
  resetsAt: string | null;
}

/** One subscription sign-in's allowances, as its provider last reported them. */
export interface PlanLimitsView {
  credentialId: string;
  name: string;
  label: string;
  /** ok | stale | unavailable; a server that omits it means ok. */
  status: string;
  windows: PlanWindowView[];
}

export interface BillingPlanUsageView {
  usedPercent: number;
  resetsAt: string;
  extraUsd: number | null;
  extraCredits: number | null;
}

export interface BillingTierView {
  tier: string;
  name: string;
  monthlyPriceCents: number;
  annualPriceCents: number | null;
  computerSize: string;
  computerHours: number;
  computerSizeChoice: boolean;
  aiUsageMultiple: number | null;
}

export interface BillingUsedUpKindView {
  kind: string;
  resetsAt: string;
}

export interface BillingReferralView {
  url: string;
  rewards: number;
}

export interface BillingStatusView {
  funding: string | null;
  balanceUsd: number | null;
  monthlyAmountCents: number | null;
  planUsage: BillingPlanUsageView | null;
  unifiedPlan: boolean;
  canChangeMonthlyCredits: boolean;
  creditPurchasesEnabled: boolean;
  creditAmounts: number[] | null;
  byokPriceCents: number | null;
  byokInterval: string | null;
  byokAnnualPriceCents: number | null;
  byokTier: string | null;
  canChangeByokPlan: boolean;
  canEndTrial: boolean;
  canRenewByokTrial: boolean;
  storeBilling: string | null;
  appStoreBilling: boolean;
  storeManaged: boolean;
  storeCancelRequired: boolean;
  byokTiers: BillingTierView[];
  byokFreeUntil: string | null;
  freePeriodEnded: boolean;
  trialCardBlocked: boolean;
  access: boolean;
  canManage: boolean;
  trialAvailable: boolean;
  trialDays: number;
  state: string;
  seats: number;
  trialEndsAt: string | null;
  currentPeriodEndsAt: string | null;
  cancelAtPeriodEnd: boolean;
  hasCustomer: boolean;
  computerHoursLeft: number | null;
  standardComputerHours: boolean;
  computerHoursResetAt: string | null;
  usedUpKinds: BillingUsedUpKindView[];
  referral: BillingReferralView | null;
}

export interface ComputerUsageRowView {
  id: string;
  scope: string;
  botName: string | null;
  hours: number;
}

export interface ComputerUsageView {
  computers: ComputerUsageRowView[];
  otherHours: number;
}

export interface SpendingLimitView {
  amount: number;
  currency: string;
  period: string;
}

export interface SpendingStatusView {
  limit: SpendingLimitView | null;
  spent: number;
  shown: boolean;
}

export interface SpendingPaymentView {
  id: string;
  site: string;
  amount: number;
  currency: string;
  botName: string | null;
  createdAt: string;
}

/** disconnected | connecting | connected; the sign-in fields read only while connecting. */
export interface PaymentWalletView {
  status: string;
  userCode: string;
  verificationUrl: string;
}

export interface AvatarGenerationView {
  available: boolean;
  canCreateDesigner: boolean;
}

function figure(record: Record<string, Object>): UsageFigureView | null {
  const totalTokens = readOptionalNumberValue(record, 'totalTokens');
  const costUsd = readOptionalNumberValue(record, 'costUsd');
  const modelCalls = readOptionalNumberValue(record, 'modelCalls');
  const partial = readOptionalStringList(record, 'partial');
  if (totalTokens === undefined || costUsd === undefined || modelCalls === undefined || partial === undefined) {
    return null;
  }
  const view: UsageFigureView = {
    inputTokens: readNumber(record, 'inputTokens'),
    outputTokens: readNumber(record, 'outputTokens'),
    totalTokens: totalTokens,
    costUsd: costUsd,
    modelCalls: modelCalls,
    partial: partial ?? [],
  };
  return view;
}

function modelRow(entry: Object): UsageModelRowView | null {
  const record = asRecord(entry);
  if (record === null) {
    return null;
  }
  const rowFigure = figure(record);
  const provider = readString(record, 'provider');
  const model = readString(record, 'model');
  if (rowFigure === null || provider === null || model === null) {
    return null;
  }
  const row: UsageModelRowView = {
    inputTokens: rowFigure.inputTokens,
    outputTokens: rowFigure.outputTokens,
    totalTokens: rowFigure.totalTokens,
    costUsd: rowFigure.costUsd,
    modelCalls: rowFigure.modelCalls,
    partial: rowFigure.partial,
    provider: provider,
    model: model,
  };
  return row;
}

export function decodeUsageSummary(json: Object | null): UsageSummaryView | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const totals = figure(record);
  const runs = readNumber(record, 'runs');
  if (totals === null || runs === null) {
    return null;
  }
  const view: UsageSummaryView = {
    inputTokens: totals.inputTokens,
    outputTokens: totals.outputTokens,
    totalTokens: totals.totalTokens,
    costUsd: totals.costUsd,
    modelCalls: totals.modelCalls,
    partial: totals.partial,
    runs: runs,
    models: [],
  };
  const rawModels = record['models'];
  if (rawModels === undefined || rawModels === null) {
    return view;
  }
  if (!Array.isArray(rawModels)) {
    return null;
  }
  for (const entry of rawModels as Object[]) {
    const row = modelRow(entry);
    if (row === null) {
      return null;
    }
    view.models.push(row);
  }
  return view;
}

const PLAN_PERIODS: string[] = ['session', 'week', 'month'];

export function decodePlanLimits(json: Object | null): PlanLimitsView[] | null {
  if (json === null || !Array.isArray(json)) {
    return null;
  }
  const plans: PlanLimitsView[] = [];
  for (const entry of json as Object[]) {
    const record = asRecord(entry);
    if (record === null) {
      return null;
    }
    const credentialId = readString(record, 'credentialId');
    const name = readString(record, 'name');
    const label = readString(record, 'label');
    const status = readOptionalText(record, 'status');
    const rawWindows = record['windows'];
    if (credentialId === null || name === null || label === null || status === undefined
      || !Array.isArray(rawWindows)) {
      return null;
    }
    const plan: PlanLimitsView = {
      credentialId: credentialId, name: name, label: label, status: status ?? 'ok', windows: [],
    };
    for (const windowEntry of rawWindows as Object[]) {
      const window = asRecord(windowEntry);
      if (window === null) {
        return null;
      }
      const period = readString(window, 'period');
      const usedPercent = readNumber(window, 'usedPercent');
      const resetsAt = readOptionalText(window, 'resetsAt');
      if (period === null || !PLAN_PERIODS.includes(period) || usedPercent === null || usedPercent < 0
        || usedPercent > 100 || resetsAt === undefined) {
        return null;
      }
      plan.windows.push({ period: period, usedPercent: usedPercent, resetsAt: resetsAt });
    }
    plans.push(plan);
  }
  return plans;
}

function planUsage(record: Record<string, Object>): BillingPlanUsageView | null | undefined {
  const raw = record['planUsage'];
  if (raw === undefined || raw === null) {
    return null;
  }
  const usage = asRecord(raw);
  if (usage === null) {
    return undefined;
  }
  const usedPercent = readNumber(usage, 'usedPercent');
  const resetsAt = readString(usage, 'resetsAt');
  const extraUsd = readOptionalNumberValue(usage, 'extraUsd');
  const extraCredits = readOptionalNumberValue(usage, 'extraCredits');
  if (usedPercent === null || resetsAt === null || extraUsd === undefined || extraCredits === undefined) {
    return undefined;
  }
  const view: BillingPlanUsageView = {
    usedPercent: usedPercent, resetsAt: resetsAt, extraUsd: extraUsd, extraCredits: extraCredits,
  };
  return view;
}

function tier(entry: Object): BillingTierView | null {
  const record = asRecord(entry);
  if (record === null) {
    return null;
  }
  const values: BillingTierView = {
    tier: '', name: '', monthlyPriceCents: 0, annualPriceCents: null, computerSize: '', computerHours: 0,
    computerSizeChoice: false, aiUsageMultiple: null,
  };
  values.tier = readString(record, 'tier') ?? '';
  values.name = readString(record, 'name') ?? '';
  values.computerSize = readString(record, 'computerSize') ?? '';
  values.monthlyPriceCents = readNumber(record, 'monthlyPriceCents') ?? -1;
  values.computerHours = readNumber(record, 'computerHours') ?? -1;
  const annual = readOptionalNumberValue(record, 'annualPriceCents');
  const choice = readOptionalBooleanValue(record, 'computerSizeChoice');
  const multiple = readOptionalNumberValue(record, 'aiUsageMultiple');
  if (!values.tier || !values.name || !values.computerSize || values.monthlyPriceCents < 0
    || values.computerHours < 0 || annual === undefined || choice === undefined || multiple === undefined) {
    return null;
  }
  values.annualPriceCents = annual;
  values.computerSizeChoice = choice === true;
  values.aiUsageMultiple = multiple;
  return values;
}

function usedUpKind(entry: Object): BillingUsedUpKindView | null {
  const record = asRecord(entry);
  if (record === null) {
    return null;
  }
  const kind = readString(record, 'kind');
  const resetsAt = readString(record, 'resetsAt');
  if (kind === null || resetsAt === null) {
    return null;
  }
  return { kind: kind, resetsAt: resetsAt };
}

function referral(record: Record<string, Object>): BillingReferralView | null | undefined {
  const raw = record['referral'];
  if (raw === undefined || raw === null) {
    return null;
  }
  const link = asRecord(raw);
  if (link === null) {
    return undefined;
  }
  const url = readString(link, 'url');
  const rewards = readNumber(link, 'rewards');
  if (url === null || rewards === null || rewards < 0) {
    return undefined;
  }
  return { url: url, rewards: rewards };
}

/** The fields the account hub and the Billing page consume; each optional one absent reads neutral. */
export function decodeBillingStatus(json: Object | null): BillingStatusView | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const access = readBoolean(record, 'access');
  const canManage = readBoolean(record, 'canManage');
  const trialAvailable = readBoolean(record, 'trialAvailable');
  const trialDays = readNumber(record, 'trialDays');
  const state = readString(record, 'state');
  const seats = readNumber(record, 'seats');
  const trialEndsAt = readOptionalText(record, 'trialEndsAt');
  const currentPeriodEndsAt = readOptionalText(record, 'currentPeriodEndsAt');
  const cancelAtPeriodEnd = readBoolean(record, 'cancelAtPeriodEnd');
  const hasCustomer = readBoolean(record, 'hasCustomer');
  const usage = planUsage(record);
  const link = referral(record);
  if (access === null || canManage === null || trialAvailable === null || trialDays === null
    || state === null || seats === null || trialEndsAt === undefined || currentPeriodEndsAt === undefined
    || cancelAtPeriodEnd === null || hasCustomer === null || usage === undefined || link === undefined) {
    return null;
  }
  const flags: string[] = ['unifiedPlan', 'canChangeMonthlyCredits', 'canChangeByokPlan', 'canEndTrial',
    'canRenewByokTrial', 'appStoreBilling', 'storeManaged', 'storeCancelRequired', 'freePeriodEnded',
    'trialCardBlocked', 'standardComputerHours'];
  const view: BillingStatusView = {
    funding: null, balanceUsd: null, monthlyAmountCents: null, planUsage: usage,
    unifiedPlan: false, canChangeMonthlyCredits: false, creditPurchasesEnabled: false, creditAmounts: null,
    byokPriceCents: null, byokInterval: null, byokAnnualPriceCents: null, byokTier: null,
    canChangeByokPlan: false, canEndTrial: false, canRenewByokTrial: false, storeBilling: null,
    appStoreBilling: false, storeManaged: false, storeCancelRequired: false, byokTiers: [],
    byokFreeUntil: null, freePeriodEnded: false, trialCardBlocked: false, access: access,
    canManage: canManage, trialAvailable: trialAvailable, trialDays: trialDays, state: state, seats: seats,
    trialEndsAt: trialEndsAt, currentPeriodEndsAt: currentPeriodEndsAt, cancelAtPeriodEnd: cancelAtPeriodEnd,
    hasCustomer: hasCustomer, computerHoursLeft: null, standardComputerHours: false,
    computerHoursResetAt: null, usedUpKinds: [], referral: link,
  };
  const texts: string[] = ['funding', 'byokInterval', 'byokTier', 'storeBilling', 'byokFreeUntil'];
  const numbers: string[] = ['balanceUsd', 'monthlyAmountCents', 'byokPriceCents', 'byokAnnualPriceCents',
    'computerHoursLeft'];
  for (const key of flags) {
    const value = readOptionalBooleanValue(record, key);
    if (value === undefined) {
      return null;
    }
    if (key === 'unifiedPlan') view.unifiedPlan = value === true;
    if (key === 'canChangeMonthlyCredits') view.canChangeMonthlyCredits = value === true;
    if (key === 'canChangeByokPlan') view.canChangeByokPlan = value === true;
    if (key === 'canEndTrial') view.canEndTrial = value === true;
    if (key === 'canRenewByokTrial') view.canRenewByokTrial = value === true;
    if (key === 'appStoreBilling') view.appStoreBilling = value === true;
    if (key === 'storeManaged') view.storeManaged = value === true;
    if (key === 'storeCancelRequired') view.storeCancelRequired = value === true;
    if (key === 'freePeriodEnded') view.freePeriodEnded = value === true;
    if (key === 'trialCardBlocked') view.trialCardBlocked = value === true;
    if (key === 'standardComputerHours') view.standardComputerHours = value === true;
  }
  for (const key of texts) {
    const value = readOptionalText(record, key);
    if (value === undefined) {
      return null;
    }
    if (key === 'funding') view.funding = value;
    if (key === 'byokInterval') view.byokInterval = value;
    if (key === 'byokTier') view.byokTier = value;
    if (key === 'storeBilling') view.storeBilling = value;
    if (key === 'byokFreeUntil') view.byokFreeUntil = value;
  }
  for (const key of numbers) {
    const value = readOptionalNumberValue(record, key);
    if (value === undefined) {
      return null;
    }
    if (key === 'balanceUsd') view.balanceUsd = value;
    if (key === 'monthlyAmountCents') view.monthlyAmountCents = value;
    if (key === 'byokPriceCents') view.byokPriceCents = value;
    if (key === 'byokAnnualPriceCents') view.byokAnnualPriceCents = value;
    if (key === 'computerHoursLeft') view.computerHoursLeft = value;
  }
  const purchases = readOptionalBooleanValue(record, 'creditPurchasesEnabled');
  const resetAt = readOptionalText(record, 'computerHoursResetAt');
  const amounts = readNumberList(record['creditAmounts']);
  if (purchases === undefined || resetAt === undefined || amounts === undefined) {
    return null;
  }
  view.creditPurchasesEnabled = purchases === true;
  view.computerHoursResetAt = resetAt;
  view.creditAmounts = amounts;
  const lists: string[] = ['byokTiers', 'usedUpKinds'];
  for (const key of lists) {
    const raw = record[key];
    if (raw === undefined || raw === null) {
      continue;
    }
    if (!Array.isArray(raw)) {
      return null;
    }
    for (const entry of raw as Object[]) {
      if (key === 'byokTiers') {
        const row = tier(entry);
        if (row === null) {
          return null;
        }
        view.byokTiers.push(row);
      } else {
        const row = usedUpKind(entry);
        if (row === null) {
          return null;
        }
        view.usedUpKinds.push(row);
      }
    }
  }
  return view;
}

/** An optional list of finite numbers; undefined means a bad wire value. */
function readNumberList(value: Object | undefined): number[] | null | undefined {
  if (value === undefined || value === null) {
    return null;
  }
  if (!Array.isArray(value)) {
    return undefined;
  }
  const items: number[] = [];
  for (const entry of value as Object[]) {
    if (typeof entry !== 'number' || !Number.isFinite(entry as number)) {
      return undefined;
    }
    items.push(entry as number);
  }
  return items;
}

export function decodeComputerUsage(json: Object | null): ComputerUsageView | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const otherHours = readNumber(record, 'otherHours');
  const rawComputers = record['computers'];
  if (otherHours === null || otherHours < 0 || !Array.isArray(rawComputers)) {
    return null;
  }
  const view: ComputerUsageView = { computers: [], otherHours: otherHours };
  for (const entry of rawComputers as Object[]) {
    const row = asRecord(entry);
    if (row === null) {
      return null;
    }
    const id = readString(row, 'id');
    const scope = readString(row, 'scope');
    const botName = readOptionalText(row, 'botName');
    const hours = readNumber(row, 'hours');
    if (id === null || scope === null || botName === undefined || hours === null || hours < 0) {
      return null;
    }
    view.computers.push({ id: id, scope: scope, botName: botName, hours: hours });
  }
  return view;
}

function spendingLimit(record: Record<string, Object>): SpendingLimitView | null | undefined {
  const raw = record['limit'];
  if (raw === undefined || raw === null) {
    return null;
  }
  const limit = asRecord(raw);
  if (limit === null) {
    return undefined;
  }
  const amount = readNumber(limit, 'amount');
  const currency = readString(limit, 'currency');
  const period = readString(limit, 'period');
  if (amount === null || amount <= 0 || currency === null || period === null) {
    return undefined;
  }
  return { amount: amount, currency: currency, period: period };
}

export function decodeSpendingStatus(json: Object | null): SpendingStatusView | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const limit = spendingLimit(record);
  const spent = readNumber(record, 'spent');
  const shown = readBoolean(record, 'shown');
  if (limit === undefined || spent === null || spent < 0 || shown === null) {
    return null;
  }
  return { limit: limit, spent: spent, shown: shown };
}

export function decodeSpendingPayments(json: Object | null): SpendingPaymentView[] | null {
  if (json === null || !Array.isArray(json)) {
    return null;
  }
  const payments: SpendingPaymentView[] = [];
  for (const entry of json as Object[]) {
    const record = asRecord(entry);
    if (record === null) {
      return null;
    }
    const id = readString(record, 'id');
    const site = readString(record, 'site');
    const amount = readNumber(record, 'amount');
    const currency = readString(record, 'currency');
    const botName = readOptionalText(record, 'botName');
    const createdAt = readString(record, 'createdAt');
    if (id === null || site === null || amount === null || amount <= 0 || currency === null
      || botName === undefined || createdAt === null) {
      return null;
    }
    payments.push({
      id: id, site: site, amount: amount, currency: currency, botName: botName, createdAt: createdAt,
    });
  }
  return payments;
}

export function decodePaymentWallet(json: Object | null): PaymentWalletView | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const status = readString(record, 'status');
  if (status === 'disconnected') {
    return { status: status, userCode: '', verificationUrl: '' };
  }
  if (status === 'connected') {
    const connectedAt = readOptionalText(record, 'connectedAt');
    return connectedAt === undefined ? null : { status: status, userCode: '', verificationUrl: '' };
  }
  const userCode = readString(record, 'userCode');
  const verificationUrl = readString(record, 'verificationUrl');
  if (status !== 'connecting' || userCode === null || verificationUrl === null
    || !/^https:\/\//i.test(verificationUrl)) {
    return null;
  }
  return { status: status, userCode: userCode, verificationUrl: verificationUrl };
}

export function decodeTrustedLinkSites(json: Object | null): string[] | null {
  if (json === null || !Array.isArray(json)) {
    return null;
  }
  const sites: string[] = [];
  for (const entry of json as Object[]) {
    if (typeof entry !== 'string') {
      return null;
    }
    sites.push(entry as string);
  }
  return sites;
}

export function decodeAvatarGeneration(json: Object | null): AvatarGenerationView | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const available = readBoolean(record, 'available');
  const designer = readOptionalBooleanValue(record, 'canCreateDesigner');
  if (available === null || designer === undefined) {
    return null;
  }
  return { available: available, canCreateDesigner: designer !== false };
}
