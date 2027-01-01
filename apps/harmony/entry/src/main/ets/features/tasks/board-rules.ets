import type { CollectionFieldOptionView, CollectionFieldView } from './record-format-rules';

// The shared list produced by migrateBoardsToCollections. New Spaces have none until the first task.
export const BOARD_KIND: string = 'migrated_board';
const STATUS_OPTIONS: CollectionFieldOptionView[] = [
  { id: 'todo', label: 'To do' }, { id: 'doing', label: 'In progress' },
  { id: 'review', label: 'In review' }, { id: 'blocked', label: 'Blocked' },
  { id: 'done', label: 'Done' }, { id: 'closed', label: 'Closed' },
];
export const BOARD_COLUMN_STATUSES: string[] = STATUS_OPTIONS.map((option: CollectionFieldOptionView): string => option.id);

export interface TicketView {
  id: string;
  ref: string;
  title: string;
  status: string;
  description?: string | null;
  archivedAt?: string | null;
}

export interface BoardSectionView {
  status: string;
  tickets: TicketView[];
}

const COMPLETED = new Set<string>(['done', 'closed']);

export function ticketInScope(ticket: TicketView, scope: string): boolean {
  if (ticket.archivedAt) {
    return scope === 'archived';
  }
  return scope === 'board' || (scope === 'open' && !COMPLETED.has(ticket.status));
}

export function boardSections(tickets: readonly TicketView[]): BoardSectionView[] {
  const sections: BoardSectionView[] = [];
  for (const status of BOARD_COLUMN_STATUSES) {
    const rows = tickets.filter((ticket: TicketView): boolean => ticket.status === status);
    if (rows.length > 0) {
      sections.push({ status: status, tickets: rows });
    }
  }
  return sections;
}

interface BoardView {
  id: string;
  name: string;
  type: string;
  groupByFieldId?: string;
}

export function newTaskBoard(name: string): Record<string, Object> {
  const fields: CollectionFieldView[] = [
    { id: 'ticket_id', name: 'ID', type: 'text' },
    { id: 'title', name: 'Title', type: 'text', primary: true, required: true },
    { id: 'status', name: 'Status', type: 'select', options: STATUS_OPTIONS },
    { id: 'priority', name: 'Priority', type: 'select', options: [
      { id: 'low', label: 'Low' }, { id: 'normal', label: 'Normal' },
      { id: 'high', label: 'High' }, { id: 'urgent', label: 'Urgent' },
    ] },
    { id: 'assignee', name: 'Assignee', type: 'text' },
    { id: 'description', name: 'Description', type: 'text' },
    { id: 'comments', name: 'Comments', type: 'text' },
  ];
  const views: BoardView[] = [
    { id: 'board', name: 'Board', type: 'board', groupByFieldId: 'status' },
    { id: 'table', name: 'Table', type: 'table' },
  ];
  const body: Record<string, Object> = {};
  body['name'] = name;
  body['kind'] = BOARD_KIND;
  body['icon'] = 'square-kanban';
  body['fields'] = fields;
  body['views'] = views;
  return body;
}

export interface TaskList {
  id: string;
  kind: string | null;
  memberUserId: string | null;
  archivedAt: string | null;
}

export function taskList(lists: TaskList[]): TaskList | undefined {
  return lists.find((list: TaskList): boolean => list.kind === BOARD_KIND && list.memberUserId === null);
}

export interface TaskRecord {
  id: string;
  values: Record<string, Object>;
  archivedAt: string | null;
}

export function taskFromRecord(row: TaskRecord): TicketView {
  const values = row.values;
  const status = String(values['status'] ?? '');
  return {
    id: row.id,
    title: String(values['title'] ?? ''),
    ref: String(values['ticket_id'] ?? ''),
    description: String(values['description'] ?? ''),
    status: BOARD_COLUMN_STATUSES.includes(status) ? status : 'todo',
    archivedAt: row.archivedAt,
  };
}

// The server merges the changed fields. Sending the whole record would overwrite concurrent edits.
export function taskSave(collectionId: string, input: Record<string, Object>): Record<string, Object> {
  const body: Record<string, Object> = {};
  body['collectionId'] = collectionId;
  const values: Record<string, Object> = {};
  if (input['kind'] === 'move') {
    body['recordId'] = input['id'];
    values['status'] = input['status'];
  } else {
    values['title'] = input['title'];
    values['assignee'] = input['assignee'];
    values['status'] = 'todo';
    values['priority'] = input['priority'];
    if (input['description'] !== undefined) values['description'] = input['description'];
  }
  body['values'] = values;
  return body;
}
