import { rpc } from '../../net/rpc';
import { RpcError, errorText } from '../../net/errors';
import { subscribeSpaceChange } from '../../realtime/roster';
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
  const archivedAt = readString(record, 'archivedAt');
  return { id: id, ref: ref, title: title, status: status, archivedAt: archivedAt };
}

@ObservedV2
export class BoardStore {
  @Trace tickets: TicketView[] = [];
  @Trace loading: boolean = false;
  @Trace error: string = '';
  readonly mutate: SaveController = new SaveController({
    save: async (input: Record<string, Object>, send) => {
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
    onSaved: (): void => { void this.load(); },
    onFailed: (err: RpcError): void => { this.error = errorText(err); },
  });
  private offChange: (() => void) | null = null;
  private active: boolean = false;

  start(): void {
    if (this.offChange !== null) {
      return;
    }
    this.active = true;
    this.offChange = subscribeSpaceChange((kind: string): void => {
      if (kind === 'board') {
        void this.load();
      }
    });
  }

  stop(): void {
    this.active = false;
    this.offChange?.();
    this.offChange = null;
  }

  async load(scope: string = 'board'): Promise<void> {
    this.loading = true;
    this.error = '';
    try {
      const body: Record<string, Object> = {};
      if (scope !== 'board') {
        body['scope'] = scope;
      }
      const output = await rpc('tickets/list', body);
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
      if (this.active) {
        this.tickets = tickets;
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
}

export const boardStore: BoardStore = new BoardStore();
