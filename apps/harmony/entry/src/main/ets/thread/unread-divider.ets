// Where the "New" divider sits (core messages/unread-divider.ts, unreadDividerMessageId): above
// the first message after the seq the user had read up to when the chat opened that is new to
// them, a bot's or another member's. Their own messages never start it, and it never sits above
// the start of the chat, where there is nothing read to divide from. `olderCursor` is the seq the
// loaded page starts at (null once nothing older is left): while the read position is still on an
// unloaded page, only a receipt saved unread starts the divider. `messages` are in reading order.
import type { LiveMessage } from './thread-snapshot';

/** Delivery left the recipient's chat unread: a peer receipt that says so. */
function peerReceiptMarksUnread(blocks: Record<string, Object>[] | undefined): boolean {
  return blocks !== undefined && blocks.some((block: Record<string, Object>): boolean =>
    (block['kind'] === 'bot_message_received' || block['kind'] === 'bot_message_sent')
    && block['markUnread'] === true);
}

/** A complete author (core MessageAuthorSchema): an id and a name. */
function isAuthor(author: Record<string, Object>): boolean {
  const id = author['id'];
  return typeof id === 'string' && (id as string).length > 0 && !(id as string).includes('\u0000')
    && typeof author['name'] === 'string';
}

/** A message that leaves the chat unread for this viewer: a bot's, or one someone else wrote, or
 *  a peer receipt marked unread on delivery. Their own never does. */
function messageUnreadFor(message: LiveMessage, meId: string | undefined): boolean {
  if (message.role === 'bot') {
    return true;
  }
  if (message.role !== 'user') {
    return false;
  }
  const author = message.author;
  if (author !== undefined && author !== null && isAuthor(author)) {
    return meId !== undefined && meId !== '' && author['id'] !== meId;
  }
  return peerReceiptMarksUnread(message.blocks);
}

export function unreadDividerMessageId(messages: LiveMessage[], readUpToSeq: number | null,
  olderCursor: number | null, meId: string | undefined): string | null {
  if (readUpToSeq === null) {
    return null;
  }
  const missingReadPosition = olderCursor !== null && olderCursor > readUpToSeq + 1;
  if (missingReadPosition && !messages.some((message: LiveMessage): boolean =>
    message.seq !== undefined && message.seq > readUpToSeq && peerReceiptMarksUnread(message.blocks))) {
    return null;
  }
  const index = messages.findIndex((message: LiveMessage): boolean => {
    if (message.seq === undefined || message.seq <= readUpToSeq) {
      return false;
    }
    if (missingReadPosition && message.blocks !== undefined
      && message.blocks.some((block: Record<string, Object>): boolean =>
        block['kind'] === 'bot_message_sent')) {
      return peerReceiptMarksUnread(message.blocks);
    }
    return messageUnreadFor(message, meId);
  });
  if (index === -1 || (index === 0 && olderCursor === null)) {
    return null;
  }
  return messages[index].id;
}
