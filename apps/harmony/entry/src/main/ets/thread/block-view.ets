// The three-tier block degradation (design §6.4), decided per block from its raw JSON record:
// T1 renders fully (text, progress, thinking, ask, meta, card, steps summary, routine_event, computer),
// T2 extracts text (handoff, channel_message, bot_message_*, voice_call, subagent,
// cloud_agent, image/file name cards), T3 is one localized placeholder for everything else —
// including any unknown kind, so a new upstream block never crashes the transcript. A delivery
// block hides its whole message (it is the wake prompt, not chat content). Decode is per-block:
// a bad block is a placeholder, never a broken message.
import { DISMISSED_CHOICE_ANSWER_ID } from './choice-answer';
import { decodeApprovalAsk } from './approval-view';
import type { ApprovalAskView } from './approval-view';

/** The render tier a block falls into. */
export const TIER_FULL = 'full';
export const TIER_TEXT = 'text';
export const TIER_PLACEHOLDER = 'placeholder';
/** M6: an image/file block renders as an attachment (inline media or a file row). */
export const TIER_ATTACHMENT = 'attachment';

export interface BlockView {
  tier: string;
  kind: string;
  /** T1/T2 text content (markdown-lite for bot text; plain for extracted lines). */
  text: string;
  /** card lines (k/v). */
  lines: BlockLine[];
  /** steps summary labels with counts. */
  steps: BlockStep[];
  /** ask: the question text, its actions, and whether it is still answerable. */
  ask: AskView | null;
  /** choice: read-only question + options, answerId highlighted. */
  choice: ChoiceView | null;
  /** subagent/cloud/attachment name for the T2 card title. */
  title: string;
  /** progress: provider activity line vs assistant narration. */
  activity: boolean;
  /** M6 image/file block: the attachment the renderer needs. */
  attachment: AttachmentView | null;
  /** MCP server connection approval; absent on every other block kind. */
  mcp?: McpApprovalView;
  /** Inline app authorization card; absent on every other block kind. */
  appConnect?: AppConnectBlockView;
  /** Computer takeover card; absent on every other block kind. */
  computer?: ComputerBlockView;
  /** B14 page card rendered in chat. */
  page?: PageBlockView;
}

export interface PageBlockView {
  pageId: string;
  version: number;
  title: string;
}

export interface ComputerBlockView {
  state: string;
  text: string;
}

export interface AppConnectBlockView {
  kind: string;
  organizationConnectionId: string;
  accountParentId: string;
  accountServerId: string;
  connectorId: string;
  provider: string;
  name: string;
  description: string;
  logo: string | null;
  status: string;
}

export interface McpApprovalView {
  name: string;
  serverId: string;
  transport: string;
  endpoint: string;
  needsOAuth: boolean;
  status: string;
}

/** An image/file block as the media renderer reads it. */
export interface AttachmentView {
  kind: string;
  artifactId: string;
  name: string;
  mimeType: string;
  /** file block: bytes (the image block carries none). */
  size: number;
}

export interface BlockLine {
  k: string;
  v: string;
}

export interface BlockStep {
  label: string;
  count: number;
}

export interface AskActionView {
  id: string;
  label: string;
  outcome?: string;
}

export interface AskView {
  text: string;
  detail: string;
  actions: AskActionView[];
  /** pending + supported variant: the card shows its controls. */
  answerable: boolean;
  /** A pure-text question (input absent or "text", no protected fields). */
  textInput: boolean;
  answered: boolean;
  answer: string;
  detailFormat?: string;
  detailMarkdown?: boolean;
  expired?: boolean;
  dismissed?: boolean;
  nativeDelivery?: string;
  approval?: ApprovalAskView;
}

export interface ChoiceOptionView {
  id: string;
  letter: string;
  label: string;
}

export interface ChoiceView {
  question: string;
  subtitle: string;
  options: ChoiceOptionView[];
  answerId: string;
}

function str(record: Record<string, Object>, key: string): string {
  const value = record[key];
  return typeof value === 'string' ? value as string : '';
}

/** A delivery block anywhere in the message hides the whole message (contract comment). */
export function isDeliveryMessage(blocks: Record<string, Object>[]): boolean {
  return blocks.some((block: Record<string, Object>): boolean => block['kind'] === 'delivery');
}

