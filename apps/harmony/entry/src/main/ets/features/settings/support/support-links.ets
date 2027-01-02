// B10: the support links of the Settings hub. The same values as the client-build contract, which
// a HAP cannot import; a contract test keeps them equal.
import { currentApiBase } from '../../../net/server-store';
import { defaultApiBase } from '../../../net/endpoint';
export const CHANGELOG_URL = 'https://rakazo.com/changelog/';
export const FEEDBACK_ISSUE_URL = 'https://github.com/elie222/rakazo/issues/new';
export const SUPPORT_EMAIL = 'support@rakazo.com';
export const SELF_HOST_URL = 'https://rakazo.com/docs/self-host';
/** Redirects on the website, so the payment pages can change without an app release. */
export const SUPPORTER_URL = 'https://rakazo.com/supporter';
export const PRIORITY_SUPPORT_URL = 'https://rakazo.com/priority-support';
/** Store builds have no listing of their own: a fork or dev build shows no rate row. */
export const OFFICIAL_BUNDLE_ID = 'com.botone.app';
/** Store builds sell nothing: no paywall, plan, checkout, wallet or referral is offered in the app. */
export const IN_APP_PAYMENTS = false;

/** Whether a checkout, portal or top-up page opens in the browser (mobile useWebCheckout). */
export function webCheckout(): boolean {
  return IN_APP_PAYMENTS;
}

/** A server the person configured themself, as opposed to the product's own default. */
export function selfHosted(): boolean {
  return currentApiBase() !== defaultApiBase();
}
