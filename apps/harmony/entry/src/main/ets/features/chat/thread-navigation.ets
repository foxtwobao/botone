import type { LiveMessage } from '../../thread/thread-snapshot';
import type { ThreadRow, ThreadStore } from '../../stores/thread-store';

export function threadMessageIndex(rows: ThreadRow[], messageId: string): number {
  return rows.findIndex((row: ThreadRow): boolean => row.message?.id === messageId);
}

export function threadParent(messages: LiveMessage[], message: LiveMessage | null): LiveMessage | null {
  const id = message?.replyToMessageId;
  return id === undefined ? null : messages.find((candidate: LiveMessage): boolean => candidate.id === id) ?? null;
}

/** The store publishes the highlight once the target has a row in the visible window. */
export function jumpToThreadMessage(store: ThreadStore, rows: ThreadRow[], messageId: string): void {
  if (threadMessageIndex(rows, messageId) < 0) void store.openAround(messageId);
  else store.highlight(messageId);
}

/** Returns true when a fresh latest page replaces the window; false means an in-place scroll. */
export function scrollThreadToLatest(store: ThreadStore, scroller: Scroller, velocity: number): boolean {
  if (store.newerCursor !== null || store.awayFromLatest) {
    store.jumpToLatest();
    return true;
  }
  scroller.scrollEdge(Edge.Bottom, { velocity });
  return false;
}

/** A latest-page refresh may redraw without an onScrollIndex callback; land after its rows paint. */
export function landThreadAtLatest(pending: boolean, away: boolean, scroll: () => void): boolean {
  if (pending && !away) scroll();
  return pending && away;
}