/** The catalog msgid of a routine event's change (mobile routineEventLabel), '' for an unknown one. */
export function routineEventMsgid(change: string): string {
  if (change === 'created') {
    return 'Created routine "{name}"';
  }
  if (change === 'updated') {
    return 'Updated routine "{name}"';
  }
  if (change === 'enabled') {
    return 'Enabled routine "{name}"';
  }
  if (change === 'disabled') {
    return 'Disabled routine "{name}"';
  }
  if (change === 'deleted') {
    return 'Deleted routine "{name}"';
  }
  if (change === 'ended') {
    return 'Routine "{name}" ended';
  }
  return '';
}

/** The catalog msgid of a cloud agent's status (mobile special-message-card), '' for an unknown one. */
export function cloudAgentStatusMsgid(status: string): string {
  if (status === 'running' || status === 'finished' || status === 'cancelled' || status === 'expired'
    || status === 'failed') {
    return status;
  }
  return '';
}

/** The ask variants Phase 1 answers: approval actions and pure-text questions. A protected card
 * (secret, login, code, receipt, settings or instruction update) cannot be answered here, so it
 * shows its question read-only. */
function askView(block: Record<string, Object>): AskView | null {
  const input = str(block, 'input');
  const protectedCard = input === 'secret' || block['credential'] !== undefined
    || block['oneTimeCode'] !== undefined || block['loginFields'] !== undefined
    || block['settingsUpdate'] !== undefined || block['instructionUpdate'] !== undefined
    || block['replaces'] !== undefined;
  const nativeRequestId = str(block, 'nativeRequestId');
  const nativeDelivery = str(block, 'nativeDelivery');
  const answered = nativeRequestId ? nativeDelivery === 'delivered'
    : str(block, 'status') === 'answered' || block['dismissed'] === true || block['expired'] === true;
  const actionsRaw = block['actions'];
  const actions: AskActionView[] = [];
  if (Array.isArray(actionsRaw)) {
    for (const item of actionsRaw as Object[]) {
      if (item !== null && typeof item === 'object' && !Array.isArray(item)) {
        const action = item as Record<string, Object>;
        const id = str(action, 'id');
        if (id) {
          const view: AskActionView = { id: id, label: str(action, 'label') || id };
          const outcome = str(action, 'outcome');
          if (outcome === 'created' || outcome === 'cancelled') view.outcome = outcome;
          actions.push(view);
        }
      }
    }
  }
  const textInput = !nativeRequestId && !protectedCard && (input === '' || input === 'text') && actions.length === 0;
  const answerable = !answered && !protectedCard && !nativeRequestId
    && (actions.length > 0 || textInput);
  const view: AskView = {
    text: str(block, 'text'),
    detail: str(block, 'detail'),
    actions: actions,
    answerable: answerable,
    textInput: textInput,
    answered: answered,
    // A protected card's answer may be the secret itself, so it never reaches the screen.
    answer: protectedCard ? '' : str(block, 'answer'),
  };
  const detailFormat = str(block, 'detailFormat');
  if (detailFormat === 'text' || detailFormat === 'code') view.detailFormat = detailFormat;
  if (block['detailMarkdown'] === true) view.detailMarkdown = true;
  if (block['expired'] === true || nativeDelivery === 'expired') view.expired = true;
  if (block['dismissed'] === true) view.dismissed = true;
  if (nativeDelivery) view.nativeDelivery = nativeDelivery;
  const approval = decodeApprovalAsk(block);
  if (approval !== null) view.approval = approval;
  return view;
}

function choiceView(block: Record<string, Object>): ChoiceView {
  const options: ChoiceOptionView[] = [];
  const raw = block['options'];
  if (Array.isArray(raw)) {
    for (const item of raw as Object[]) {
      if (item !== null && typeof item === 'object' && !Array.isArray(item)) {
        const option = item as Record<string, Object>;
        const view: ChoiceOptionView = {
          id: str(option, 'id'), letter: str(option, 'letter'), label: str(option, 'label'),
        };
        options.push(view);
      }
    }
  }
  const view: ChoiceView = {
    question: str(block, 'question'),
    subtitle: str(block, 'subtitle'),
    options: options,
    answerId: str(block, 'answerId'),
  };
  return view;
}

function emptyView(kind: string, tier: string): BlockView {
  const view: BlockView = {
    tier: tier, kind: kind, text: '', lines: [], steps: [], ask: null, choice: null,
    title: '', activity: false, attachment: null,
  };
  return view;
}

