// B14 page list bridge, ported from packages/core/src/computers/page-lists.ts (read/write answers).

export interface PageListReadView {
  sourceId: string;
  cursor?: string;
}

export interface PageListRequestView {
  id: string;
  read: PageListReadView | null;
  change: Record<string, Object> | null;
}

export interface PageListAnswerView {
  type: string;
  id: string;
  ok: boolean;
  result?: Object;
  error?: string;
}

export type PageListAnswer = (message: Object) => void;

const CHANGE_KINDS = ['create', 'update', 'delete', 'restore'];

function isId(value: Object | undefined): boolean {
  return typeof value === 'string' && (value as string).length > 0 && !(value as string).includes('\u0000');
}

export function exactKeys(record: Record<string, Object>, allowed: string[]): boolean {
  for (const key of Object.keys(record)) {
    if (allowed.indexOf(key) < 0) return false;
  }
  return true;
}

function validValues(value: Object | undefined): boolean {
  if (value === undefined || value === null || typeof value !== 'object' || Array.isArray(value)) {
    return false;
  }
  const record = value as Record<string, Object>;
  const keys = Object.keys(record);
  if (keys.length > 60) return false;
  for (const key of keys) {
    // The contract bounds a value key at 80 UTF-16 units and allows the empty key.
    if (key.length > 80) return false;
  }
  return true;
}

/** The write the page asks for, with the same fields the contract's WritePageCollection body takes. */
export function pageListChange(message: Record<string, Object>): Record<string, Object> | null {
  const raw = message['change'];
  if (raw === null || raw === undefined || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const change = raw as Record<string, Object>;
  const kind = change['kind'];
  if (typeof kind !== 'string' || CHANGE_KINDS.indexOf(kind as string) < 0) return null;
  const recordId = change['recordId'];
  if (kind === 'create') {
    if (!exactKeys(change, ['kind', 'clientNonce', 'values'])) return null;
    const nonce = change['clientNonce'];
    if (typeof nonce !== 'string' || (nonce as string).length < 8 || (nonce as string).length > 100) {
      return null;
    }
    return validValues(change['values']) ? change : null;
  }
  if (!isId(recordId)) return null;
  if (kind === 'update') {
    if (!exactKeys(change, ['kind', 'recordId', 'values'])) return null;
    return validValues(change['values']) ? change : null;
  }
  return exactKeys(change, ['kind', 'recordId']) ? change : null;
}

export function pageListRequest(data: Object | null): PageListRequestView | null {
  if (data === null || Array.isArray(data)) return null;
  const message = data as Record<string, Object>;
  const type = message['type'];
  const id = message['id'];
  const source = message['source'];
  const read = message['read'];
  if (type !== 'rakazo-page:list' || typeof id !== 'string' || id.length === 0 || id.length > 64) {
    return null;
  }
  const sourceId = typeof source === 'string' ? source as string : '';
  if (read !== null && read !== undefined && typeof read === 'object' && !Array.isArray(read)) {
    if (!exactKeys(message, ['type', 'id', 'source', 'read'])) return null;
    const readRecord = read as Record<string, Object>;
    if (!exactKeys(readRecord, ['cursor']) || sourceId.length === 0 || sourceId.length > 64
      || sourceId.includes('\u0000')) return null;
    const cursor = readRecord['cursor'];
    if (cursor !== undefined && (typeof cursor !== 'string' || (cursor as string).length < 1
      || (cursor as string).length > 200)) return null;
    const view: PageListReadView = { sourceId: sourceId };
    if (typeof cursor === 'string') view.cursor = cursor as string;
    return { id: id, read: view, change: null };
  }
  const change = pageListChange(message);
  if (!exactKeys(message, ['type', 'id', 'source', 'change'])) return null;
  if (change === null || sourceId.length === 0 || sourceId.length > 64 || sourceId.includes('\u0000')) {
    return null;
  }
  const packed: Record<string, Object> = {};
  packed['sourceId'] = sourceId;
  packed['change'] = change;
  return { id: id, read: null, change: packed };
}

function answerTo(id: string, result: Object | null, error: string | null): PageListAnswerView {
  const answer: PageListAnswerView = {
    type: 'rakazo-page:list-answer', id: id, ok: result !== null,
  };
  if (result !== null) {
    answer.result = result;
  } else {
    answer.error = error ?? 'failed';
  }
  return answer;
}

/** Answers the page's list reads and, once a tap armed it, its writes. */
export class PageLists {
  private read: (input: PageListReadView) => Promise<Object>;
  private write: ((input: Record<string, Object>) => Promise<Object>) | null;
  private failureText: (err: Object) => string;
  private used: boolean = false;

  constructor(
    read: (input: PageListReadView) => Promise<Object>,
    write: ((input: Record<string, Object>) => Promise<Object>) | null,
    failureText: (err: Object) => string,
  ) {
    this.read = read;
    this.write = write;
    this.failureText = failureText;
  }

  /** True when the message was a list request, which always gets an answer. */
  receive(data: Object | null, acted: boolean, answer: PageListAnswer): boolean {
    const request = pageListRequest(data);
    if (request === null) return false;
    if (acted) this.used = true;
    let pending: Promise<Object> | null = null;
    if (request.read !== null) {
      pending = this.read(request.read);
    } else if (this.used && this.write !== null && request.change !== null) {
      pending = this.write(request.change);
    }
    if (pending === null) {
      answer(answerTo(request.id, null, 'failed'));
      return true;
    }
    const id = request.id;
    void pending.then((value: Object): void => {
      answer(answerTo(id, value, null));
    }, (err: Object): void => {
      answer(answerTo(id, null, this.failureText(err)));
    });
    return true;
  }
}
