import type { ShareContent } from '../../thread/incoming-share';

export interface ThreadRoute {
  botId: string;
  groupId: string;
  title: string;
  /** The Space the chat was opened in (A2): the page closes when the selection leaves it. */
  spaceId?: string;
  share?: ShareContent;
  /** M14: the market slug that opened this route; only the marketBot destination reads it. */
  slug?: string;
  /** B01 model destinations: opaque in-memory request or the connection/model being edited. */
  requestId?: string;
  credentialId?: string;
  modelId?: string;
}
