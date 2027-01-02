// B10: the usage and billing figures Settings shows, ported from core (format-compact-count,
// format-time-until, billing/subscription, billing/spending), contracts (billing, usage) and
// i18n/billing. Pure functions over the decoded views; every piece of copy goes through t().
import { t } from '../../../i18n/i18n';
import type {
  BillingStatusView, BillingTierView, ComputerUsageView, PlanWindowView, UsageFigureView,
} from '../../../contract/decode-settings';

const COMPACT_UNITS: string[] = ['', 'K', 'M', 'B', 'T'];
const MODEL_CREDIT_AMOUNTS: number[] = [2000, 5000, 10000, 20000];
/** contracts DEFAULT_MONTHLY_CREDIT_AMOUNT: the smallest monthly plan. */
export const DEFAULT_MONTHLY_CREDIT_AMOUNT: number = MODEL_CREDIT_AMOUNTS[0];
/** contracts INVITED_TRIAL_WEEKS: what a friend gets before the plan's price begins. */
export const INVITED_TRIAL_WEEKS: number = 2;
const RETIRED_CREDIT_AMOUNTS: number[] = [1000, 3000, 50000];
const LIVE_STATES: string[] = ['trialing', 'active', 'past_due', 'unpaid', 'paused'];
const SPENDING_PERIODS: string[] = ['day', 'week', 'month', 'none'];
export const SPENDING_CURRENCIES: string[] = ['usd', 'eur', 'gbp', 'ils'];
/** The most a spending limit can be set to, in minor units (contracts MAX_SPENDING_LIMIT). */
const MAX_SPENDING_LIMIT = 100000000;
/** The payments table stores amounts as a 32-bit integer. */
const MAX_PAGE_AMOUNT = 2147483647;
const COMPUTER_SPECS: Map<string, number[]> = new Map([
  ['standard', [4, 8]], ['large', [8, 16]], ['xlarge', [16, 32]],
]);

/** A short count like "850", "12.4K", or "2.3M" (core formatCompactCount). */
export function formatCompactCount(value: number, locale: string): string {
  if (!Number.isFinite(value)) return '';
  const negative = value < 0;
  let scaled = Math.abs(value);
  let unit = 0;
  while (unit < COMPACT_UNITS.length - 1 && scaled >= 1000) {
    scaled /= 1000;
    unit += 1;
  }
  if (unit === 0) {
    const whole = Math.round(value);
    return locale ? new Intl.NumberFormat(locale).format(whole) : String(whole);
  }
  let rounded = Math.round(scaled * 10) / 10;
  if (rounded >= 1000 && unit < COMPACT_UNITS.length - 1) {
    rounded = Math.round((rounded / 1000) * 10) / 10;
    unit += 1;
  }
  const signed = negative ? -rounded : rounded;
  const amount = new Intl.NumberFormat(locale, { maximumFractionDigits: 1, useGrouping: false }).format(signed);
  return `${amount}${COMPACT_UNITS[unit] ?? 'T'}`;
}

/** Credits per dollar of allowance value (contracts CREDITS_PER_DOLLAR). */
export function usdToCredits(usd: number): number {
  return Math.max(0, Math.round(usd * 100));
}

/** Remaining percentage of one allowance window, clamped to 0..100. */
export function planWindowRemainingPercent(window: PlanWindowView): number {
  return Math.min(100, Math.max(0, 100 - window.usedPercent));
}

/** The hosted-model credit balance; null for a member who only runs on their own keys. */
export function modelCreditsUsd(status: BillingStatusView | null): number | null {
  if (status === null) return null;
  const balance = status.balanceUsd ?? 0;
  return status.funding === 'credits' || balance > 0 ? balance : null;
}

export interface TimeUntilView {
  value: number;
  unit: string;
}

/** Wait until a future `iso` in one unit; null when unknown or past (core futureTimeUntilParts). */
export function futureTimeUntilParts(iso: string | null, now: number): TimeUntilView | null {
  const at = iso ? Date.parse(iso) : Number.NaN;
  if (!Number.isFinite(at) || at <= now) return null;
  const minutes = Math.max(1, Math.ceil((at - now) / 60000));
  if (minutes < 60) return { value: minutes, unit: 'minute' };
  const hours = Math.floor(minutes / 60);
  if (hours < 24) return { value: hours, unit: 'hour' };
  return { value: Math.floor(hours / 24), unit: 'day' };
}