/** Classify one raw block into its render view; an unknown kind is always a T3 placeholder. */
export function blockView(block: Record<string, Object>): BlockView {
  const kind = str(block, 'kind');
  if (kind === 'text' || kind === 'meta') {
    const view = emptyView(kind, TIER_FULL);
    view.text = str(block, 'text');
    return view;
  }
  if (kind === 'progress' || kind === 'thinking') {
    const view = emptyView(kind, TIER_FULL);
    view.text = str(block, 'text');
    view.activity = block['activity'] === true;
    return view;
  }
  if (kind === 'card') {
    const view = emptyView(kind, TIER_FULL);
    const raw = block['lines'];
    if (Array.isArray(raw)) {
      for (const item of raw as Object[]) {
        if (item !== null && typeof item === 'object' && !Array.isArray(item)) {
          const line = item as Record<string, Object>;
          const row: BlockLine = { k: str(line, 'k'), v: str(line, 'v') };
          view.lines.push(row);
        }
      }
    }
    return view;
  }
  if (kind === 'steps') {
    const view = emptyView(kind, TIER_FULL);
    const raw = block['steps'];
    if (Array.isArray(raw)) {
      for (const item of raw as Object[]) {
        if (item !== null && typeof item === 'object' && !Array.isArray(item)) {
          const step = item as Record<string, Object>;
          const count = step['count'];
          const row: BlockStep = {
            label: str(step, 'label'),
            count: typeof count === 'number' ? count as number : 1,
          };
          view.steps.push(row);
        }
      }
    }
    return view;
  }
  if (kind === 'routine_event') {
    const view = emptyView(kind, TIER_FULL);
    view.title = str(block, 'name');
    view.text = str(block, 'change');
    return view;
  }
  if (kind === 'ask') {
    const ask = askView(block);
    // A card this device cannot answer still shows what the bot asks; one that says nothing is
    // the placeholder.
    if (ask !== null && (ask.answerable || ask.answered || ask.text)) {
      const view = emptyView(kind, TIER_FULL);
      view.ask = ask;
      view.text = ask.text;
      return view;
    }
    return emptyView(kind, TIER_PLACEHOLDER);
  }
  if (kind === 'choice') {
    const view = emptyView(kind, TIER_FULL);
    view.choice = choiceView(block);
    return view;
  }
  if (kind === 'computer') {
    if (typeof block['state'] !== 'string') return emptyView(kind, TIER_PLACEHOLDER);
    const view = emptyView(kind, TIER_FULL);
    const computer: ComputerBlockView = { state: str(block, 'state'), text: str(block, 'text') };
    view.computer = computer;
    view.text = computer.text;
    return view;
  }
  if (kind === 'handoff' || kind === 'channel_message') {
    const view = emptyView(kind, TIER_TEXT);
    view.text = str(block, 'text');
    if (kind === 'channel_message') {
      view.title = str(block, 'fromLabel');
    }
    return view;
  }
  if (kind === 'bot_message_sent') {
    const view = emptyView(kind, TIER_TEXT);
    view.title = str(block, 'toBotName');
    view.text = str(block, 'text');
    return view;
  }
  if (kind === 'bot_message_received') {
    const view = emptyView(kind, TIER_TEXT);
    view.title = str(block, 'fromBotName');
    view.text = str(block, 'text');
    return view;
  }
  if (kind === 'voice_call') {
    const view = emptyView(kind, TIER_TEXT);
    view.title = str(block, 'title');
    view.text = str(block, 'farewell');
    return view;
  }
  if (kind === 'subagent') {
    const view = emptyView(kind, TIER_TEXT);
    view.title = str(block, 'name');
    const result = str(block, 'result');
    const progress = str(block, 'progress');
    view.text = str(block, 'task');
    if (result || progress) {
      view.text = `${view.text}\n${result || progress}`;
    }
    return view;
  }
  if (kind === 'cloud_agent') {
    const view = emptyView(kind, TIER_TEXT);
    view.title = str(block, 'title');
    view.text = str(block, 'status');
    return view;
  }
  if (kind === 'image' || kind === 'file') {
    const artifactId = str(block, 'artifactId');
    const view = emptyView(kind, TIER_ATTACHMENT);
    const attachment: AttachmentView = {
      kind: kind,
      artifactId: artifactId,
      name: str(block, 'name'),
      mimeType: str(block, 'mimeType'),
      size: typeof block['size'] === 'number' ? block['size'] as number : -1,
    };
    view.attachment = attachment;
    return view;
  }
  if (kind === 'app_connect') {
    const provider = str(block, 'provider');
    const name = str(block, 'name');
    const status = str(block, 'status');
    const logo = block['logo'];
    if (provider && name && typeof block['description'] === 'string'
      && (status === 'pending' || status === 'connected') && (logo === null || typeof logo === 'string')) {
      const view = emptyView(kind, TIER_FULL);
      const card: AppConnectBlockView = {
        kind: kind, organizationConnectionId: str(block, 'organizationConnectionId'),
        accountParentId: str(block, 'accountParentId'), accountServerId: str(block, 'accountServerId'),
        connectorId: str(block, 'connectorId'), provider: provider, name: name,
        description: str(block, 'description'), logo: typeof logo === 'string' ? logo as string : null, status: status,
      };
      view.appConnect = card;
      return view;
    }
    return emptyView(kind, TIER_PLACEHOLDER);
  }
  if (kind === 'mcp_approval') {
    const name = str(block, 'name');
    const serverId = str(block, 'serverId');
    const transport = str(block, 'transport');
    const endpointValue = block['endpoint'];
    const status = str(block, 'status') || 'pending';
    if (name && serverId && transport && typeof block['needsOAuth'] === 'boolean'
      && (endpointValue === null || typeof endpointValue === 'string')
      && (status === 'pending' || status === 'connected' || status === 'dismissed')) {
      const view = emptyView(kind, TIER_FULL);
      const mcp: McpApprovalView = {
        name: name, serverId: serverId, transport: transport,
        endpoint: typeof endpointValue === 'string' ? endpointValue as string : '',
        needsOAuth: block['needsOAuth'] as boolean, status: status,
      };
      view.mcp = mcp;
      return view;
    }
    return emptyView(kind, TIER_PLACEHOLDER);
  }
  if (kind === 'feedback_receipt') {
    const view = emptyView(kind, TIER_FULL);
    view.text = str(block, 'description');
    // k carries the report kind (bug | feedback) for the renderer's title; v the receipt id.
    const receipt: BlockLine = { k: str(block, 'reportKind'), v: str(block, 'reportId') };
    view.lines.push(receipt);
    return view;
  }
  if (kind === 'page') {
    const pageId = str(block, 'pageId');
    const title = str(block, 'title');
    const versionValue = block['version'];
    const version = typeof versionValue === 'number' ? versionValue as number : -1;
    if (pageId && !pageId.includes('\u0000') && title && title.length <= 200 && version > 0 && Number.isInteger(version)) {
      const view = emptyView(kind, TIER_FULL);
      const page: PageBlockView = { pageId: pageId, version: version, title: title };
      view.page = page;
      view.title = title;
      return view;
    }
    return emptyView(kind, TIER_PLACEHOLDER);
  }
  // Everything else — chart, app, import_setup, skill_draft, tool_question,
  // call_request, child_bot, connect, delivery, and any UNKNOWN kind.
  return emptyView(kind || 'unknown', TIER_PLACEHOLDER);
}

