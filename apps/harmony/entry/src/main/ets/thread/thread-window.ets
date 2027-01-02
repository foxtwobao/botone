// The history window (design §9 R4: memory must not grow linearly with history length). Loaded
// history is capped at N durable messages. Paging back moves the reading position to the OLD
// end, so the window normally evicts the newest rows. Forward paging instead evicts the
// oldest rows and reopens their older cursor. Applied at the stream's commit point, so
// every path that grows the snapshot — open/settle/disconnect refresh, receipt, prepend —
// passes through it.
import type { LiveMessage, ThreadSnapshot } from './thread-snapshot';

/** Ten server pages of 100 (the fixture's THREAD_PAGE_SIZE): ≈1,000 messages, ~10× a screenful
 * of bubbles — far above any reading position, and the scale where the M4 inbox calibration
 * showed the render/allocator high-water mark converge. Measured budget in m4-notes. */
export const HISTORY_WINDOW_MESSAGES = 1000;

/** A row of the open run rather than of history: the streamed answer or a subagent's report. */
export function isLiveRow(message: LiveMessage): boolean {
  return message.id.startsWith('progress:') || message.id.startsWith('subagent:');
}

/** Whether the transcript is at its end, from where the last row ends: `lastRowBottom` is the
 *  last row's bottom edge and `viewportBottom` the list's, in the same unit as `slack`. A last
 *  row that runs past the viewport hides the end, however few rows there are. One that ends
 *  above the last `slack` of the viewport is at the end only when the first row is on screen
 *  too: the whole transcript fits, so nothing is hidden. Half a vp of rounding slack stands for
 *  the edges' floating-point residue: an edge computed from pixels lands a hair past the
 *  viewport's when the two are the same edge. */
export function isAtBottom(lastRowBottom: number, viewportBottom: number, slack: number,
  firstRowVisible: boolean): boolean {
  if (lastRowBottom > viewportBottom + 0.5) {
    return false;
  }
  return firstRowVisible || lastRowBottom >= viewportBottom - slack;
}

/** Count durable rows, not sequence numbers: gaps and live progress do not consume the budget. */
export function trimHistoryWindow(snapshot: ThreadSnapshot, forward: boolean = false): ThreadSnapshot {
  let durable = 0;
  for (const message of snapshot.messages) {
    if (!isLiveRow(message)) durable += 1;
  }
  if (durable <= HISTORY_WINDOW_MESSAGES) return snapshot;
  const skip = forward ? durable - HISTORY_WINDOW_MESSAGES : 0;
  let index = 0;
  let olderCursor = snapshot.olderCursor;
  const messages: LiveMessage[] = [];
  for (const message of snapshot.messages) {
    if (isLiveRow(message)) {
      messages.push(message);
      continue;
    }
    if (index === skip && forward) olderCursor = message.seq ?? olderCursor;
    if (index >= skip && index < skip + HISTORY_WINDOW_MESSAGES) messages.push(message);
    index += 1;
  }
  const next: ThreadSnapshot = {
    threadId: snapshot.threadId, cursor: snapshot.cursor, olderCursor,
    messages: messages, run: snapshot.run, activeRuns: snapshot.activeRuns,
  };
  if (snapshot.botId !== undefined) {
    next.botId = snapshot.botId;
  }
  if (snapshot.groupId !== undefined) {
    next.groupId = snapshot.groupId;
  }
  if (snapshot.members !== undefined) {
    next.members = snapshot.members;
  }
  return next;
}

/** Whether the transcript ends before the newest message this window ever held: history was
 * evicted on the newest side, so "Jump to latest" is the way back to the live page. The floor
 * is the newest message seq ever painted (not the event cursor — run/progress events advance it
 * without a message), so an idle open thread never shows the affordance. */
export function historyGapAtEnd(snapshot: ThreadSnapshot | null, newestSeenSeq: number): boolean {
  if (snapshot === null) {
    return false;
  }
  let newestSeq = -1;
  for (const message of snapshot.messages) {
    if (!isLiveRow(message) && message.seq !== undefined) {
      newestSeq = Math.max(newestSeq, message.seq);
    }
  }
  return newestSeq < newestSeenSeq;
}
