// Harmony-only copy (design Q4/R10): strings with no existing catalog msgid, declared in one
// place. They render in English until the translation workflow extracts .ets sources; feature
// PRs never run intl:extract or edit messages.po. Everything else reuses the shared catalog.

/** The consent gate's blocked-dispatch reason (the contract's AI_CONSENT_REQUIRED constant; the
 * catalog has no entry for it yet, so it renders in English until the translation workflow). */
export const AI_CONSENT_REQUIRED = 'Review AI data sharing in Account settings before continuing.';

/** The one-line per-use summary shown when asking (mobile consentSummary's msgids; the current
 * catalog carries the full-disclosure variants, not these one-liners, so they live here until
 * the translation workflow extracts them). */
export function consentSummary(use: string): string {
  if (use === 'model') {
    return 'Messages, files, bot instructions, memories and connected-app content are sent to run your bots.';
  }
  if (use === 'memory') {
    return 'Conversations, names and searches are sent to store and recall context.';
  }
  if (use === 'voice') {
    return 'Your recordings and the text you play are sent for transcription and speech.';
  }
  return '';
}

/** The disclosure prompt title (mobile promptAiConsent's msgid, not yet in the catalog). */
export function consentTitle(name: string): string {
  return `Send data to ${name}?`;
}

/** The T3 placeholder for a block this device cannot render (design §6.4; no catalog msgid yet). */
export const UNSUPPORTED_BLOCK = 'This content is not supported on this device yet.';

/** The inbox + menu's market entry (the action beats the destination's name). No catalog msgid. */
export const GET_A_BOT = 'Get a bot';

// The bot market's copy (M14, the i18n ruling): the msgids the shared catalog does not carry.
// They render in English until the translation workflow extracts them; the market strings the
// catalog DOES have (Personal, Added, Open, Paused, Retry, Adds, Back) stay t() calls in the
// pages. `contract/i18n-market-strings.test.ts` keeps these two sets apart.
/** The market's title on the list and detail pages. */
export const MARKET_BOT = 'Bot market';
/** The detail page's install button for a bot the account has not added yet. */
export const ADD_BOT = 'Add bot';
/** The three category names without a catalog msgid; Personal already has one. */
export const MARKET_CATEGORY_ENGINEERING = 'Engineering';
export const MARKET_CATEGORY_SALES = 'Sales';
export const MARKET_CATEGORY_OPERATIONS = 'Operations';
/** The empty catalog's one-liner. */
export const MARKET_EMPTY_CATALOG = 'No bots on the market yet.';
/** The catalog read's failure copy when the server sent nothing of its own. */
export const MARKET_COULD_NOT_LOAD = 'Could not load the market';
/** The listing read's failure copy when the server sent nothing of its own. */
export const MARKET_COULD_NOT_LOAD_BOT = 'Could not load the bot';
/** The install write's failure copy when the server sent nothing of its own. */
export const MARKET_COULD_NOT_ADD = 'Could not add the bot';
/** The detail page's newer-version banner. */
export const MARKET_NEWER_VERSION_NOTICE = 'A newer version of this bot is available.';
/** The detail page's outcomes heading. */
export const MARKET_WHAT_YOU_GET = 'What you get';
/** The sample card's demo-data note. */
export const MARKET_DEMO_DATA_NOTE = 'Demo data, not your real content.';
/** The 412 listing_changed refusal's page copy. */
export const MARKET_BOT_UPDATED_NOTICE = 'This bot was just updated. Check it again.';
