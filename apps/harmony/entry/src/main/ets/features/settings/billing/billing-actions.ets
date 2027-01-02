// B10: the billing reads and writes the Billing, Paywall and Wallet pages make (contracts
// billingRpc). Every answer is decoded like contract/decode-settings; a refusal propagates.
// Checkout and portal pages are the provider's own: the page gets a URL to open in the browser.
import { rpc } from '../../../net/rpc';
import { RpcError } from '../../../net/errors';
import {
  decodeBillingStatus,
  decodeComputerUsage,
  decodePaymentWallet,
} from '../../../contract/decode-settings';
import type {
  BillingStatusView, ComputerUsageView, PaymentWalletView,
} from '../../../contract/decode-settings';
import { asRecord, readString } from '../../../contract/decode';

const EMPTY: Record<string, Object> = {};

function failed(): RpcError {
  return new RpcError('Unexpected response from the server');
}

async function statusOf(proc: string, input: Record<string, Object>): Promise<BillingStatusView> {
  const status: BillingStatusView | null = decodeBillingStatus(await rpc(proc, input));
  if (status === null) {
    throw failed();
  }
  return status;
}

async function urlOf(proc: string, input: Record<string, Object>): Promise<string> {
  const record: Record<string, Object> | null = asRecord(await rpc(proc, input));
  const url: string | null = record === null ? null : readString(record, 'url');
  if (url === null) {
    throw failed();
  }
  return url;
}

async function walletOf(proc: string): Promise<PaymentWalletView> {
  const wallet: PaymentWalletView | null = decodePaymentWallet(await rpc(proc, EMPTY));
  if (wallet === null) {
    throw failed();
  }
  return wallet;
}

export function billingStatus(): Promise<BillingStatusView> {
  return statusOf('billing/status', EMPTY);
}

/** Reads the plan again, as after a checkout page; also answers the plan writes below. */
export function billingRefresh(): Promise<BillingStatusView> {
  return statusOf('billing/refresh', EMPTY);
}

export async function computerUsage(): Promise<ComputerUsageView> {
  const usage: ComputerUsageView | null = decodeComputerUsage(await rpc('billing/computerUsage', EMPTY));
  if (usage === null) {
    throw failed();
  }
  return usage;
}

export function endTrial(): Promise<BillingStatusView> {
  return statusOf('billing/endTrial', EMPTY);
}

export function switchToYearly(): Promise<BillingStatusView> {
  return statusOf('billing/switchToYearly', EMPTY);
}

export function changeTier(tier: string): Promise<BillingStatusView> {
  const input: Record<string, Object> = { 'tier': tier };
  return statusOf('billing/changeTier', input);
}

export function renewTrial(tier: string, interval: string): Promise<BillingStatusView> {
  const input: Record<string, Object> = { 'tier': tier, 'interval': interval };
  return statusOf('billing/renewTrial', input);
}

/** Moves the monthly credits plan to another amount; the page reads the plan again after. */
export async function setMonthlyCredits(amountCents: number): Promise<void> {
  const input: Record<string, Object> = { 'amountCents': amountCents };
  const answer: Record<string, Object> | null = asRecord(await rpc('billing/setMonthlyCredits', input));
  if (answer === null || answer['ok'] !== true) {
    throw failed();
  }
}

export function purchaseCreditsUrl(amountCents: number): Promise<string> {
  const input: Record<string, Object> = { 'amountCents': amountCents, 'monthly': false, 'client': 'mobile' };
  return urlOf('billing/purchaseCredits', input);
}

/** The provider's checkout for the own-key plan at one interval. */
export function checkoutUrl(interval: string): Promise<string> {
  const input: Record<string, Object> = { 'client': 'mobile', 'interval': interval };
  return urlOf('billing/checkout', input);
}

export function portalUrl(): Promise<string> {
  const input: Record<string, Object> = { 'client': 'mobile' };
  return urlOf('billing/portal', input);
}

/** Moves the account to the own-key plan, or to its credits; a URL means the browser finishes it. */
export async function selectFunding(funding: string, interval: string): Promise<string | null> {
  const input: Record<string, Object> = { 'funding': funding, 'client': 'mobile', 'interval': interval };
  const answer: Record<string, Object> | null = asRecord(await rpc('billing/selectFunding', input));
  if (answer === null || answer['ok'] !== true) {
    throw failed();
  }
  return readString(answer, 'url');
}

export function walletStatus(): Promise<PaymentWalletView> {
  return walletOf('paymentWallet/status');
}

export function walletConnect(): Promise<PaymentWalletView> {
  return walletOf('paymentWallet/connect');
}

export function walletDisconnect(): Promise<PaymentWalletView> {
  return walletOf('paymentWallet/disconnect');
}
