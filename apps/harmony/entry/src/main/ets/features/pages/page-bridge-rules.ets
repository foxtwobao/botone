// B14 page postMessage parsing and trust boundaries. Contract tests diff these against @rakazo/core.

import type { PageSectionAnchorView, PageSelectionView } from './page-review-rules';
import { exactKeys, pageListRequest } from './page-lists';

export const PAGE_PREVIEW_SCHEME = 'botone-artifact://preview/';

const PAGE_STATE_RESERVED_KEY = /^(?:__proto__|constructor|prototype)$/;
const PAGE_ROUTINE_KEY = /^[a-zA-Z0-9_-]{1,128}$/;
const PAGE_ASK_MAX_LENGTH = 2000;
const PAGE_SOURCE_ID_MAX_LENGTH = 64;
const PAGE_COPY_MAX_LENGTH = 20000;
const PAGE_STATE_MAX_KEYS = 100;
const PAGE_STATE_MAX_BYTES = 64 * 1024;
const PAGE_STATE_MAX_DEPTH = 6;
const PAGE_LIVE_RESULT_MAX_BYTES = 256 * 1024;
const PAGE_STATE_KEY = /^(?!__proto__$)[A-Za-z0-9_.:-]{1,64}$/;
const ISO_INSTANT = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,9})?(?:Z|[+-]\d{2}:\d{2})$/;
const PAGE_SOURCE_ERRORS = ['not_connected', 'forbidden', 'too_large', 'rate_limited', 'failed'];

export function pageMessage(data: string): Object | null {
  try {
    const value: Object = JSON.parse(data) as Object;
    return value !== null && typeof value === 'object' && !Array.isArray(value) ? value : null;
  } catch (err) {
    return null;
  }
}

export function previewDocumentUrl(seq: number): string {
  return `${PAGE_PREVIEW_SCHEME}${seq}.html`;
}

// A page cannot vouch for its own frame. Only the native caller URL identifies the document.
export function trustedPageBridgePayload(raw: string, bridgeFrame: string, documentUrl: string): Object | null {
  if (typeof raw !== 'string' || raw.length > 1024 * 1024 || bridgeFrame !== documentUrl
    || !/^botone-artifact:\/\/preview\/[1-9][0-9]*\.html$/.test(documentUrl)) return null;
  const message = pageMessage(raw);
  switch (messageType(message)) {
    case 'rakazo-page:ask':
      return pageAskRequest(message) !== null ? message : null;
    case 'rakazo-page:comment':
      return pageSelectionRequest(message) !== null ? message : null;
    case 'rakazo-page:copy':
      return pageCopyRequest(message) !== null ? message : null;
    case 'rakazo-page:list':
      return pageListRequest(message) !== null ? message : null;
    case 'rakazo-page:open-link':
      return pageLinkRequest(message) !== null ? message : null;
    case 'rakazo-page:reply':
      return pageReplyRequest(message) !== null ? message : null;
    case 'rakazo-page:run-routine':
      return pageRoutineActionRequest(message) !== null ? message : null;
    case 'rakazo-page:sections':
      return pageReviewSections(message) !== null ? message : null;
    case 'rakazo-page:source-fetch':
      return pageSourceRequest(message) !== null ? message : null;
    case 'rakazo-page:state':
      return pageStateRequest(message) !== null ? message : null;
    default:
      return null;
  }
}

function messageType(message: Object | null): string {
  if (message === null || Array.isArray(message)) return '';
  const type = (message as Record<string, Object>)['type'];
  return typeof type === 'string' ? type : '';
}

export function pageRoutineActionRequest(data: Object | null): string | null {
  if (data === null || Array.isArray(data)) return null;
  const message = data as Record<string, Object>;
  if (messageType(data) !== 'rakazo-page:run-routine' || !exactKeys(message, ['type', 'id'])) return null;
  const id = message['id'];
  if (typeof id !== 'string') return null;
  return PAGE_ROUTINE_KEY.test(id) ? id : null;
}

