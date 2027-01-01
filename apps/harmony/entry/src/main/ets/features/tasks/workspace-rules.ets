import type { TicketView } from './board-rules';

export interface WorkspaceBot {
  id: string;
  name: string;
  archivedAt?: string | null;
  conversationMode?: string;
}

export function askTargets(bots: WorkspaceBot[], userId: string, personal: boolean): WorkspaceBot[] {
  if (!userId) return [];
  return bots.filter((bot: WorkspaceBot): boolean => !!bot.id && !!bot.name && !bot.archivedAt &&
    (bot.conversationMode === 'private') === personal);
}

export function ticketPrompt(ticket: TicketView, label: string, status: string): string {
  const heading = ticket.ref ? `${label} ${ticket.ref}` : label;
  return [`${heading} · ${ticket.title}`, status, ticket.description ?? '']
    .filter((line: string): boolean => line.trim().length > 0).join('\n') + '\n';
}

export interface ListIdentity {
  id: string;
  pinned: boolean;
}

export function pinOrder(left: ListIdentity, right: ListIdentity): number {
  return Number(right.pinned) - Number(left.pinned);
}

export function selectedList(lists: ListIdentity[], requested: string): string {
  return lists.some((list: ListIdentity): boolean => list.id === requested) ? requested : lists[0]?.id ?? '';
}

// A selection can change A → B → A before the first reply arrives.
export class LatestRead {
  private revision: number = 0;

  begin(): number {
    this.revision += 1;
    return this.revision;
  }

  current(revision: number): boolean {
    return this.revision === revision;
  }
}
