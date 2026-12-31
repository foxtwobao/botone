// Board list shaping ported from apps/mobile/lib/board/board.ts for parity with @rakazo/contracts scope rules.
export const BOARD_COLUMN_STATUSES: string[] = ['todo', 'doing', 'review', 'blocked', 'done', 'closed'];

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

export function ticketStatusLabel(status: string): string {
  if (status === 'todo') return 'To do';
  if (status === 'doing') return 'In progress';
  if (status === 'review') return 'In review';
  if (status === 'blocked') return 'Blocked';
  if (status === 'done') return 'Done';
  if (status === 'closed') return "Won't do";
  return status;
}
