// Custom model headers: validation mirrors contracts/model-headers.ts. Null rows mean untouched,
// which omits `headers` so the server retains the saved secret values.
import { hideKnownKey } from './secret-mask';

export interface ModelHeaderRow {
  name: string;
  value: string;
}

const RESERVED: string[] = ['authorization', 'proxy-authorization', 'cookie', 'host',
  'content-length', 'content-type', 'transfer-encoding', 'connection', 'keep-alive', 'upgrade',
  'te', 'trailer', 'expect'];
const HEADER_NAME = /^[\t ]*[!#$%&'*+.^_`|~0-9A-Za-z-]+[\t ]*$/;
const HEADER_VALUE = /^[\x20-\x7e]*$/;

export function allowedModelHeaderName(name: string): boolean {
  const lower = name.trim().toLowerCase();
  return !RESERVED.includes(lower) && !lower.startsWith('proxy-') && !lower.startsWith('sec-');
}

export function validHeaderRows(rows: ModelHeaderRow[]): boolean {
  if (rows.length > 8) return false;
  const names: string[] = [];
  for (const row of rows) {
    const name = row.name.trim();
    if (!name || name.length > 256 || !HEADER_NAME.test(row.name) || !allowedModelHeaderName(name)
      || !row.value || row.value.length > 1024 || !HEADER_VALUE.test(row.value)) return false;
    const folded = name.toLowerCase();
    if (names.includes(folded)) return false;
    names.push(folded);
  }
  return true;
}

/** Null is the omitted-input sentinel; a non-null invalid editor state is refused. */
export function modelHeadersInput(rows: ModelHeaderRow[] | null): Record<string, string> | null {
  if (rows === null) return null;
  if (!validHeaderRows(rows)) throw new Error('Invalid custom headers');
  const result: Record<string, string> = {};
  for (const row of rows) result[row.name.trim()] = row.value;
  return result;
}

export function visibleHeaderRows(edited: ModelHeaderRow[] | null, savedNames: string[],
  endpointMatches: boolean): ModelHeaderRow[] {
  if (edited !== null) return edited;
  return endpointMatches ? savedNames.map((name: string): ModelHeaderRow => ({ name: name, value: '' })) : [];
}

export function savedHeaderPlaceholder(row: ModelHeaderRow, savedNames: string[],
  endpointMatches: boolean): boolean {
  return endpointMatches && savedNames.includes(row.name) && row.value === '';
}

/** Errors may echo any submitted secret. Short header values use the safe fallback, as the server does. */
export function sanitizeConnectionError(text: string, fallback: string, apiKey: string,
  rows: ModelHeaderRow[] | null): string {
  let result = hideKnownKey(text, apiKey);
  for (const row of rows ?? []) {
    const value = row.value.trim();
    if (!value) continue;
    if (value.length < 8 && text.includes(value)) return fallback;
    result = hideKnownKey(result, value);
  }
  return result;
}
