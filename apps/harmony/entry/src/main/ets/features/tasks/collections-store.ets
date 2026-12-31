import { rpc } from '../../net/rpc';
import { RpcError, errorText } from '../../net/errors';
import { subscribeSpaceChange } from '../../realtime/roster';
import { SaveController } from '../../query/save-controller';
import { asRecord, readBoolean, readString } from '../../contract/decode';
import type { CollectionFieldView, CollectionFieldOptionView } from './record-format-rules';

export interface CollectionView {
  id: string;
  name: string;
  kind: string | null;
  pinned: boolean;
  fields: CollectionFieldView[];
  memberUserId: string | null;
}

export interface CollectionRecordRow {
  id: string;
  values: Record<string, Object>;
}

function decodeField(json: Object): CollectionFieldView | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const id = readString(record, 'id');
  const name = readString(record, 'name');
  const type = readString(record, 'type');
  if (id === null || name === null || type === null) {
    return null;
  }
  const field: CollectionFieldView = { id: id, name: name, type: type };
  const primary = readBoolean(record, 'primary');
  if (primary !== null) {
    field.primary = primary;
  }
  const required = readBoolean(record, 'required');
  if (required !== null) {
    field.required = required;
  }
  const options = record['options'] as Object[] | undefined;
  if (options !== undefined) {
    const parsed: CollectionFieldOptionView[] = [];
    for (const raw of options) {
      const opt = asRecord(raw);
      const optId = opt !== null ? readString(opt, 'id') : null;
      const label = opt !== null ? readString(opt, 'label') : null;
      if (optId !== null && label !== null) {
        parsed.push({ id: optId, label: label });
      }
    }
    if (parsed.length > 0) {
      field.options = parsed;
    }
  }
  return field;
}

function decodeCollection(json: Object): CollectionView | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const id = readString(record, 'id');
  const name = readString(record, 'name');
  if (id === null || name === null) {
    return null;
  }
  const kind = readString(record, 'kind');
  const pinned = readBoolean(record, 'pinned') ?? false;
  const memberUserId = readString(record, 'memberUserId');
  const fieldsRaw = record['fields'] as Object[] | undefined;
  const fields: CollectionFieldView[] = [];
  if (fieldsRaw !== undefined) {
    for (const entry of fieldsRaw) {
      const field = decodeField(entry);
      if (field !== null) {
        fields.push(field);
      }
    }
  }
  const view: CollectionView = {
    id: id, name: name, kind: kind, pinned: pinned, fields: fields, memberUserId: memberUserId,
  };
  return view;
}

function decodeRecord(json: Object): CollectionRecordRow | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const id = readString(record, 'id');
  if (id === null) {
    return null;
  }
  const values = asRecord(record['values'] as Object) ?? {};
  const payload: Record<string, Object> = {};
  for (const key of Object.keys(values)) {
    payload[key] = values[key] as Object;
  }
  return { id: id, values: payload };
}

@ObservedV2
export class CollectionsStore {
  @Trace collections: CollectionView[] = [];
  @Trace records: CollectionRecordRow[] = [];
  @Trace activeCollectionId: string = '';
  @Trace loading: boolean = false;
  @Trace recordsLoading: boolean = false;
  @Trace error: string = '';
  readonly save: SaveController = new SaveController({
    save: async (input: Record<string, Object>, send) => {
      const kind = String(input['kind'] ?? '');
      if (kind === 'createList') {
        const body: Record<string, Object> = {};
        body['name'] = input['name'];
        body['fields'] = input['fields'];
        await send('collections/create', body);
      } else if (kind === 'archiveList') {
        const body: Record<string, Object> = {};
        body['collectionId'] = input['collectionId'];
        body['archived'] = true;
        await send('collections/archive', body);
      } else if (kind === 'pin') {
        const body: Record<string, Object> = {};
        body['collectionId'] = input['collectionId'];
        await send('pins/pin', body);
      } else if (kind === 'unpin') {
        const body: Record<string, Object> = {};
        body['collectionId'] = input['collectionId'];
        await send('pins/unpin', body);
      } else if (kind === 'saveRecord') {
        const body: Record<string, Object> = {};
        body['collectionId'] = input['collectionId'];
        body['values'] = input['values'];
        if (input['recordId'] !== undefined) {
          body['recordId'] = input['recordId'];
        }
        await send('collections/records/save', body);
      } else if (kind === 'archiveRecord') {
        const body: Record<string, Object> = {};
        body['collectionId'] = input['collectionId'];
        body['recordId'] = input['recordId'];
        body['archived'] = true;
        await send('collections/records/archive', body);
      }
    },
    stale: ['collections/list', 'collections/records/list', 'pins/list'],
    onSaved: (): void => { void this.reload(); },
    onFailed: (err: RpcError): void => { this.error = errorText(err); },
  });
  private offChange: (() => void) | null = null;
  private active: boolean = false;

  activeCollection(): CollectionView | null {
    return this.collections.find((entry: CollectionView): boolean => entry.id === this.activeCollectionId) ?? null;
  }

  start(): void {
    if (this.offChange !== null) {
      return;
    }
    this.active = true;
    this.offChange = subscribeSpaceChange((kind: string): void => {
      if (kind === 'collections' || kind === 'pins') {
        void this.reload();
      }
    });
  }

  stop(): void {
    this.active = false;
    this.offChange?.();
    this.offChange = null;
  }

  sortCollections(): void {
    const sorted = [...this.collections];
    sorted.sort((left: CollectionView, right: CollectionView): number => {
      if (left.pinned !== right.pinned) {
        return left.pinned ? -1 : 1;
      }
      return left.name.localeCompare(right.name);
    });
    this.collections = sorted;
  }

  async loadLists(): Promise<void> {
    this.loading = true;
    this.error = '';
    try {
      const rows = await rpc('collections/list', {});
      const source = Array.isArray(rows) ? rows as Object[] : [];
      const collections: CollectionView[] = [];
      for (const entry of source) {
        const collection = decodeCollection(entry);
        if (collection !== null) {
          collections.push(collection);
        }
      }
      if (this.active) {
        this.collections = collections;
        this.sortCollections();
        if (!this.activeCollectionId && collections.length > 0) {
          this.activeCollectionId = collections[0]!.id;
        }
      }
    } catch (err) {
      if (this.active) {
        this.error = errorText(err instanceof RpcError ? err as RpcError : null);
      }
    } finally {
      if (this.active) {
        this.loading = false;
      }
    }
  }

  async loadRecords(): Promise<void> {
    if (!this.activeCollectionId) {
      this.records = [];
      return;
    }
    this.recordsLoading = true;
    try {
      const body: Record<string, Object> = {};
      body['collectionId'] = this.activeCollectionId;
      const output = await rpc('collections/records/list', body);
      const rows = Array.isArray(output) ? output as Object[] : [];
      const parsed: CollectionRecordRow[] = [];
      for (const entry of rows) {
        const item = decodeRecord(entry);
        if (item !== null) {
          parsed.push(item);
        }
      }
      if (this.active) {
        this.records = parsed;
      }
    } catch (err) {
      if (this.active) {
        this.error = errorText(err instanceof RpcError ? err as RpcError : null);
      }
    } finally {
      if (this.active) {
        this.recordsLoading = false;
      }
    }
  }

  async reload(): Promise<void> {
    await this.loadLists();
    await this.loadRecords();
  }
}

export const collectionsStore: CollectionsStore = new CollectionsStore();
