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

const ISO = /^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?(Z|[+-]\d{2}(?::?\d{2})?)?)?$/i;

// A wall date stays as written. A timestamp with an offset belongs to the device's local day.
export function localDayOfIso(value: string): string | null {
  const text = value.trim();
  const wall = ISO.exec(text);
  if (!wall) return null;
  const date = new Date(0);
  date.setUTCFullYear(Number(wall[1]), Number(wall[2]) - 1, Number(wall[3]));
  date.setUTCHours(Number(wall[4] ?? 0), Number(wall[5] ?? 0), Number(wall[6] ?? 0));
  if (date.getUTCFullYear() !== Number(wall[1]) || date.getUTCMonth() + 1 !== Number(wall[2]) ||
    date.getUTCDate() !== Number(wall[3]) || date.getUTCHours() !== Number(wall[4] ?? 0) ||
    date.getUTCMinutes() !== Number(wall[5] ?? 0) || date.getUTCSeconds() !== Number(wall[6] ?? 0)) return null;
  if (!wall[7]) return text.slice(0, 10);
  const instant = new Date(/^[+-]\d{2}$/.test(wall[7]) ? `${text}:00` : text);
  if (!Number.isFinite(instant.getTime())) return null;
  const year = String(instant.getFullYear()).padStart(4, '0');
  const month = String(instant.getMonth() + 1).padStart(2, '0');
  return `${year}-${month}-${String(instant.getDate()).padStart(2, '0')}`;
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
    const day = localDayOfIso(value);
    if (day !== null) {
      return new Date(day).toLocaleDateString(undefined, {
        month: 'short', day: 'numeric', year: 'numeric', timeZone: 'UTC',
      });
    }
    const parsed = new Date(value);
    if (!ISO.test(value.trim()) && Number.isFinite(parsed.getTime())) {
      return parsed.toLocaleDateString(undefined, { month: 'short', day: 'numeric', year: 'numeric' });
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
