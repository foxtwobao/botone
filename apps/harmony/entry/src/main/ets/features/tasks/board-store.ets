import { WorkspaceSession } from './workspace-session';
import { LatestRead } from './workspace-rules';
import { RpcError, errorText } from '../../net/errors';
import { SaveController } from '../../query/save-controller';
import type { TaskList, TaskRecord, TicketView } from './board-rules';
import { newTaskBoard, taskFromRecord, taskList, taskSave } from './board-rules';
import { t } from '../../i18n/i18n';

@ObservedV2
export class BoardStore {
  @Trace tickets: TicketView[] = [];
  @Trace loading: boolean = false;
  @Trace error: string = '';
  @Trace scope: string = 'board';
  @Trace boardArchived: boolean = false;
  private collectionId: string = '';
  readonly session: WorkspaceSession = new WorkspaceSession();
  private reads: LatestRead = new LatestRead();
  readonly mutate: SaveController = new SaveController({
    save: async (input: Record<string, Object>, send) => {
      if (!this.session.active()) throw new RpcError('');
      const kind = String(input['kind'] ?? '');
      let id = this.collectionId;
      if (!id && kind === 'create') {
        const created = await send('collections/create', newTaskBoard(t('Tasks'))) as TaskList;
        id = created.id;
      }
      if (!id) throw new RpcError('');
      if (kind === 'restoreBoard') {
        const body: Record<string, Object> = {};
        body['collectionId'] = id;
        body['archived'] = false;
        await send('collections/archive', body);
      } else if (kind === 'archive') {
        const body: Record<string, Object> = {};
        body['collectionId'] = id;
        body['recordId'] = input['id'];
        body['archived'] = input['archived'];
        await send('collections/records/archive', body);
      } else {
        await send('collections/records/save', taskSave(id, input));
      }
    },
    stale: ['collections/list', 'collections/records/list'],
    onFailed: (): void => {
      // Another member can create the board first, or the first record write can fail.
      if (this.session.active() && !this.collectionId) void this.load();
    },
    onSaved: (): void => {
      if (!this.session.active()) return;
      const fromArchive = this.scope === 'archived' && this.mutate.input?.['kind'] === 'create';
      void this.load(fromArchive ? 'board' : this.scope);
    },
  });

  reset(): void {
    this.reads.begin();
    this.tickets = [];
    this.scope = 'board';
    this.collectionId = '';
    this.boardArchived = false;
  }

  async load(scope: string = this.scope): Promise<void> {
    const revision = this.reads.begin();
    if (scope !== this.scope) this.tickets = [];
    this.scope = scope;
    this.loading = true;
    this.error = '';
    try {
      const query: Record<string, Object> = {};
      query['includeArchived'] = true;
      const lists = await this.session.read('collections/list', query);
      if (!this.reads.current(revision) || !Array.isArray(lists)) return;
      const board = taskList(lists as TaskList[]);
      this.collectionId = board?.id ?? '';
      this.boardArchived = !!board?.archivedAt;
      if (!board || this.boardArchived) {
        this.tickets = [];
        return;
      }
      const body: Record<string, Object> = {};
      body['collectionId'] = board.id;
      body['includeArchived'] = scope === 'archived';
      body['limit'] = 500;
      const rows = await this.session.read('collections/records/list', body);
      if (!this.reads.current(revision) || !Array.isArray(rows)) return;
      this.tickets = (rows as TaskRecord[]).map(taskFromRecord);
    } catch (err) {
      if (this.session.active() && this.reads.current(revision)) {
        this.error = errorText(err instanceof RpcError ? err as RpcError : null);
      }
    } finally {
      if (this.session.active() && this.reads.current(revision)) {
        this.loading = false;
      }
    }
  }
}