/** A single-unit wait until a future reset ("6 days", "12 hours"); empty once past. */
export function formatResetWait(iso: string | null, now: number): string {
  const wait = futureTimeUntilParts(iso, now);
  if (wait === null) return '';
  if (wait.unit === 'day') return t('{0, plural, one {# day} other {# days}}', { '0': wait.value });
  if (wait.unit === 'hour') return t('{0, plural, one {# hour} other {# hours}}', { '0': wait.value });
  return t('{0, plural, one {# minute} other {# minutes}}', { '0': wait.value });
}

/** A figure of a usage row: a `+` marks one some of the calls did not report. */
export function usageTokensText(figure: UsageFigureView, locale: string): string {
  if (figure.totalTokens === null) return '—';
  const partial = figure.partial.includes('totalTokens') ? '+' : '';
  return `${formatCompactCount(figure.totalTokens, locale)}${partial}`;
}

/** The cost of a usage row in US dollars; empty when no counted call reported one. */
export function usageCostText(figure: UsageFigureView, locale: string): string {
  if (figure.costUsd === null) return '';
  const usd = new Intl.NumberFormat(locale, { style: 'currency', currency: 'USD' });
  if (figure.partial.includes('costUsd')) return `${usd.format(figure.costUsd)}+`;
  return figure.costUsd > 0 && figure.costUsd < 0.01 ? `<${usd.format(0.01)}` : usd.format(figure.costUsd);
}

/** The amounts no longer offered that existing purchases may still carry. */
export function isHeldCreditAmount(value: number): boolean {
  return MODEL_CREDIT_AMOUNTS.includes(value) || RETIRED_CREDIT_AMOUNTS.includes(value);
}

/** The credit amounts to offer, as the server allows them. */
export function offeredCreditAmounts(status: BillingStatusView | null): number[] {
  return status?.creditAmounts ?? MODEL_CREDIT_AMOUNTS;
}

export function isCancelledTrial(status: BillingStatusView): boolean {
  return status.state === 'trialing' && status.cancelAtPeriodEnd;
}

export function paymentOverdue(status: BillingStatusView): boolean {
  return !status.access && status.hasCustomer
    && (status.state === 'past_due' || status.state === 'unpaid' || status.state === 'paused');
}

export function subscriptionLive(state: string): boolean {
  return LIVE_STATES.includes(state);
}

/** What an own-key subscriber pays each interval, at the price they subscribed at. */
export function ownKeySubscriptionCents(status: BillingStatusView): number | null {
  if (status.storeManaged) return null;
  if (status.funding !== 'byok' || status.byokPriceCents === null || status.byokFreeUntil !== null) return null;
  return !status.monthlyAmountCents && subscriptionLive(status.state) ? status.byokPriceCents : null;
}

/** What a tier costs every interval; null when it is not offered at that interval. */
export function tierPriceCents(offer: BillingTierView, interval: string): number | null {
  return interval === 'year' ? offer.annualPriceCents : offer.monthlyPriceCents;
}

/** The offered tier the organization is on, Standard when it has none. */
export function subscribedTier(status: BillingStatusView): BillingTierView | undefined {
  const tier = status.byokTier === 'max' || status.byokTier === 'pro' || status.byokTier === 'ultra'
    ? status.byokTier : 'standard';
  return status.byokTiers.find((offer: BillingTierView): boolean => offer.tier === tier);
}

function canChangeOwnKeyPlan(status: BillingStatusView): boolean {
  return status.canManage && !status.storeManaged && status.funding === 'byok'
    && status.byokFreeUntil === null && !status.monthlyAmountCents;
}

/** The percent a yearly own-key price saves over twelve months at the monthly price. */
export function byokYearlySavingsPercent(monthlyCents: number, annualCents: number): number {
  return Math.round((1 - annualCents / (monthlyCents * 12)) * 100);
}

