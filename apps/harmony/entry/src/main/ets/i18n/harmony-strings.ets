// Harmony-only copy (design Q4/R10): strings with no existing catalog msgid, declared in one
// place. They render in English until the translation workflow extracts .ets sources; feature
// PRs never run intl:extract or edit messages.po. Everything else reuses the shared catalog.

/** The consent gate's blocked-dispatch reason (the contract's AI_CONSENT_REQUIRED constant; the
 * catalog has no entry for it yet, so it renders in English until the translation workflow). */
export const AI_CONSENT_REQUIRED = 'Review AI data sharing in Account settings before continuing.';

/** The T3 placeholder for a block this device cannot render (design §6.4; no catalog msgid yet). */
export const UNSUPPORTED_BLOCK = 'This content is not supported on this device yet.';