export interface PageAskRequestView {
  id: string;
  text: string;
}

export function pageAskRequest(data: Object | null): PageAskRequestView | null {
  if (data === null || Array.isArray(data)) return null;
  const message = data as Record<string, Object>;
  if (messageType(data) !== 'rakazo-page:ask' || !exactKeys(message, ['type', 'id', 'text'])) return null;
  const id = message['id'];
  const text = message['text'];
  if (typeof id !== 'string' || typeof text !== 'string') {
    return null;
  }
  const question = text.trim();
  if (id.length === 0 || id.length > 64 || question.length === 0
    || question.length > PAGE_ASK_MAX_LENGTH) return null;
  return { id: id, text: question };
}

export interface PageAskAnswerView {
  type: string;
  id: string;
  ok: boolean;
  text?: string;
}

export function pageAskAnswer(id: string, text: string | null): PageAskAnswerView {
  if (text === null) {
    return { type: 'rakazo-page:answer', id: id, ok: false };
  }
  return { type: 'rakazo-page:answer', id: id, ok: true, text: text };
}

export interface PageSourceRequestView {
  id: string;
}

export function pageSourceRequest(data: Object | null): PageSourceRequestView | null {
  if (data === null || Array.isArray(data)) return null;
  const message = data as Record<string, Object>;
  if (messageType(data) !== 'rakazo-page:source-fetch' || !exactKeys(message, ['type', 'id'])) return null;
  const id = message['id'];
  if (typeof id !== 'string') return null;
  return id.length > 0 && id.length <= PAGE_SOURCE_ID_MAX_LENGTH ? { id: id } : null;
}

export interface PageSourceResult {
  value?: Object;
  asOf?: string;
  error?: string;
}

export interface PageSourceAnswerView {
  type: string;
  id: string;
  ok: boolean;
  error?: string;
  value?: Object;
  asOf?: string;
}

export function pageSourceAnswer(
  id: string,
  result: PageSourceResult | null,
): PageSourceAnswerView {
  const message: PageSourceAnswerView = { type: 'rakazo-page:source', id: id, ok: false };
  if (result === null || result.error !== undefined || result.value === undefined) {
    const code = result !== null && typeof result.error === 'string' ? result.error : 'failed';
    const known = PAGE_SOURCE_ERRORS.indexOf(code) >= 0 ? code : 'failed';
    message.error = known;
    return message;
  }
  let size: number;
  try {
    const encoded = JSON.stringify(result.value);
    size = utf8Length(encoded === undefined ? '' : encoded);
  } catch (err) {
    message.error = 'failed';
    return message;
  }
  if (size > PAGE_LIVE_RESULT_MAX_BYTES) {
    message.error = 'too_large';
    return message;
  }
  message.ok = true;
  message.value = result.value;
  if (typeof result.asOf === 'string' && ISO_INSTANT.test(result.asOf)) {
    message.asOf = result.asOf;
  }
  return message;
}

export interface PageCopyRequestView {
  id: string;
  text: string;
}

export function pageCopyRequest(data: Object | null): PageCopyRequestView | null {
  if (data === null || Array.isArray(data)) return null;
  const message = data as Record<string, Object>;
  if (messageType(data) !== 'rakazo-page:copy' || !exactKeys(message, ['type', 'id', 'text'])) return null;
  const id = message['id'];
  const text = message['text'];
  if (typeof id !== 'string' || typeof text !== 'string') {
    return null;
  }
  if (id.length === 0 || id.length > 64 || text.length === 0) return null;
  return text.length <= PAGE_COPY_MAX_LENGTH ? { id: id, text: text } : null;
}

export interface PageCopiedView {
  type: string;
  id: string;
  ok: boolean;
}

export function pageCopyResult(id: string, ok: boolean): PageCopiedView {
  return { type: 'rakazo-page:copied', id: id, ok: ok };
}

