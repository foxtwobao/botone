import { currentScope } from '../../query/query-cache';
import { WorkspaceSession } from './workspace-session';
import { LatestRead, pinOrder, selectedList } from './workspace-rules';
import { RpcError, errorText } from '../../net/errors';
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
  return { id: id, values: values };
}

const lastList = new Map<string, string>();

@ObservedV2
export class CollectionsStore {
  @Trace collections: CollectionView[] = [];
  @Trace records: CollectionRecordRow[] = [];
  @Trace activeCollectionId: string = '';
  @Trace loading: boolean = false;
  @Trace recordsLoading: boolean = false;
  @Trace error: string = '';
  @Trace recordError: string = '';
  readonly session: WorkspaceSession = new WorkspaceSession();
  private listRead: LatestRead = new LatestRead();
  private recordsRead: LatestRead = new LatestRead();
  private requested: string = '';
  private changed: () => void = (): void => {};
  readonly save: SaveController = new SaveController({
    save: async (input: Record<string, Object>, send) => {
      if (!this.session.active()) throw new RpcError('');
      const kind = String(input['kind'] ?? '');
      if (kind === 'createList') {
        const body: Record<string, Object> = {};
        body['name'] = input['name'];
        body['fields'] = input['fields'];
        const added = decodeCollection(await send('collections/create', body));
        if (this.session.active() && added) this.requested = added.id;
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
    onSaved: (): void => { if (this.session.active()) void this.reload(); },
  });

  activeCollection(): CollectionView | null {
    return this.collections.find((entry: CollectionView): boolean => entry.id === this.activeCollectionId) ?? null;
  }

  start(id: string, changed: () => void): void {
    this.changed = changed;
    this.requested = id || lastList.get(currentScope()) || '';
    this.session.start(['collections', 'pins'], (): void => { void this.reload(); }, (): void => {
      this.collections = [];
      this.requested = lastList.get(currentScope()) ?? '';
      this.select('');
      this.changed();
    });
  }

  select(id: string): void {
    if (id !== this.activeCollectionId) {
      this.session.dismiss();
      this.changed();
      this.records = [];
      this.activeCollectionId = id;
    }
    if (id) lastList.set(currentScope(), id);
    void this.loadRecords();
  }

  async reload(): Promise<void> {
    const revision = this.listRead.begin();
    this.loading = true;
    this.error = '';
    try {
      const rows = await this.session.read('collections/list', {});
      if (!this.listRead.current(revision) || !Array.isArray(rows)) return;
      const collections: CollectionView[] = [];
      for (const entry of rows as Object[]) {
        const collection = decodeCollection(entry);
        if (collection) collections.push(collection);
      }
      this.collections = collections.sort(pinOrder);
      const id = selectedList(this.collections, this.requested || this.activeCollectionId);
      this.requested = '';
      this.select(id);
    } catch (err) {
      if (this.session.active() && this.listRead.current(revision)) {
        this.error = errorText(err instanceof RpcError ? err as RpcError : null);
      }
    } finally {
      if (this.listRead.current(revision)) this.loading = false;
    }
  }

  async loadRecords(): Promise<void> {
    const revision = this.recordsRead.begin();
    const id = this.activeCollectionId;
    this.recordError = '';
    this.recordsLoading = !!id;
    if (!id) return;
    try {
      const body: Record<string, Object> = {};
      body['collectionId'] = id;
      const rows = await this.session.read('collections/records/list', body);
      if (!this.recordsRead.current(revision) || !Array.isArray(rows)) return;
      const parsed: CollectionRecordRow[] = [];
      for (const entry of rows as Object[]) {
        const item = decodeRecord(entry);
        if (item) parsed.push(item);
      }
      this.records = parsed;
    } catch (err) {
      if (this.session.active() && this.recordsRead.current(revision)) {
        this.recordError = errorText(err instanceof RpcError ? err as RpcError : null);
      }
    } finally {
      if (this.recordsRead.current(revision)) this.recordsLoading = false;
    }
  }
}
