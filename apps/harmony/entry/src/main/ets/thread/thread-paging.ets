// Around-page windows and forward paging, ported from core messages/message-pages.ts.
import type { LiveMessage, ThreadSnapshot } from './thread-snapshot';
import { trimHistoryWindow } from './thread-window';

export interface ThreadPageWindow {
  snapshot: ThreadSnapshot;
  newerCursor: number | null;
  probeSeq: number | null;
  coveredThroughSeq: number | null;
  stalled: boolean;
}

export function isDurableMessage(message: LiveMessage): boolean {
  return !message.id.startsWith('progress:') && !message.id.startsWith('subagent:');
}

function bySeq(current: LiveMessage[], incoming: LiveMessage[]): LiveMessage[] {
  const byId = new Map<string, LiveMessage>();
  for (const message of current) byId.set(message.id, message);
  for (const message of incoming) byId.set(message.id, message);
  const merged: LiveMessage[] = [];
  for (const message of byId.values()) merged.push(message);
  return [...merged.filter((message: LiveMessage): boolean => typeof message.seq === 'number')
    .sort((a: LiveMessage, b: LiveMessage): number => (a.seq ?? 0) - (b.seq ?? 0)),
    ...merged.filter((message: LiveMessage): boolean => typeof message.seq !== 'number')];
}

function copySnapshot(snapshot: ThreadSnapshot, messages: LiveMessage[], olderCursor: number | null): ThreadSnapshot {
  const next: ThreadSnapshot = { threadId: snapshot.threadId, cursor: snapshot.cursor,
    olderCursor, messages, run: snapshot.run, activeRuns: snapshot.activeRuns };
  if (snapshot.botId !== undefined) next.botId = snapshot.botId;
  if (snapshot.groupId !== undefined) next.groupId = snapshot.groupId;
  if (snapshot.members !== undefined) next.members = snapshot.members;
  return next;
}

function newest(messages: LiveMessage[]): number | null {
  let value: number | null = null;
  for (const message of messages) {
    if (isDurableMessage(message) && typeof message.seq === 'number') value = Math.max(value ?? message.seq, message.seq);
  }
  return value;
}

function oldestAbove(messages: LiveMessage[], seq: number): number | null {
  let value: number | null = null;
  for (const message of messages) {
    if (isDurableMessage(message) && typeof message.seq === 'number' && message.seq > seq) {
      value = Math.min(value ?? message.seq, message.seq);
    }
  }
  return value;
}

export function openThreadWindow(latest: ThreadSnapshot, page: ThreadSnapshot): ThreadPageWindow {
  if (latest.threadId !== page.threadId) return { snapshot: latest, newerCursor: null,
    probeSeq: null, coveredThroughSeq: null, stalled: false };
  const messages = bySeq(latest.messages, page.messages);
  const through = newest(page.messages);
  const above = through === null ? null : oldestAbove(messages, through);
  const newerCursor = through !== null && above !== null && above > through + 1 ? through : null;
  return { snapshot: copySnapshot(latest, messages, page.olderCursor), newerCursor,
    probeSeq: newerCursor === null ? null : newerCursor + 1, coveredThroughSeq: null, stalled: false };
}

export function threadWindowMessages(messages: LiveMessage[], newerCursor: number | null): LiveMessage[] {
  if (newerCursor === null) return messages;
  return messages.filter((message: LiveMessage): boolean => isDurableMessage(message)
    && typeof message.seq === 'number' && message.seq <= newerCursor);
}

/** A latest-page refresh cannot replace an active gap window whose rows are not in that page. */
export function threadWindowSnapshot(window: ThreadPageWindow | null,
  incoming: ThreadSnapshot | null): ThreadSnapshot | null {
  if (incoming === null || window === null || window.newerCursor === null
    || incoming.threadId !== window.snapshot.threadId || incoming === window.snapshot) return incoming;
  const pinned = threadWindowMessages(window.snapshot.messages, window.newerCursor);
  if (pinned.length === 0 || incoming.messages.some((message: LiveMessage): boolean => message.id === pinned[0].id)) {
    return incoming;
  }
  return trimHistoryWindow(copySnapshot(incoming, bySeq(pinned, incoming.messages), window.snapshot.olderCursor));
}

