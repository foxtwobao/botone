import { localDayOfIso, type CollectionFieldView } from './record-format-rules';

export interface RecordDraftView {
  values: Record<string, Object>;
  dirty: Set<string>;
}

interface ParsedNumber {
  ok: boolean;
  hasValue: boolean;
  value: number;
}

const RESERVED: Set<string> = new Set<string>(['startsAt', 'endsAt', 'allDay']);

function hasOwn(values: Record<string, Object>, key: string): boolean {
  return Object.keys(values).includes(key);
}

export function editableRecordFields(fields: readonly CollectionFieldView[]): CollectionFieldView[] {
  const rows: CollectionFieldView[] = [];
  for (const field of fields) {
    if (field.type !== 'relation' && !RESERVED.has(field.id)) {
      rows.push(field);
    }
  }
  return rows;
}

export function isFreeformMultiSelect(field: CollectionFieldView): boolean {
  return field.type === 'multi_select' && (field.options === undefined || field.options.length === 0);
}

function validDay(raw: string): boolean {
  const text = raw.trim();
  if (text.length !== 10 || localDayOfIso(text) !== text) return false;
  const date = new Date(1970, 0, 1);
  date.setFullYear(Number(text.slice(0, 4)), Number(text.slice(5, 7)) - 1, Number(text.slice(8)));
  return date.getDate() === Number(text.slice(8));
}

function parseFreeformList(raw: Object): string[] {
  if (Array.isArray(raw)) {
    const parts: string[] = [];
    for (const item of raw as Object[]) {
      const text = String(item);
      if (text.length > 0) {
        parts.push(text);
      }
    }
    return parts;
  }
  if (typeof raw !== 'string') {
    return [];
  }
  const parts: string[] = [];
  for (const part of raw.split(',')) {
    const trimmed = part.trim();
    if (trimmed.length > 0) {
      parts.push(trimmed);
    }
  }
  return parts;
}

function parseNumberDraft(raw: Object | undefined): ParsedNumber {
  if (raw === undefined || raw === null) {
    return { ok: true, hasValue: false, value: 0 };
  }
  const text = String(raw).trim();
  if (text === '') {
    return { ok: true, hasValue: false, value: 0 };
  }
  const normalized = !text.includes('.') && text.split(',').length === 2 ? text.replace(',', '.') : text;
  const parsed = Number(normalized);
  if (!Number.isFinite(parsed)) {
    return { ok: false, hasValue: false, value: 0 };
  }
  return { ok: true, hasValue: true, value: parsed };
}

export function createRecordDraft(fields: readonly CollectionFieldView[],
  initial?: Record<string, Object> | null): RecordDraftView {
  const values: Record<string, Object> = {};
  if (initial !== undefined && initial !== null) {
    for (const field of editableRecordFields(fields)) {
      if (!hasOwn(initial, field.id)) {
        continue;
      }
      const raw = initial[field.id];
      if (raw === undefined) {
        continue;
      }
      if (field.type === 'number' && raw !== null) {
        values[field.id] = String(raw);
      } else if (field.type === 'date' && typeof raw === 'string') {
        values[field.id] = localDayOfIso(raw) ?? raw.trim().slice(0, 10);
      } else if (isFreeformMultiSelect(field) && Array.isArray(raw)) {
        const items = raw as Object[];
        const parts: string[] = [];
        for (const item of items) {
          parts.push(String(item));
        }
        values[field.id] = parts.join(', ');
      } else {
        values[field.id] = raw;
      }
    }
  }
  return { values: values, dirty: new Set<string>() };
}

export function updateRecordDraft(draft: RecordDraftView, fieldId: string, value: Object): RecordDraftView {
  const dirty = new Set<string>(draft.dirty);
  dirty.add(fieldId);
  const values: Record<string, Object> = {};
  const keys = Object.keys(draft.values);
  for (const key of keys) {
    values[key] = draft.values[key] as Object;
  }
  values[fieldId] = value;
  return { values: values, dirty: dirty };
}

function isEmptyValue(field: CollectionFieldView, raw: Object | undefined): boolean {
  if (raw === undefined || raw === null) {
    return true;
  }
  if (field.type === 'boolean') {
    return false;
  }
  if (isFreeformMultiSelect(field)) {
    return parseFreeformList(raw).length === 0;
  }
  if (Array.isArray(raw)) {
    return (raw as Object[]).length === 0;
  }
  return String(raw).trim() === '';
}

export function isRecordDraftValid(fields: readonly CollectionFieldView[], draft: RecordDraftView): boolean {
  for (const field of editableRecordFields(fields)) {
    const raw = hasOwn(draft.values, field.id) ? draft.values[field.id] : undefined;
    if (field.required === true && isEmptyValue(field, raw)) {
      return false;
    }
    if (field.type === 'number' && !parseNumberDraft(raw).ok) {
      return false;
    }
    if (field.type === 'date' && raw !== undefined && raw !== null && String(raw).trim() !== '') {
      if (!validDay(String(raw))) {
        return false;
      }
    }
  }
  return true;
}

export function buildRecordSubmitValues(fields: readonly CollectionFieldView[], draft: RecordDraftView,
  isEdit: boolean): Record<string, Object | null> {
  const payload: Record<string, Object | null> = {};
  for (const field of editableRecordFields(fields)) {
    if (isEdit && !draft.dirty.has(field.id)) {
      continue;
    }
    if (!isEdit && !hasOwn(draft.values, field.id)) {
      continue;
    }
    const raw = hasOwn(draft.values, field.id) ? draft.values[field.id] : undefined;
    if (raw === undefined) continue;
    if (field.type === 'number') {
      const parsed = parseNumberDraft(raw);
      if (parsed.ok) {
        payload[field.id] = parsed.hasValue ? parsed.value : null;
      }
    } else if (field.type === 'date') {
      payload[field.id] = typeof raw === 'string' ? raw.trim() : '';
    } else if (isFreeformMultiSelect(field)) {
      payload[field.id] = parseFreeformList(raw);
    } else {
      payload[field.id] = raw;
    }
  }
  return payload;
}

export function defaultCollectionFields(title: string, status: string, open: string, inProgress: string,
  done: string, notes: string, withStatus: boolean): CollectionFieldView[] {
  const fields: CollectionFieldView[] = [];
  fields.push({ id: 'title', name: title, type: 'text', primary: true, required: true });
  if (withStatus) {
    fields.push({
      id: 'status', name: status, type: 'select', options: [
        { id: 'open', label: open },
        { id: 'in_progress', label: inProgress },
        { id: 'done', label: done },
      ],
    });
  }
  fields.push({ id: 'notes', name: notes, type: 'text' });
  return fields;
}
