// B10: the app languages (contracts AppLocaleSchema, core ui-locale.ts). Each language is named
// in itself — product data, not copy, so no t() — and a device or saved language that is not
// shipped reads English. The layout direction follows the app language, never the device's.
/** The app languages, in the order every app lists them (contracts AppLocaleSchema.options). */
export const APP_LOCALES: string[] = [
  'en', 'de', 'ko', 'tr', 'hi', 'pt-BR', 'zh-CN', 'zh-TW', 'es', 'ru', 'fr', 'ar', 'he', 'id', 'it', 'nl', 'ja',
  'pl', 'th', 'uk', 'vi',
];

/** core APP_LOCALE_LABELS. Built by key assignment: ArkTS rejects Record literals with entries. */
const LABELS: Record<string, string> = {};
LABELS['en'] = 'English';
LABELS['de'] = 'Deutsch';
LABELS['ko'] = '한국어';
LABELS['tr'] = 'Türkçe';
LABELS['hi'] = 'हिन्दी';
LABELS['pt-BR'] = 'Português (Brasil)';
LABELS['zh-CN'] = '简体中文';
LABELS['zh-TW'] = '繁體中文';
LABELS['es'] = 'Español';
LABELS['ru'] = 'Русский';
LABELS['fr'] = 'Français';
LABELS['ar'] = 'العربية';
LABELS['he'] = 'עברית';
LABELS['id'] = 'Bahasa Indonesia';
LABELS['it'] = 'Italiano';
LABELS['nl'] = 'Nederlands';
LABELS['ja'] = '日本語';
LABELS['pl'] = 'Polski';
LABELS['th'] = 'ไทย';
LABELS['uk'] = 'Українська';
LABELS['vi'] = 'Tiếng Việt';

export function appLocaleLabel(locale: string): string {
  return LABELS[locale] ?? locale;
}

function uiLocaleCandidate(raw: string | null | undefined): string {
  if (!raw) {
    return 'en';
  }
  const normalized: string = raw.trim().toLowerCase().replace(/_/g, '-');
  if (normalized === 'pt' || normalized.startsWith('pt-')) {
    return 'pt-BR';
  }
  if (normalized === 'es' || normalized.startsWith('es-')) {
    return 'es';
  }
  // `iw` (Hebrew) and `in` (Indonesian) are legacy ISO 639 codes some systems still report.
  if (normalized === 'iw' || normalized.startsWith('iw-')) {
    return 'he';
  }
  if (normalized === 'in' || normalized.startsWith('in-')) {
    return 'id';
  }
  // Explicit script takes precedence over region (for example zh-Hans-TW).
  const parts: string[] = normalized.split('-');
  const scriptOrRegion: string = parts.length > 1 ? parts[1] : '';
  if (parts[0] === 'zh' && (scriptOrRegion === 'hant' || scriptOrRegion === 'tw' || scriptOrRegion === 'hk'
    || scriptOrRegion === 'mo')) {
    return 'zh-TW';
  }
  if (parts[0] === 'zh') {
    return 'zh-CN';
  }
  return parts.length > 0 ? parts[0] : '';
}

/** Match a BCP-47 tag (de-DE, pt, es-419, zh_Hans_CN) to a supported UI locale, else English. */
export function matchUiLocale(raw: string | null | undefined, supported: string[]): string {
  const candidate: string = uiLocaleCandidate(raw);
  return supported.includes(candidate) ? candidate : 'en';
}

/** A device or saved language as one of the app languages; anything else reads English. */
export function normalizeUiLocale(raw: string | null | undefined): string {
  return matchUiLocale(raw, APP_LOCALES);
}

/** Saved choice, else the device language, else English (mobile resolveUiLocale). */
export function resolveUiLocale(stored: string | null, deviceLanguage: string | null): string {
  if (stored) {
    return normalizeUiLocale(stored);
  }
  if (deviceLanguage) {
    return normalizeUiLocale(deviceLanguage);
  }
  return 'en';
}

/** Arabic and Hebrew read right to left. */
export function isRtlLocale(locale: string): boolean {
  return locale === 'ar' || locale === 'he';
}

/** system, or one of the app languages. */
export function isLocalePreference(value: string): boolean {
  return value === 'system' || APP_LOCALES.includes(value);
}

/** Repairs a language write overtaken by a local choice while the request was in flight (core). */
export async function reportUiLocale(current: () => string, write: (locale: string) => Promise<void>): Promise<void> {
  let locale: string = current();
  await write(locale);
  while (current() !== locale) {
    locale = current();
    await write(locale);
  }
}
