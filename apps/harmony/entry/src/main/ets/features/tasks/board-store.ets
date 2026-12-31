import { WorkspaceSession } from './workspace-session';
import { LatestRead } from './workspace-rules';
import { RpcError, errorText } from '../../net/errors';
import { SaveController } from '../../query/save-controller';
import type { TicketView } from './board-rules';
import { asRecord, readString } from '../../contract/decode';

function decodeTicket(json: Object): TicketView | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const id = readString(record, 'id');
  const ref = readString(record, 'ref');
  const title = readString(record, 'title');
  const status = readString(record, 'status');
  if (id === null || ref === null || title === null || status === null) {
    return null;
  }
  const archivedAt = record['archivedAt'] === undefined ? undefined : readString(record, 'archivedAt');
  const description = readString(record, 'description');
  return { id: id, ref: ref, title: title, status: status, description: description, archivedAt: archivedAt };
}

@ObservedV2
export class BoardStore {
  @Trace tickets: TicketView[] = [];
  @Trace loading: boolean = false;
  @Trace error: string = '';
  @Trace scope: string = 'board';
  readonly session: WorkspaceSession = new WorkspaceSession();
  private reads: LatestRead = new LatestRead();
  readonly mutate: SaveController = new SaveController({
    save: async (input: Record<string, Object>, send) => {
      if (!this.session.active()) throw new RpcError('');
      const kind = String(input['kind'] ?? '');
      const body: Record<string, Object> = {};
      body['id'] = input['id'];
      if (kind === 'move') {
        body['status'] = input['status'];
        await send('tickets/move', body);
      } else if (kind === 'archive') {
        body['archived'] = input['archived'];
        await send('tickets/update', body);
      } else if (kind === 'create') {
        const create: Record<string, Object> = {};
        create['title'] = input['title'];
        create['assigneeBotId'] = input['assigneeBotId'];
        if (input['description'] !== undefined) {
          create['description'] = input['description'];
        }
        if (input['priority'] !== undefined) {
          create['priority'] = input['priority'];
        }
        await send('tickets/create', create);
      }
    },
    stale: ['tickets/list'],
    onSaved: (): void => {
      if (!this.session.active()) return;
      const fromArchive = this.scope === 'archived' && this.mutate.input?.['kind'] === 'create';
      void this.load(fromArchive ? 'board' : this.scope);
    },
  });

  async load(scope: string = this.scope): Promise<void> {
    const revision = this.reads.begin();
    if (scope !== this.scope) this.tickets = [];
    this.scope = scope;
    this.loading = true;
    this.error = '';
    try {
      const body: Record<string, Object> = {};
      if (scope !== 'board') {
        body['scope'] = scope;
      }
      const output = await this.session.read('tickets/list', body);
      if (output === null || !this.reads.current(revision)) return;
      const record = asRecord(output);
      const raw = record?.['tickets'] as Object[] | undefined;
      const tickets: TicketView[] = [];
      if (raw !== undefined) {
        for (const entry of raw) {
          const ticket = decodeTicket(entry);
          if (ticket !== null) {
            tickets.push(ticket);
          }
        }
      }
      this.tickets = tickets;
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