export function byokYearlySwitchSavings(status: BillingStatusView): number | null {
  if (!canChangeOwnKeyPlan(status) || status.byokInterval === 'year' || status.cancelAtPeriodEnd
    || (status.state !== 'active' && status.state !== 'trialing') || status.byokPriceCents === null
    || status.byokAnnualPriceCents === null) {
    return null;
  }
  const savings = byokYearlySavingsPercent(status.byokPriceCents, status.byokAnnualPriceCents);
  return savings > 0 ? savings : null;
}

export function byokTierChangeOffered(status: BillingStatusView): boolean {
  return canChangeOwnKeyPlan(status) && !status.cancelAtPeriodEnd
    && (status.state === 'active' || status.state === 'trialing') && status.byokPriceCents !== null
    && status.byokTiers.length > 1;
}

/** Whether an owner can keep a cancelled own-key trial by picking the plan it continues on. */
export function byokTrialRenewalOffered(status: BillingStatusView): boolean {
  return canChangeOwnKeyPlan(status) && isCancelledTrial(status) && status.byokPriceCents !== null
    && status.byokTiers.length > 0;
}

/** The plan the organization pays with, once it has access. */
export function currentPlan(status: BillingStatusView): string | null {
  if (!status.access) return null;
  return status.funding === 'byok' ? 'byok' : status.funding === 'credits' ? 'credits' : null;
}

/** The plan it is on, as shown when changing plans; a free period is no plan yet. */
export function subscribedPlan(status: BillingStatusView): string | null {
  if (status.byokFreeUntil !== null) return null;
  const plan = currentPlan(status);
  if (plan === 'credits') {
    return status.monthlyAmountCents && subscriptionLive(status.state) ? plan : null;
  }
  return plan;
}

/** A plan that runs out on its own: a trial, a free period, or a canceled renewal. */
export function planEndsAt(status: BillingStatusView): string | null {
  if (status.byokFreeUntil !== null) return status.byokFreeUntil;
  if (status.state === 'trialing') return status.trialEndsAt;
  return status.cancelAtPeriodEnd ? status.currentPeriodEndsAt : null;
}

/** What the own-key plan's button does: a first trial, a paid checkout, or no payment at all. */
export function ownKeyOffer(status: BillingStatusView): string {
  if (status.byokPriceCents === null) return 'free';
  return status.trialAvailable && status.byokFreeUntil === null ? 'trial' : 'subscribe';
}

/** Whether a checkout changed the plan (a canceled checkout returns the same status). */
export function purchaseCompleted(before: BillingStatusView, after: BillingStatusView): boolean {
  if (!after.access) return false;
  return !before.access || after.state !== before.state || after.funding !== before.funding
    || after.monthlyAmountCents !== before.monthlyAmountCents || after.byokFreeUntil !== before.byokFreeUntil;
}

/** Why a reply had no computer time left, as the thread's error names it. */
export function computerHoursOut(status: BillingStatusView): string {
  if (status.state === 'trialing') return status.cancelAtPeriodEnd ? 'cancelled_trial' : 'trial';
  if (status.usedUpKinds.some((entry): boolean => entry.kind === 'computer')) return 'plan';
  const exhausted = creditsExhausted(status);
  if (exhausted === 'plan') return 'credits_plan';
  if (exhausted === 'credits') return 'credits';
  return 'plan';
}

/** Whether regular credits or the monthly included allowance have run out. */
export function creditsExhausted(status: BillingStatusView): string | null {
  const usage = status.planUsage;
  if (usage !== null) {
    const extraCredits = usage.extraCredits ?? 0;
    const extraUsd = usage.extraUsd ?? 0;
    return usage.usedPercent >= 100 && extraCredits <= 0 && extraUsd <= 0 ? 'plan' : null;
  }
  const balance = modelCreditsUsd(status);
  return balance !== null && balance <= 0 ? 'credits' : null;
}

