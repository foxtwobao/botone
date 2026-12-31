// Deterministic durable thread history and server-shaped pages shared by the fixture RPCs.
const THREAD_PAGE_SIZE = 100;

/** Durable messages: seeded history plus the message events, in seq order. */
export function durableMessages(state) {
  const rows = [...(state.history ?? [])];
  for (const event of state.events) {
    if (event.type === "thread.message.created" || event.type === "thread.message.updated") {
      const payload = event.payload;
      const row = {
        id: payload.messageId ?? event.id,
        threadId: state.threadId,
        seq: payload.seq ?? event.seq,
        role: payload.role ?? "bot",
        blocks: payload.blocks ?? [],
        botId: event.botId,
        createdAt: event.createdAt,
      };
      if (event.runId) row.runId = event.runId;
      // Reply metadata rides on the row: a re-read keeps the reply line the event carried.
      for (const field of ["replyToMessageId", "replyQuote", "replyPreview"]) {
        if (payload[field] !== undefined) row[field] = payload[field];
      }
      const index = rows.findIndex((m) => m.id === row.id);
      if (index >= 0) rows[index] = row;
      else rows.push(row);
    }
  }
  return rows.sort((a, b) => (a.seq ?? 0) - (b.seq ?? 0));
}

/** One history page older than `before`, server-shaped (THREAD_MESSAGE_PAGE_SIZE + olderCursor). */
export function messagePage(state, before) {
  const rows = durableMessages(state).filter((m) => (m.seq ?? 0) < before);
  const page = rows.slice(-THREAD_PAGE_SIZE);
  const older = rows.length > page.length ? (page[0]?.seq ?? null) : null;
  return { threadId: state.threadId, messages: page, olderCursor: older };
}

/** An around page overlaps both sides of its target so forward paging can rejoin the live tail. */
export function aroundMessagePage(state, around) {
  const rows = durableMessages(state);
  const index = rows.findIndex((message) =>
    around.messageId ? message.id === around.messageId : message.seq >= around.seq,
  );
  if (index < 0) return null;
  const start = Math.max(0, index - Math.floor(THREAD_PAGE_SIZE / 2));
  const page = rows.slice(start, start + THREAD_PAGE_SIZE);
  return {
    threadId: state.threadId,
    messages: page,
    olderCursor: start > 0 ? (page[0]?.seq ?? null) : null,
    coveredThroughSeq: page.at(-1)?.seq,
  };
}
