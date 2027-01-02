import type { PageSelectionView, PageRefView } from '../pages/page-review-rules';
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
  /** B07 hosted model account and its authorization return. */
  modelAccountError?: string;
  /** B02: artifacts list bot filter; detail version/deep link and its media gallery. */
  artifactId?: string;
  version?: number;
  exact?: boolean;
  gallery?: string;
  mimeType?: string;
  messageId?: string;
  threadId?: string;
  /** B14 pages: list filters, open page, review/share targets and composer quote handoff. */
  pageId?: string;
  pageRef?: PageRefView;
  widgetOpen?: string;
  pageComments?: boolean;
  pageSelection?: PageSelectionView;
  /** B05 routines: bot display names, editor/copy links and the run-history routine. */
  name?: string;
  botName?: string;
  routineId?: string;
  origin?: string;
  copyOf?: string;
  /** B04a integrations: catalog deep link, MCP server/account and custom source destinations. */
  app?: string;
  serverId?: string;
  accountOf?: string;
  sourceId?: string;
  /** B04b plugin preview/install and skill editor destinations. */
  source?: string;
  installedSource?: string;
  installId?: string;
  organization?: boolean;
  description?: string;
  logo?: string;
  site?: string;
  managedConnectorId?: string;
  managedSlug?: string;
  skillsOnly?: boolean;
  skillId?: string;
  /** B06b bot templates and cross-Space archive deep links. */
  templateId?: string;
  /** B15 collections. */
  collectionId?: string;
  organizationId?: string;
  /** B13: open organization settings with delete confirmation expanded. */
  deleteOrganization?: boolean;
  readOnly?: boolean;
  /** B09a: section rename uses the same real form as creation. */
  renameSectionId?: string;
  /** B16: accepted for navigation compatibility; side-chat UI belongs to that later batch. */
  sideThreadId?: string;
  /** B10: the Settings view to open (`usage` lists single models under the allowances). */
  focus?: string;
}