/** "Dec 2, 2026" from an ISO date. */
export function formatBillingDate(iso: string, locale: string): string {
  const options: Intl.DateTimeFormatOptions = { year: 'numeric', month: 'short', day: 'numeric' };
  return new Intl.DateTimeFormat(locale, options).format(new Date(iso));
}

/** An amount in minor units as money, such as "$12.50"; a whole price drops its cents. */
export function formatMinorAmount(amount: number, currency: string, locale: string,
  wholeWithoutCents: boolean = false): string {
  try {
    const code = currency.toUpperCase();
    const formatter = new Intl.NumberFormat(locale, { style: 'currency', currency: code });
    const digits = formatter.resolvedOptions().maximumFractionDigits ?? 2;
    const value = amount / 10 ** digits;
    if (!wholeWithoutCents || !Number.isInteger(value)) return formatter.format(value);
    const whole: Intl.NumberFormatOptions = {
      style: 'currency', currency: code, minimumFractionDigits: 0,
    };
    return new Intl.NumberFormat(locale, whole).format(value);
  } catch (err) {
    // A currency this runtime cannot format still reads as an amount.
    return `${(amount / 100).toFixed(2)} ${currency.toUpperCase()}`;
  }
}

export function formatBillingAmount(cents: number, locale: string): string {
  return formatMinorAmount(cents, 'usd', locale, true);
}

/** "12.5K credits", with the locale's grouping. */
export function formatCredits(credits: number, locale: string): string {
  return t('{0, plural, one {# credit} other {# credits}}', {
    '0': new Intl.NumberFormat(locale).format(Math.round(credits)),
  });
}

/** "2.5× usage" beside a monthly plan, against the smallest one; none for the smallest. */
export function planUsageLabel(cents: number, locale: string): string {
  const multiple = cents / MODEL_CREDIT_AMOUNTS[0];
  if (multiple <= 1) return '';
  return t('{multiple}× usage', {
    'multiple': new Intl.NumberFormat(locale).format(multiple),
  });
}

export function spendingPeriodLabel(period: string): string {
  if (period === 'day') return t('Daily');
  if (period === 'week') return t('Weekly');
  if (period === 'month') return t('Monthly');
  return t('No reset');
}

export function isSpendingPeriod(period: string): boolean {
  return SPENDING_PERIODS.includes(period);
}

export function isSpendingCurrency(currency: string): boolean {
  return SPENDING_CURRENCIES.includes(currency);
}

/** The limit as one line, such as "$200.00 a month". */
export function spendingLimitSummary(locale: string, amount: number, currency: string, period: string): string {
  const values: Record<string, string | number> = { 'amount': formatMinorAmount(amount, currency, locale) };
  if (period === 'day') return t('{amount} a day', values);
  if (period === 'week') return t('{amount} a week', values);
  if (period === 'month') return t('{amount} a month', values);
  return t('{amount} in total', values);
}

/** What counts against the limit now, such as "$23.40 spent this month". */
export function spendingSpentSummary(locale: string, spent: number, currency: string, period: string): string {
  const values: Record<string, string | number> = { 'amount': formatMinorAmount(spent, currency, locale) };
  if (period === 'day') return t('{amount} spent today', values);
  if (period === 'week') return t('{amount} spent this week', values);
  if (period === 'month') return t('{amount} spent this month', values);
  return t('{amount} spent', values);
}

// Whole units grouped in threes by one separator, then an optional two-digit decimal part after
// the other separator; or plain digits with an optional decimal part (core spending.ts).
const GROUPED = /^(\d{1,3}(?:([.,\s])\d{3})(?:\2\d{3})*)(?:([.,])(\d{1,2}))?$/;
const PLAIN = /^(?=[.,]?\d)(\d*)(?:[.,](\d{1,2}))?$/;

function minorUnits(number: string): number | null {
  const text = number.replace(/[\u00a0\u202f]/g, ' ').replace(/[.,]$/, '');
  const grouped = GROUPED.exec(text);
  const plain = grouped === null ? PLAIN.exec(text) : null;
  if (grouped !== null && grouped[3] === grouped[2]) return null;
  const whole = grouped !== null ? (grouped[1] ?? '').replace(/[.,\s]/g, '') : plain?.[1];
  const fraction = grouped !== null ? grouped[4] : plain?.[2];
  if (whole === undefined) return null;
  const cents = (fraction ?? '').padEnd(2, '0');
  const amount = Number(whole) * 100 + Number(cents);
  return Number.isSafeInteger(amount) && amount <= MAX_PAGE_AMOUNT ? amount : null;
}