/** A prepend may evict the entire recent page. Its last known seq still bounds forward paging. */
export function syncThreadWindow(window: ThreadPageWindow, snapshot: ThreadSnapshot, newestSeenSeq: number): void {
  window.snapshot = snapshot;
  const end = newest(snapshot.messages);
  if (end === null || end >= newestSeenSeq || (window.newerCursor !== null && window.newerCursor <= end)) return;
  window.newerCursor = end;
  window.probeSeq = end + 1;
  window.coveredThroughSeq = null;
  window.stalled = false;
}

function forwardCursor(messages: LiveMessage[], newerCursor: number, coveredThroughSeq: number | null,
  newestSeenSeq: number): number | null {
  const present = new Set<number>();
  let maxSeq = newerCursor;
  for (const message of messages) {
    if (!isDurableMessage(message) || typeof message.seq !== 'number') continue;
    present.add(message.seq);
    maxSeq = Math.max(maxSeq, message.seq);
  }
  let cursor = newerCursor;
  let scan = newerCursor;
  while (scan < maxSeq) {
    const next = scan + 1;
    if (present.has(next)) { scan = next; cursor = next; continue; }
    if (coveredThroughSeq !== null && next <= coveredThroughSeq) { scan = next; continue; }
    break;
  }
  // Coverage can advance through empty pages, but it cannot restore an evicted tail.
  return scan >= maxSeq && maxSeq >= newestSeenSeq ? null : cursor;
}

function overlappingCoverage(page: ThreadSnapshot, newerCursor: number): number | null {
  const high = newest(page.messages);
  let low: number | null = null;
  for (const message of page.messages) {
    if (isDurableMessage(message) && typeof message.seq === 'number') low = Math.min(low ?? message.seq, message.seq);
  }
  return high === null || low === null || high <= newerCursor || low > newerCursor + 1 ? null : high;
}

export function appendNewerThreadPage(window: ThreadPageWindow, page: ThreadSnapshot,
  reportedCoverage: number | null = null, newestSeenSeq: number = -1): ThreadPageWindow {
  if (window.newerCursor === null || page.threadId !== window.snapshot.threadId) return window;
  const previous = window.newerCursor;
  const high = newest(page.messages);
  const messages = high !== null && high > previous ? bySeq(window.snapshot.messages, page.messages) : window.snapshot.messages;
  const overlapping = overlappingCoverage(page, previous);
  const carried = reportedCoverage === null ? null : Math.max(window.coveredThroughSeq ?? reportedCoverage, reportedCoverage);
  const coverage = reportedCoverage ?? overlapping;
  const nextCursor = forwardCursor(messages, previous, coverage, newestSeenSeq);
  const nextProbe = nextCursor === null ? null
    : carried !== null ? carried + 1
      : nextCursor !== previous ? nextCursor + 1 : window.probeSeq ?? previous + 1;
  const advanced = nextCursor !== previous;
  const stalled = nextCursor !== null && !advanced && nextProbe !== null
    && nextProbe <= (window.probeSeq ?? previous + 1);
  // Slide before committing so the stream and the visible window share the same older boundary.
  const snapshot = messages === window.snapshot.messages ? window.snapshot
    : trimHistoryWindow(copySnapshot(window.snapshot, messages, window.snapshot.olderCursor), true);
  return { snapshot, newerCursor: nextCursor, probeSeq: stalled ? null : nextProbe, coveredThroughSeq: carried, stalled };
}

/** Open a reply parent outside the visible window; its page replaces the around target. */
export function aroundBody(botId: string, groupId: string, messageId: string, seq?: number): Record<string, Object> {
  const body: Record<string, Object> = {};
  if (groupId) body['groupId'] = groupId;
  else body['botId'] = botId;
  const around: Record<string, Object> = {};
  if (messageId) around['messageId'] = messageId;
  else if (seq !== undefined) around['seq'] = seq;
  body['around'] = around;
  return body;
}
