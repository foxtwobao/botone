import { decodeInboxSpaces } from './inbox-decode';
import type { InboxSpaceView } from './inbox-organization';
import { readSavedInbox } from './saved-chats';

/** Read the persisted wire payload through the production decoder; bad snapshots never paint. */
export function cachedInboxSpaces(): InboxSpaceView[] {
  const saved = readSavedInbox();
  if (saved === null) return [];
  const raw: Record<string, Object> = {};
  raw['spaces'] = saved.spaces.filter((space: Record<string, Object>): boolean => space['id'] === saved.me.spaceId);
  return decodeInboxSpaces(raw) ?? [];
}