/**
 * A block that says what the bot is doing rather than what it says: its reasoning, its tool steps
 * and its status lines (core isToolActivityBlock). The bubble leaves them out; the working row
 * under the messages speaks for them.
 */
export function isQuietView(view: BlockView): boolean {
  return view.kind === 'thinking' || view.kind === 'steps' || (view.kind === 'progress' && view.activity);
}

/** The message's visible blocks (delivery messages are hidden whole by the caller). */
export function messageBlockViews(blocks: Record<string, Object>[]): BlockView[] {
  const views: BlockView[] = [];
  for (const block of blocks) {
    views.push(blockView(block));
  }
  return views;
}

/**
 * Whether a message's blocks draw nothing at all: no block, only lines whose text and title are
 * still empty, only quiet blocks (the working row speaks for those), or only choice cards that
 * were dismissed (a dismissed card renders nothing). The transcript drops such a row instead of
 * leaving a blank one.
 */
export function drawsNothing(blocks: Record<string, Object>[]): boolean {
  return messageBlockViews(blocks).every((view: BlockView): boolean =>
    isQuietView(view) || (view.text.trim() === '' && view.title === ''
      && view.tier !== TIER_PLACEHOLDER && view.kind !== 'feedback_receipt'
      && view.attachment === null && view.mcp === undefined && view.appConnect === undefined && view.computer === undefined && view.ask === null && view.lines.length === 0
      && view.steps.length === 0
      && (view.choice === null || view.choice.answerId === DISMISSED_CHOICE_ANSWER_ID)));
}
