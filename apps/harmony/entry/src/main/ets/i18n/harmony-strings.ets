// Harmony-only copy (design Q4/R10): strings with no existing catalog msgid, declared in one
// place. Everything else reuses the shared catalog. The plain constants render in English until
// the translation workflow extracts .ets sources; feature PRs never run intl:extract or edit
// messages.po. The functions carry the shipped locales themselves and take the locale from the
// caller, so this module stays import-free for the contract tests.

/** The consent gate's blocked-dispatch reason (the contract's AI_CONSENT_REQUIRED constant; the
 * catalog has no entry for it yet, so it renders in English until the translation workflow). */
export const AI_CONSENT_REQUIRED = 'Review AI data sharing in Account settings before continuing.';

/** Harmony-only copy in the app's language: en is the source, the rest are the shipped catalogs'. */
function localized(text: Record<string, string>, locale: string): string {
  return text[locale] ?? text['en'];
}

/** The T3 placeholder for a block this device cannot render (design §6.4; no catalog msgid). */
export function unsupportedBlockText(locale: string): string {
  return localized({
    'en': 'This content is not supported on this device yet.',
    'zh-CN': '暂不支持显示此内容',
    'zh-TW': '暂不支援顯示此內容',
  }, locale);
}

/** Under a question this device cannot answer (a secret, login or code card): where to answer it. */
export function answerElsewhereHint(locale: string): string {
  return localized({
    'en': 'Answer this in the web app.',
    'zh-CN': '请在网页版中回答。',
    'zh-TW': '請在網頁版中回答。',
  }, locale);
}

/** The inbox + menu's market entry (the action beats the destination's name). No catalog msgid. */
export const GET_A_BOT = 'Get a bot';