const SAFE_LINK = /^(https?:\/\/(?:[a-z0-9._-]+|\[[a-f0-9:]+\])(?::\d{1,5})?(?:[/?#][^\s\\]*)?|mailto:[^\s\\]+)$/i;
const LINK_UNSAFE = /[\u0000-\u0020\u007f]/;

/** http(s) and mailto only, with no blank or control character anywhere in the address. */
export function pageLinkRequest(data: Object | null): string | null {
  if (data === null || Array.isArray(data)) return null;
  const message = data as Record<string, Object>;
  if (messageType(data) !== 'rakazo-page:open-link' || !exactKeys(message, ['type', 'url'])) return null;
  const url = message['url'];
  if (typeof url !== 'string') return null;
  return safePageUrl(url) ? url : null;
}

export function safePageUrl(url: string): boolean {
  return url.length <= 4096 && !LINK_UNSAFE.test(url) && SAFE_LINK.test(url);
}

function utf8Length(text: string): number {
  let bytes = 0;
  for (let index = 0; index < text.length; index += 1) {
    const code = text.charCodeAt(index);
    if (code < 0x80) {
      bytes += 1;
    } else if (code < 0x800) {
      bytes += 2;
    } else if (code >= 0xd800 && code <= 0xdbff && index + 1 < text.length
      && text.charCodeAt(index + 1) >= 0xdc00 && text.charCodeAt(index + 1) <= 0xdfff) {
      bytes += 4;
      index += 1;
    } else {
      bytes += 3;
    }
  }
  return bytes;
}

function pageStateBytes(values: Record<string, Object>): number {
  try {
    return utf8Length(JSON.stringify(values));
  } catch (err) {
    return PAGE_STATE_MAX_BYTES + 1;
  }
}

function pageStateValue(value: Object | null, depth: number): boolean {
  if (value === null || typeof value === 'string' || typeof value === 'boolean') return true;
  if (typeof value === 'number') return Number.isFinite(value as number);
  if (typeof value !== 'object' || depth > PAGE_STATE_MAX_DEPTH) return false;
  if (Array.isArray(value)) {
    return (value as Object[]).every((item: Object): boolean => pageStateValue(item, depth + 1));
  }
  const record = value as Record<string, Object>;
  for (const key of Object.keys(record)) {
    if (!pageStateValue(record[key], depth + 1)) return false;
  }
  return true;
}

/** A reserved key at any depth refuses the whole batch. An explicit stack keeps very deep JSON safe. */
function hasReservedStateKey(values: Object): boolean {
  const pending: (Object | null)[] = [values];
  while (pending.length > 0) {
    const value = pending.pop();
    if (value === null || value === undefined || typeof value !== 'object') continue;
    if (Array.isArray(value)) {
      for (const item of value as (Object | null)[]) pending.push(item);
      continue;
    }
    const record = value as Record<string, Object>;
    for (const key of Object.keys(record)) {
      if (PAGE_STATE_RESERVED_KEY.test(key)) return true;
      pending.push(record[key]);
    }
  }
  return false;
}

export function pageStateRequest(data: Object | null): Record<string, Object> | null {
  if (data === null || Array.isArray(data)) return null;
  if (messageType(data) !== 'rakazo-page:state') return null;
  const message = data as Record<string, Object>;
  if (!exactKeys(message, ['type', 'values'])) return null;
  const values = message['values'];
  if (values === null || typeof values !== 'object' || Array.isArray(values)) return null;
  if (hasReservedStateKey(values)) return null;
  const record = values as Record<string, Object>;
  const keys = Object.keys(record);
  if (keys.length > PAGE_STATE_MAX_KEYS) return null;
  const kept: Record<string, Object> = {};
  for (const key of keys) {
    if (!PAGE_STATE_KEY.test(key)) continue;
    const value = record[key];
    if (!pageStateValue(value, 1)) continue;
    // Each entry must also fit a save on its own, so one huge value never drops the others.
    const single: Record<string, Object> = {};
    single[key] = value;
    if (pageStateBytes(single) > PAGE_STATE_MAX_BYTES) continue;
    kept[key] = value;
  }
  if (Object.keys(kept).length === 0 || pageStateBytes(kept) > PAGE_STATE_MAX_BYTES) return null;
  return kept;
}

export function pageSelectionRequest(message: Object | null): PageSelectionView | null {
  if (message === null || Array.isArray(message)) return null;
  if (messageType(message) !== 'rakazo-page:comment') return null;
  const record = message as Record<string, Object>;
  if (!exactKeys(record, ['type', 'text', 'section', 'sectionOccurrence'])) return null;
  const textValue = record['text'];
  if (typeof textValue !== 'string' || textValue.length > 1000) return null;
  const text = textValue.trim();
  if (!text) return null;
  const sectionValue = record['section'];
  const section = typeof sectionValue === 'string' ? (sectionValue as string).trim() : '';
  const occurrence = sectionOccurrence(record['sectionOccurrence']);
  if (!section || section.length > 200 || occurrence === null) return null;
  const anchor: PageSectionAnchorView = { section: section };
  if (occurrence !== undefined) anchor.sectionOccurrence = occurrence;
  return { anchor: anchor, text: text };
}

export function pageReplyRequest(data: Object | null): string | null {
  if (data === null || Array.isArray(data)) return null;
  const message = data as Record<string, Object>;
  if (messageType(data) !== 'rakazo-page:reply' || !exactKeys(message, ['type', 'text'])) return null;
  return pageReplyText(message['text']);
}

export function pageReplyText(text: Object | undefined): string | null {
  if (typeof text !== 'string') return null;
  const clean = (text as string).replace(/\s+/g, ' ').trim();
  return clean.length > 0 && clean.length <= 300 ? clean : null;
}

function cleanSectionLabel(label: Object | undefined): string {
  return typeof label === 'string'
    ? (label as string).slice(0, 200).replace(/\s+/g, ' ').trim() : '';
}

function sectionOccurrence(value: Object | undefined): number | null | undefined {
  if (value === undefined) return undefined;
  if (typeof value !== 'number' || !Number.isInteger(value as number)) return null;
  const occurrence = value as number;
  return occurrence >= 0 && occurrence <= 79 ? occurrence : null;
}

/** The sections a review document reported, or null when the message reports none. */
export function pageReviewSections(message: Object | null): PageSectionAnchorView[] | null {
  if (message === null || Array.isArray(message)) return null;
  const record = message as Record<string, Object>;
  if (messageType(message) !== 'rakazo-page:sections') return null;
  const sections = record['sections'];
  if (!Array.isArray(sections)) return null;
  const anchorsRaw = record['anchors'];
  if (Array.isArray(anchorsRaw)) {
    if (!exactKeys(record, ['type', 'sections', 'anchors'])) return null;
    const seen: string[] = [];
    const anchors: PageSectionAnchorView[] = [];
    const limited = (anchorsRaw as Object[]).slice(0, 80);
    for (const item of limited) {
      if (item === null || typeof item !== 'object' || Array.isArray(item)) continue;
      const anchor = item as Record<string, Object>;
      const section = cleanSectionLabel(anchor['section']);
      const occurrence = sectionOccurrence(anchor['sectionOccurrence']);
      if (!section || occurrence === null || occurrence === undefined) continue;
      const key = JSON.stringify([section, occurrence]);
      if (seen.indexOf(key) >= 0) continue;
      seen.push(key);
      anchors.push({ section: section, sectionOccurrence: occurrence });
    }
    return anchors;
  }
  if (!exactKeys(record, ['type', 'sections'])) return null;
  const labels: string[] = [];
  for (const item of (sections as Object[]).slice(0, 80)) {
    const text = cleanSectionLabel(item);
    if (text) labels.push(text);
  }
  return labels.filter((label: string, index: number): boolean => labels.indexOf(label) === index)
    .map((label: string): PageSectionAnchorView => ({ section: label }));
}
