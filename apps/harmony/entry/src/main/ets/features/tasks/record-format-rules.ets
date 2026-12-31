// Field formatting for custom list records — ported from packages/core/src/collections/record-format.ts.
export interface CollectionFieldOptionView {
  id: string;
  label: string;
}

export interface CollectionFieldView {
  id: string;
  name: string;
  type: string;
  required?: boolean;
  primary?: boolean;
  options?: CollectionFieldOptionView[];
}

export interface CollectionRecordView {
  id?: string;
  values: Record<string, Object>;
}

function optionLabel(field: CollectionFieldView, value: Object): string {
  const id = String(value);
  const options: CollectionFieldOptionView[] = field.options !== undefined ? field.options : [];
  for (const opt of options) {
    if (opt.id === id) {
      return opt.label;
    }
  }
  return id;
}

export function collectionRecordTitle(fields: readonly CollectionFieldView[], record: CollectionRecordView,
  untitled: string): string {
  const primary = fields.find((field: CollectionFieldView): boolean => field.primary === true);
  const candidates: string[] = [];
  if (primary !== undefined) {
    candidates.push(primary.id);
  }
  candidates.push('title');
  candidates.push('name');
  for (const field of fields) {
    if (field.type === 'text') {
      candidates.push(field.id);
    }
  }
  for (const id of candidates) {
    const raw = record.values[id];
    if (typeof raw !== 'string' || raw.trim() === '') {
      continue;
    }
    const field = fields.find((entry: CollectionFieldView): boolean => entry.id === id);
    if (field !== undefined && field.type === 'select') {
      return optionLabel(field, raw).trim();
    }
    return raw.trim();
  }
  return untitled;
}

function joinItems(items: Object[]): string {
  const parts: string[] = [];
  for (const item of items) {
    parts.push(String(item));
  }
  return parts.join(', ');
}

export function formatFieldValue(field: CollectionFieldView, value: Object, yes: string, no: string): string {
  if (value === undefined || value === null || value === '') {
    return '';
  }
  if (field.type === 'boolean') {
    return value ? yes : no;
  }
  if (field.type === 'select') {
    return optionLabel(field, value);
  }
  if (field.type === 'multi_select' && Array.isArray(value)) {
    const items = value as Object[];
    const parts: string[] = [];
    for (const item of items) {
      parts.push(optionLabel(field, item));
    }
    return parts.join(', ');
  }
  if (field.type === 'date' && typeof value === 'string') {
    const day = value.trim().slice(0, 10);
    if (/^\d{4}-\d{2}-\d{2}$/.test(day)) {
      const parsed = new Date(`${day}T12:00:00Z`);
      if (!Number.isNaN(parsed.getTime())) {
        return parsed.toLocaleDateString(undefined, { month: 'short', day: 'numeric', year: 'numeric', timeZone: 'UTC' });
      }
    }
    return value;
  }
  if (Array.isArray(value)) {
    return joinItems(value as Object[]);
  }
  if (typeof value === 'object') {
    return JSON.stringify(value);
  }
  return String(value);
}