/** A typed limit amount ("200", "1,000", "12,50", ".99") in minor units; null for anything else. */
export function parseLimitInput(text: string): number | null {
  const trimmed = text.trim();
  // Allow "5." while editing, but not a second separator around a fraction like ".99.".
  if (/^[.,]/.test(trimmed) && /[.,]$/.test(trimmed)) return null;
  const amount = minorUnits(trimmed);
  return amount && amount <= MAX_SPENDING_LIMIT ? amount : null;
}

/** What a kind of spend is called on screen. */
export function billingKindLabel(kind: string): string {
  if (kind === 'model') return t('Chat');
  if (kind === 'paid_service') return t('Paid services');
  if (kind === 'speech') return t('Voice');
  if (kind === 'image') return t('Images');
  if (kind === 'video') return t('Video');
  if (kind === 'computer') return t('Computers');
  if (kind === 'meeting') return t('Meeting bots');
  if (kind === 'telephony') return t('Phone calls');
  return t('Web search');
}

export interface UsedUpNoticeView {
  kind: string;
  label: string;
  text: string;
}

/** One notice per kind whose included limit is used up this period. */
export function usedUpKindNotices(status: BillingStatusView, locale: string, canAddCredits: boolean): UsedUpNoticeView[] {
  const notices: UsedUpNoticeView[] = [];
  for (const usedUp of status.usedUpKinds) {
    const values: Record<string, string | number> = { 'date': formatBillingDate(usedUp.resetsAt, locale) };
    notices.push({
      kind: usedUp.kind,
      label: billingKindLabel(usedUp.kind),
      text: canAddCredits
        ? t('This plan\'s included usage is used up until {date}. Added credits still pay for it.', values)
        : t('This plan\'s included usage is used up until {date}.', values),
    });
  }
  return notices;
}

/** What a tier's computer allowance gives: its size and hours a month. */
export function tierComputerDescription(offer: BillingTierView, locale: string): string {
  const specs = COMPUTER_SPECS.get(offer.computerSize) ?? [0, 0];
  const values: Record<string, string | number> = {
    'vcpus': specs[0], 'memoryGb': specs[1], 'hours': offer.computerHours,
  };
  if (offer.computerSizeChoice) {
    return t('Up to {vcpus} vCPU and {memoryGb} GB, {hours} Standard computer hours a month', values);
  }
  return t('{vcpus} vCPU, {memoryGb} GB, {hours} computer hours a month', values);
}

export interface ComputerUsageRowView {
  id: string;
  label: string;
  hours: string;
}

export interface ComputerUsageDetailsView {
  rows: ComputerUsageRowView[];
  message: string;
}

/** Hours by computer for the Billing page; `failed` when the read did not answer. */
export function computerUsageDetails(usage: ComputerUsageView | null, locale: string,
  failed: boolean): ComputerUsageDetailsView {
  if (failed) return { rows: [], message: t('Could not load computer hours') };
  if (usage === null) return { rows: [], message: t('Loading…') };
  const options: Intl.NumberFormatOptions = {
    style: 'unit', unit: 'hour', maximumFractionDigits: 1,
  };
  const hours = new Intl.NumberFormat(locale, options);
  const rows: ComputerUsageRowView[] = usage.computers.map((computer): ComputerUsageRowView => ({
    id: computer.id,
    label: computer.scope === 'team' ? t('Team Computer') : computer.botName ?? t('Private Computer'),
    hours: hours.format(computer.hours),
  }));
  if (usage.otherHours > 0) {
    rows.push({ id: 'other', label: t('Other computers'), hours: hours.format(usage.otherHours) });
  }
  return {
    rows: rows,
    message: rows.length > 0 ? '' : t('No computer hours used yet'),
  };
}
