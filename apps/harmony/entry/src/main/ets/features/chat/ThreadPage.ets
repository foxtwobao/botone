// ThreadPage (design §6.5/§7.2 M3): the open chat. List + LazyForEach over the store's rows
// (day separators, message bubbles, the live progress bubble), history paging on top-reach,
// the composer with send/retry, stop while a run works, ask answers through the same consent
// gate, and markRead on open/foreground/new-message. The screen expresses intent; the store and
// stream own orchestration. Copy reuses catalog msgids; the one placeholder string is centralized.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ListSource } from '../../uikit/list-source';
import { currentLocale, t } from '../../i18n/i18n';
import { KeyboardAvoidMode } from '@kit.ArkUI';
import type { common } from '@kit.AbilityKit';
import { currentScope } from '../../query/query-cache';
import { selectedSpaceId, subscribeSession, subscribeSpaceSelection } from '../../net/session';
import { currentApiBase } from '../../net/server-store';
import { saveLastBotId } from '../../net/last-bot';
import { attachmentMaxBytes, attachmentMaxCount } from '../../thread/attachments';
import { importAttachmentSources, pickAttachmentSources, removeTemporaryFile,
  type AttachmentSource, type DraftAttachment } from '../../thread/attachment-files';
import { capturePhoto } from '../../thread/camera-capture';
import { THREAD_MESSAGE_TEXT_MAX_LENGTH } from '../../thread/thread-send';
import { app } from '../../app/app-state';
import { readSavedInbox } from '../inbox/saved-chats';
import { ThreadStore, ThreadRow, unreadRow } from '../../stores/thread-store';
import { outbox } from '../../outbox/outbox';
import type { Outbox } from '../../outbox/outbox';
import { RosterHolder } from '../../realtime/roster-holder';
import { installConsentDialog } from './consent-dialog';
import { speechFromBlocks } from '../../voice/speech-text';
import { nextAutoSpeakAction } from '../../voice/auto-speak';
import { speakQueue, speakText, type SpeechQueueItem } from '../../voice/speech';
import { resolveBotColor } from '../../uikit/avatar';
import { rosterStore } from '../../stores/roster-store';
import { foreground } from '../../realtime/foreground';
import { AnswerFinish } from './answer-haptic';
import { errorText } from '../../net/errors';
import { drawsNothing } from '../../thread/block-view';
import { otherAuthor, sameSender, shouldShowBotSenderName } from '../../thread/message-text';
import { isAtBottom } from '../../thread/thread-window';
import type { ShareContent } from '../../thread/incoming-share';
import type { ThreadRoute } from './thread-route';
import { answerThreadWrite, runThreadWrite, threadInteractions } from './thread-write-gate';
import { ComposerBar } from './composer-bar';
import { pageReply } from '../pages/page-review-rules';
import { holdRow, JumpToLatest, LoadOlderRow, ThreadRowView, topRow, WorkingFooter } from './thread-list';
import { unreadDividerMessageId } from '../../thread/unread-divider';
import { chatUserBubbleColors, type BubbleColors } from '../../thread/bot-bubble-colors';
import { isComposingProgress, liveActivityLine, modelRetryLabel, workingLabel } from '../../thread/working-label';
import type { LiveMessage, ThreadMember } from '../../thread/thread-snapshot';
import { rosterChatTitle, type InboxRow } from '../../stores/roster-projection';
import { chatModelStore } from '../../stores/chat-model-store';
import { thinkingLevelLabel } from '../models/ui/model-controls';
import { cancelFocusPrompt, focusPromptThreadActive } from '../../thread/focus-prompt';
import { ThreadRunError } from './thread-run-error';
import { ThreadHeaderActions } from './ThreadHeaderActions';
import { jumpToThreadMessage, landThreadAtLatest, scrollThreadToLatest, threadMessageIndex,
  threadParent } from './thread-navigation';

/** The band at the foot of the list the floating button sits in (44) with its margin (12). The
 *  transcript counts as at its end while the last row's bottom edge is above it, so the button
 *  only appears once the last row is clear of it and never covers a row. */
const BOTTOM_SLACK = 56;
/** The floating button's scroll to the end, in vp per second. */
const JUMP_VELOCITY = 2400;

@ComponentV2
export struct ThreadPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param botId: string = '';
  @Param groupId: string = '';
  @Param title: string = '';
  @Param route: ThreadRoute | null = null;
  @Local store: ThreadStore = new ThreadStore();
  @Local source: ListSource<ThreadRow> = new ListSource<ThreadRow>([]);
  /** The chat's unsent messages (B3); its revision drives the row source reload. */
  @Local outboxQueue: Outbox = outbox;
  @Local draft: string = '';
  @Local attachments: DraftAttachment[] = [];
  @Local attachmentNotice: string = '';
  @Local picking: boolean = false;
  private active: boolean = false;
  private scope: string = '';
  /** The Space this chat was opened in (A2): the route's, or the one selected at open. */
  private sourceSpace: string = '';
  private offSession: (() => void) | null = null;
  private offSpace: (() => void) | null = null;
  /** M6: the parent whose id the next send carries. Kept on failure for a safe retry. */
  @Local replyTarget: LiveMessage | null = null;
  /** B1: the excerpt the quote sheet confirmed for that parent; empty on a plain reply. */
  @Local replyQuote: string = '';
  /** Send was tapped while the microphone was open; it sends once the words are in. */
  @Local sendAfterDictation: boolean = false;
  @Local voiceNotice: string = '';
  @Local voiceNoticeAction: boolean = false;
  private autoSpokenBotId: string | null = null;
  private autoSpokenMessageId: string | null = null;
  private holder: RosterHolder = new RosterHolder();
  private shownOnce: boolean = false;

  @Monitor('store.sentRevision')
  onSent(): void {
    this.clearDraft();
    // A taller composer (attachments, progress) shrinks the list while the send runs, which turns
    // "at the bottom" off without a scroll. A sender lands on the message they just sent.
    this.atBottom = true;
    this.scroller.scrollEdge(Edge.Bottom);
  }

  /** A send failed but was parked on disk: the composer releases its draft, the bubble replaces
   *  it (the M3 refill row goes — the bubble is the retry surface now). */
  @Monitor('store.outboxRevision')
  onParked(): void {
    this.clearDraft();
    // The outbox's own change came while the attempt still owned its nonce, which hid its
    // record; the attempt has settled, so the bubble joins the rows now.
    this.reloadSource();
    this.atBottom = true;
    this.scroller.scrollEdge(Edge.Bottom);
  }

  /** The outbox's entries changed (park, retry outcome, delete): re-join the row source. */
  @Monitor('outboxQueue.revision')
  onOutboxChanged(): void {
    this.reloadSource();
  }

  @Computed
  get isReadOnly(): boolean { return this.store.readOnly; }

  @Computed
  get canSend(): boolean {
    return !this.picking && !this.store.send.pending && (!!this.draft.trim() || this.attachments.length > 0);
  }

  @Computed
  get room(): number {
    return Math.max(0, attachmentMaxCount(app.me) - this.attachments.length);
  }

  /** The chat is loaded and has nothing to show: no row at all, not even an unsent one. */
  @Computed
  get empty(): boolean {
    return !this.store.loading && !this.store.offline && this.store.error === '' && this.shownCount === 0;
  }

  /** Whether the transcript names the bot behind each message (mobile shouldShowBotSenderName). */
  @Computed
  get showBotSender(): boolean {
    const messages = this.store.snapshot?.messages ?? [];
    const meId = app.me?.userId ? app.me.userId : undefined;
    const bots: (string | undefined)[] = [];
    let others = false;
    for (const message of messages) {
      if (message.role === 'bot') {
        bots.push(message.botId);
      } else if (otherAuthor(message.author, meId) !== undefined) {
        others = true;
      }
    }
    return shouldShowBotSenderName(this.groupId !== '', others, bots);
  }

  private offChanges: (() => void) | null = null;
  private offForeground: (() => void) | null = null;
  private offConsent: (() => void) | null = null;
  private scroller: Scroller = new Scroller();
  /** The transcript is scrolled to its end, so a new row keeps it there (the floating button
   *  shows while this is false or the newest messages are out of the window). */
  @Local atBottom: boolean = true;
  /** How many rows the list shows; zero once loaded is the empty state. */
  @Local shownCount: number = 0;
  /** The first and last index on screen (onScrollIndex), read when the bottom is checked. */
  private visibleStart: number = 0;
  private visibleEnd: number = 0;
  /** List items the list has before the rows: the load-earlier row, while older pages exist. */
  private renderedHead: number = 0;
  private listHeight: number = 0;
  /** The transcript has not been laid out with its rows yet: that first layout lands at its end,
   *  once the rows have their places (a scroll asked for before that has nothing to aim at). */
  private landAtBottom: boolean = true;
  /** The list's height is still changing (the keyboard rising or hiding, the composer growing). */
  private settleTimer: number = -1;
  /** The rows the list was last given, with the keys it was given them under. */
  private shown: ThreadRow[] = [];
  /** Keys of the rows that continue the same sender's previous row. */
  private continued: Set<string> = new Set<string>();
  private lastHighlight: string = '';

  aboutToAppear(): void {
    this.active = true;
    this.landAtBottom = !this.route?.messageId;
    this.atBottom = this.landAtBottom;
    // The keyboard shrinks this page instead of lifting it: the title stays, the list gives up
    // the height, and a reader part-way up keeps the row they were on.
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    this.scope = currentScope();
    this.sourceSpace = this.route?.spaceId ?? selectedSpaceId();
    if (this.botId) {
      focusPromptThreadActive(this.botId);
      void saveLastBotId(this.botId, this.sourceSpace, app.me?.userId ?? '', currentApiBase());
    } else {
      cancelFocusPrompt();
    }
    this.offSession = subscribeSession((): void => this.sessionChanged());
    this.offSpace = subscribeSpaceSelection((): void => this.sessionChanged());
    this.offConsent = installConsentDialog();
    this.offChanges = this.store.subscribeChanges((): void => {
      const target = this.store.highlightMessageId !== this.lastHighlight ? this.store.highlightMessageId : '';
      this.reloadSource();
      const index = target ? threadMessageIndex(this.shown, target) : -1;
      if (index >= 0) {
        this.atBottom = false;
        this.landAtBottom = false;
        this.scroller.scrollToIndex(index + this.renderedHead, false, ScrollAlign.CENTER);
      }
      if (this.landAtBottom && this.shownCount > 0 && this.visibleEnd > 0) this.landAtBottom = landThreadAtLatest(this.landAtBottom,
        this.store.awayFromLatest, (): void => { this.scroller.scrollEdge(Edge.Bottom); });
      if (this.atBottom && !this.landAtBottom) {
        this.scroller.scrollEdge(Edge.Bottom);
      }
      this.autoSpeak();
      this.finish.settle(this.store.working(), this.active, this.store.snapshot?.run?.status);
    });
    this.offForeground = foreground.subscribe((): void => {
      this.autoSpeak();
    });
    this.store.open(this.botId, this.groupId, app.me?.userId ?? readSavedInbox()?.me.userId ?? '',
      this.route?.messageId ?? '', this.route?.readOnly === true, this.route?.threadId);
    if (this.botId) void chatModelStore.load(this.botId, this.sourceSpace);
    this.store.setVisible(true);
    this.reloadSource();
    this.holder.start();
  }

  aboutToDisappear(): void {
    this.active = false;
    if (this.botId) cancelFocusPrompt(this.botId);
    if (this.settleTimer >= 0) {
      clearTimeout(this.settleTimer);
      this.settleTimer = -1;
    }
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.OFFSET);
    this.offSession?.();
    this.offSpace?.();
    this.offForeground?.();
    this.offForeground = null;
    this.voiceNotice = '';
    this.clearDraft();
    this.store.setVisible(false);
    this.store.close();
    this.offChanges?.();
    this.offChanges = null;
    this.offConsent?.();
    this.offConsent = null;
    this.holder.stop();
  }

  private clearDraft(): void {
    for (const item of this.attachments) {
      // A parked send's files belong to the outbox record now (the composer gave them up); only
      // drafts still living in the cache are temporary.
      if (!this.outboxQueue.owns(item.path)) {
        removeTemporaryFile(item.path);
      }
    }
    this.attachments = [];
    this.draft = '';
    if (this.route) this.route.pageRef = undefined;
    this.replyTarget = null;
    this.replyQuote = '';
    this.attachmentNotice = '';
    this.sendAfterDictation = false;
  }

  /** The transcript rows plus this chat's unsent bubbles at the end (B3: the failed rows join
   *  here, never in projectRows — that stays the pure function the fixtures pin). The unread
   *  divider joins them the same way. */
  private reloadSource(): void {
    const highlightChanged = this.lastHighlight !== this.store.highlightMessageId;
    this.lastHighlight = this.store.highlightMessageId;
    const rows: ThreadRow[] = [];
    const continued: Set<string> = new Set<string>();
    // The divider sits above the first message new to the reader, among the rows that are shown.
    const visible: LiveMessage[] = this.store.rows
      .filter((row: ThreadRow): boolean => row.message !== null && !drawsNothing(row.message.blocks))
      .map((row: ThreadRow): LiveMessage => row.message as LiveMessage);
    const unreadId = unreadDividerMessageId(visible, this.store.readSeq, this.store.olderCursor,
      app.me?.userId);
    let day: ThreadRow | null = null;
    let previous: LiveMessage | null = null;
    for (const row of this.store.rows) {
      if (row.type === 'day') {
        // A separator is kept only when a row that draws something follows it.
        day = row;
        previous = null;
        continue;
      }
      const message = row.message;
      // A message that draws nothing leaves no row (mobile drops it the same way). A live row
      // with nothing to draw goes too: the typing indicator at the tail stands in for it until
      // its first words arrive.
      if (message === null || drawsNothing(message.blocks)) {
        continue;
      }
      if (day !== null) {
        rows.push(day);
      }
      if (message.id === unreadId) {
        // A row of its own, so it never moves a message; the message below it names its sender
        // again, like one after a day separator.
        rows.push(unreadRow(message.id, day !== null));
        previous = null;
      }
      day = null;
      if (previous !== null && sameSender(previous, message)) {
        continued.add(row.key);
      }
      previous = message;
      rows.push(row);
    }
    if (!this.isReadOnly) for (const entry of this.outboxQueue.entriesFor(this.botId, this.groupId,
      this.store.activeNonce(), this.sourceSpace)) {
      const row = new ThreadRow();
      row.type = 'failed';
      row.entry = entry;
      row.key = `failed:${entry.record.nonce}:${entry.record.state}:${entry.record.imageConfirmation ? 'img' : ''}:${entry.busy ? 'busy' : ''}`;
      rows.push(row);
    }
    this.shownCount = rows.length;
    // The rows' own keys, and where the row the list already has first sits in the new list:
    // older history, and a divider that landed in it, go above the rows on screen.
    const was = this.shown;
    const before = was.map((row: ThreadRow): string => row.key);
    const hadHead = this.renderedHead;
    this.shown = rows;
    this.continued = continued;
    this.renderedHead = this.store.olderCursor !== null ? 1 : 0;
    const after = rows.map((row: ThreadRow): string => row.key);
    // The lengths too: a row gone from the end leaves a prefix that matches every key.
    if (after.length === before.length && after.every((key: string, index: number): boolean => key === before[index])) {
      // Nothing a row draws has changed: reload only when the highlight itself changed.
      if (highlightChanged) this.source.reload(rows);
      return;
    }
    // Where the rows the list already has begin to differ from the new ones: older history lands
    // there, under a day separator the two share. Anything else is a reload.
    const at = before.findIndex((key: string, index: number): boolean => key !== after[index]);
    const moved = at < 0 ? -1 : after.indexOf(before[at]);
    // A capped page can evict either end. Replace the source and keep the visible row anchored.
    const prepend = moved > at && before.length + moved - at === after.length;
    const paging = this.store.loadingOlder || this.store.loadingNewer;
    const anchor = !highlightChanged && (prepend || paging)
      ? topRow(this.scroller, was, hadHead, this.visibleStart) : null;
    if (highlightChanged || !prepend) {
      this.source.reload(rows);
    } else {
      this.source.insert(at, rows.slice(at, moved));
      for (let index = at + 1; index < before.length; index += 1) {
        const next = moved + index - at;
        if (after[next] !== before[index]) this.source.change(next, rows[next]);
      }
    }
    const held = anchor === null ? -1 : after.indexOf(anchor.key);
    holdRow(this.scroller, anchor, held < 0 ? -1 : held + this.renderedHead);
  }

  /** The key a row is rendered under: its content, and whether it hides its sender label. */
  private rowKey(row: ThreadRow): string {
    const key = this.continued.has(row.key) ? `${row.key}|c` : row.key;
    return row.message?.id === this.store.highlightMessageId && this.store.highlightMessageId !== '' ? `${key}|h` : key;
  }

  /** Re-reads whether the transcript is at its end: the last row's bottom edge against the
   *  band the floating button sits in. */
  private trackBottom(): void {
    if (this.settleTimer >= 0) {
      // The list is still changing height: where the last row ends says nothing until it has
      // settled, and the reader's place is kept meanwhile.
      return;
    }
    const last = this.shown.length - 1 + this.renderedHead;
    if (this.listHeight > 0) {
      try {
        const rect = this.scroller.getItemRect(last);
        if (rect.height <= 0) {
          // The last row is not built: a list that starts to change height drops it before it
          // reports the new height, and a reader who scrolled away was already known not to be at
          // the end. Without a rect there is nothing to learn, so the answer stays.
          return;
        }
        this.atBottom = isAtBottom(rect.y + rect.height, this.listHeight, BOTTOM_SLACK, this.visibleStart <= this.renderedHead);
        return;
      } catch (err) {
        // No rect at all: the index decides.
      }
    }
    this.atBottom = this.visibleEnd >= last;
  }

  /** The working row under the newest message: the bot's avatar and what it is doing. It stands
   *  while the run works and steps aside once the reply's own words are being written, unless a
   *  retry needs saying (mobile's workingBots). */
  private footer(): boolean {
    if (!this.store.working()) {
      return false;
    }
    const messages = this.store.snapshot?.messages ?? [];
    return !messages.some((message: LiveMessage): boolean => isComposingProgress(message))
      || modelRetryLabel(liveActivityLine(messages), Date.now(), currentLocale()) !== null;
  }

  /** What the working row says: a retry or a status line when one shows, else the last tool step,
   *  else that the bot is thinking. */
  private footerLabel(): string {
    const label = workingLabel(this.store.snapshot?.messages ?? [], '', Date.now(), currentLocale());
    return label.msgid === '' ? label.text : t(label.msgid, label.values);
  }

  /** The list's height has settled. A reader who was at the end is brought back to it; the list
   *  reports that scroll with the rows where they were, so the bottom is read again once it has
   *  landed. */
  private settleList(): void {
    if (this.atBottom) {
      this.scroller.scrollEdge(Edge.Bottom);
    }
    this.settleTimer = setTimeout((): void => {
      this.settleTimer = -1;
      this.trackBottom();
    }, 200);
  }

  /** The bot whose run is working, by name: the title itself in a 1:1 chat, a member's in a
   *  group; empty when no run is working or a group's working bot is not one of its members. */
  private currentTitle(): string {
    return rosterChatTitle(rosterStore.rows, this.botId, this.groupId, this.title);
  }

  private onShown(): void {
    if (this.botId) focusPromptThreadActive(this.botId);
    else cancelFocusPrompt();
    if (this.shownOnce && this.active) {
      void rosterStore.load();
      this.store.refresh();
      if (this.botId) void chatModelStore.load(this.botId, this.sourceSpace);
    }
    const share = this.route?.share;
    if (share !== undefined) {
      if (this.route?.pageRef) { this.replyTarget = null; this.replyQuote = ''; }
      this.route!.share = undefined;
      this.draft = this.draft && this.route?.pageRef ? `${this.draft}\n\n${share.text}` : share.text;
      if (share.files.length) void this.importShare(share);
    }
    this.shownOnce = true;
  }

  private workingName(): string {
    if (!this.store.working()) {
      return '';
    }
    if (!this.groupId) {
      return this.currentTitle();
    }
    const run = this.store.snapshot?.run;
    const member = this.store.snapshot?.members
      ?.find((entry: ThreadMember): boolean => entry.botId === run?.botId);
    return member?.name.trim() ?? '';
  }

  /** The working bot's identity color: the thread bot's own in a 1:1 chat, its member's in a group. */
  private workingColor(): string {
    if (!this.groupId) {
      return this.botRow()?.color ?? '';
    }
    const run = this.store.snapshot?.run;
    return this.store.snapshot?.members
      ?.find((entry: ThreadMember): boolean => entry.botId === run?.botId)?.color ?? '';
  }

  /** What your own bubbles wear here: the bot's color in its own chat, the neutral one in a group
   *  (mobile's withUserBubble). */
  private userBubble(): BubbleColors | null {
    const bot = this.botRow();
    return !this.groupId && bot !== null ? chatUserBubbleColors(bot.color, bot.id) : null;
  }

  /** The bot's row as the inbox last painted it: its name, color and whether it reads aloud. */
  private botRow(): InboxRow | null {
    for (const row of rosterStore.rows) {
      if (row.kind === 'bot' && row.id === this.botId) {
        return row;
      }
    }
    return null;
  }

  private finish: AnswerFinish = new AnswerFinish();

  /** Reads a bot's finished reply aloud when it has auto-speak on and its chat is in front. */
  private autoSpeak(): void {
    if (!this.botId || this.groupId || !this.active) {
      return;
    }
    const bot = this.botRow();
    if (bot === null) {
      return;
    }
    const messages = this.store.snapshot?.messages ?? [];
    const decision = nextAutoSpeakAction({
      botId: bot.id,
      autoSpeak: bot.autoSpeak,
      callActive: false,
      focused: foreground.foreground,
      snapshotReady: this.store.snapshot?.botId === bot.id && this.store.connected,
      lastSpokenBotId: this.autoSpokenBotId,
      lastSpokenMessageId: this.autoSpokenMessageId,
      runStatus: this.store.snapshot?.run?.status,
      messages: messages,
    });
    if (decision.action === 'seed') {
      this.autoSpokenBotId = bot.id;
      this.autoSpokenMessageId = decision.messageId;
      return;
    }
    if (decision.action !== 'speak') {
      return;
    }
    this.autoSpokenBotId = bot.id;
    this.autoSpokenMessageId = decision.messageId;
    void speakText(decision.text, {
      botId: bot.id,
      speaker: { name: bot.name, color: resolveBotColor(bot.color) },
    }).catch((): void => undefined);
  }

  /** Reads the chat aloud from the message on, each bot reply in its speaker's voice. */
  private speakFromMessage(message: LiveMessage): void {
    const items: SpeechQueueItem[] = [];
    const seen = this.store.rows.findIndex((row: ThreadRow): boolean => row.message?.id === message.id);
    const from = seen >= 0 ? this.store.rows.slice(seen) : [{ message: message } as ThreadRow];
    for (const row of from) {
      const candidate = row.message;
      if (candidate === null || candidate.role !== 'bot') {
        continue;
      }
      const text = speechFromBlocks(candidate.blocks);
      if (!text) {
        continue;
      }
      const speakerBotId = candidate.botId ?? this.botId;
      const member = this.store.snapshot?.members
        ?.find((entry: ThreadMember): boolean => entry.botId === speakerBotId);
      const item: SpeechQueueItem = {
        text: text,
        botId: speakerBotId,
        messageId: candidate.id,
        speaker: {
          name: member?.name ?? this.title,
          color: resolveBotColor(member?.color ?? this.botRow()?.color ?? ''),
        },
      };
      items.push(item);
    }
    if (items.length === 0) {
      return;
    }
    void speakQueue(items).then((spoken: boolean): void => {
      if (!spoken) {
        this.voiceNotice = t('Add a voice provider in Voice settings.');
        this.voiceNoticeAction = true;
      }
    }, (err: Object): void => {
      this.voiceNotice = err instanceof Error && (err as Error).message
        ? (err as Error).message : t('Could not speak');
    });
  }

  private sessionChanged(): void {
    if (this.scope === currentScope()) {
      return;
    }
    // A switch that leaves this chat's Space selected keeps the page (A2); a change of session
    // or Space closes it, and the navigation behind it (the inbox) owns the screen again.
    if (this.sourceSpace !== '' && this.sourceSpace === selectedSpaceId()) {
      this.scope = currentScope();
      return;
    }
    this.store.close();
    this.clearDraft();
    this.stack.clear();
  }

  private async importShare(share: ShareContent): Promise<void> {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      this.attachmentNotice = t('Could not attach files');
      return;
    }
    this.picking = true;
    try {
      await this.addAttachments(context, share.files, false);
    } catch (err) {
      this.attachmentNotice = t('Could not attach files');
    } finally {
      this.picking = false;
    }
  }

  /** One attachment round from one source. A camera capture is its own single source: the photo
   *  the picker wrote into the sandbox draft, imported like any library photo, its capture file
   *  dropped once the import has read it. */
  private async pickFiles(source: 'photos' | 'files' | 'camera'): Promise<void> {
    if (this.room === 0 || this.picking || this.store.send.pending) {
      return;
    }
    this.picking = true;
    this.attachmentNotice = '';
    const scope = this.scope;
    let captured: AttachmentSource | null = null;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      captured = source === 'camera' ? await capturePhoto(context) : null;
      if (captured === null && source === 'camera') {
        return;
      }
      const sources: AttachmentSource[] = captured !== null ? [captured]
        : await pickAttachmentSources(context, source === 'photos', this.room);
      if (this.active && scope === currentScope()) {
        await this.addAttachments(context, sources, source !== 'files');
      }
    } catch (err) {
      if (this.active && scope === currentScope()) {
        this.attachmentNotice = t('Could not attach files');
      }
    } finally {
      if (captured !== null) {
        removeTemporaryFile(captured.uri);
      }
      this.picking = false;
    }
  }

  private async addAttachments(context: Context, sources: AttachmentSource[], photos: boolean): Promise<void> {
    const imported = await importAttachmentSources(context, sources, photos, this.attachments.length,
      attachmentMaxBytes(app.me), attachmentMaxCount(app.me));
    if (!this.active || currentScope() !== this.scope) {
      for (const item of imported.attachments) {
        removeTemporaryFile(item.path);
      }
      return;
    }
    if (imported.attachments.length) {
      this.store.resetAttempt();
      this.attachments = [...this.attachments, ...imported.attachments];
    }
    const values: Record<string, string | number> = {};
    values['items'] = imported.skipped.join(', ');
    this.attachmentNotice = imported.skipped.length ? t('Skipped {items}', values) : '';
  }

  private removeAttachment(path: string): void {
    if (!this.store.send.pending && !this.picking) {
      this.store.resetAttempt();
      this.attachments = this.attachments.filter((item: DraftAttachment): boolean => item.path !== path);
      removeTemporaryFile(path);
    }
  }

  private sendDraft(imagesAsFiles: boolean = false): void {
    if (this.isReadOnly || !this.canSend || this.scope !== currentScope()) {
      return;
    }
    const reply = pageReply(this.draft.trim(), this.store.snapshot?.messages ?? [], this.route?.pageRef, this.replyTarget?.id);
    if (reply.text.length > THREAD_MESSAGE_TEXT_MAX_LENGTH) {
      const values: Record<string, string | number> = {};
      values['limit'] = new Intl.NumberFormat(currentLocale()).format(THREAD_MESSAGE_TEXT_MAX_LENGTH);
      this.attachmentNotice = t('Messages can be up to {limit} characters.', values);
      return;
    }
    this.attachmentNotice = '';
    this.atBottom = true;
    this.store.sendDraft(reply.text, this.attachments, this.replyTarget?.id ?? reply.replyToMessageId ?? '',
      this.replyQuote, imagesAsFiles);
  }

  /** No model is configured yet: retrying the send cannot help; connecting one can (mobile's
   *  failed-send bubble offers Add model in that case). */
  private modelRequired(): boolean {
    return app.me !== null && app.me.needsModel;
  }

  private sendFailureLabel(): string {
    if (this.store.imageConfirmation) {
      return t('Send as file');
    }
    return this.modelRequired() ? t('Add model') : t('Retry');
  }

  private sendFailureTap(): void {
    if (this.store.imageConfirmation) {
      this.sendDraft(true);
      return;
    }
    if (this.modelRequired()) {
      this.stack.pushPathByName('models', null);
      return;
    }
    this.sendDraft(false);
  }

  @Builder
  rowEntry(row: ThreadRow) {
    ThreadRowView({
      row: row,
      continued: this.continued.has(row.key),
      busy: this.store.answer.pending,
      members: this.store.snapshot?.members ?? [], computerActive: row.message !== null && this.store.answerableComputerIds.has(row.message.id),
      fallbackAuthor: this.title,
      botId: this.botId,
      groupId: this.groupId,
      canReply: threadInteractions(this.isReadOnly, this.store.send.pending).canReply,
      canRetry: threadInteractions(this.isReadOnly, this.store.send.pending).canRetry,
      readOnly: this.isReadOnly,
      showSender: this.showBotSender,
      parent: threadParent(this.store.snapshot?.messages ?? [], row.message),
      highlighted: this.store.highlightMessageId !== '' && row.message?.id === this.store.highlightMessageId,
      userBubble: this.userBubble(),
      onSpeak: (message: LiveMessage): void => {
        this.speakFromMessage(message);
      },
      onReply: (message: LiveMessage): void => {
        if (!this.isReadOnly && !this.store.send.pending && this.scope === currentScope()) {
          this.store.resetAttempt();
          this.replyTarget = message;
          this.replyQuote = '';
        }
      },
      onQuote: (message: LiveMessage, excerpt: string): void => {
        if (!this.isReadOnly && !this.store.send.pending && this.scope === currentScope()) {
          this.store.resetAttempt();
          this.replyTarget = message;
          this.replyQuote = excerpt;
        }
      },
      onJumpTo: (messageId: string): void => {
        jumpToThreadMessage(this.store, this.shown, messageId);
      },
      onAnswer: async (message: LiveMessage, answer: string): Promise<boolean> => {
        return await answerThreadWrite(this.isReadOnly, async (): Promise<boolean> => {
          if (message.runId === undefined) {
            this.store.answer.error = t('This approval is no longer active.');
            return false;
          }
          const input: Record<string, Object> = {};
          input['runId'] = message.runId;
          input['messageId'] = message.id;
          input['answer'] = answer;
          return await this.store.answer.run(input);
        });
      },
      onOpenApprovals: (): void => {
        const route: ThreadRoute = { botId: '', groupId: '', title: '', spaceId: this.sourceSpace || undefined };
        this.stack.pushPathByName('approvals', route);
      },
      onOpenComputer: (botId: string, name: string): void => { if (botId) this.stack.pushPathByName('computer', { botId: botId, groupId: '', title: name, name: name, spaceId: this.sourceSpace || undefined } as ThreadRoute); },
      onOpenPage: (pageId: string, title: string): void => { if (!this.route?.readOnly) this.stack.pushPathByName('page', { botId: this.botId, groupId: this.groupId, title: title, pageId: pageId, spaceId: this.sourceSpace || undefined } as ThreadRoute); },
      onRetry: (nonce: string): void => {
        runThreadWrite(this.isReadOnly, (): void => { void this.outboxQueue.retry(nonce); });
      },
      onSendAsFile: (nonce: string): void => {
        runThreadWrite(this.isReadOnly, (): void => { void this.outboxQueue.sendAsFile(nonce); });
      },
      onDelete: (nonce: string): void => {
        this.outboxQueue.discard(nonce);
      },
      onAddModel: (): void => {
        this.stack.pushPathByName('models', null);
      },
    })
  }

  build() {
    NavDestination() {
      Column() {
      ThreadHeaderActions({
        stack: this.stack, botId: this.botId, groupId: this.groupId,
        title: this.currentTitle(), workingName: this.workingName(), botColor: this.botRow()?.color ?? '',
        sourceSpace: this.sourceSpace, route: this.route, store: this.store,
        onChanged: (): void => { this.reloadSource(); },
      })

      if (this.store.offline || this.store.error) {
        Row({ space: 8 }) {
          Text(this.store.offline ? t('Could not reach the server') : this.store.error)
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().warning)
            .layoutWeight(1)
          Text(t('Retry'))
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().link)
            .onClick((): void => {
              this.store.retry();
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 8 })
        .backgroundColor(appearance.tokens().card)
      }

      if (this.store.runError()) {
        ThreadRunError({ stack: this.stack, error: this.store.runError(), spaceId: this.sourceSpace || selectedSpaceId() })
      }

      if (this.store.loading && this.store.rows.length === 0) {
        Row() {
          LoadingProgress()
            .width(28)
            .height(28)
            .color(appearance.tokens().foreground)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.empty) {
        Column() {
          Text(t('No messages yet'))
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        Stack({ alignContent: Alignment.BottomEnd }) {
          List({ scroller: this.scroller, initialIndex: Math.max(0, threadMessageIndex(this.shown, this.lastHighlight) + this.renderedHead) }) {
            if (this.store.olderCursor !== null) {
              ListItem() {
                LoadOlderRow({ loading: this.store.loadingOlder, onLoad: (): void => { void this.store.loadOlder(); } })
              }
            }
            LazyForEach(this.source, (row: ThreadRow): void => {
              ListItem() {
                this.rowEntry(row)
              }
            }, (row: ThreadRow): string => this.rowKey(row))
            // The bot at work under the newest message. A reader at the end is brought down to it.
            if (this.footer()) {
              ListItem() {
                WorkingFooter({
                  name: this.workingName(),
                  color: this.workingColor(),
                  label: this.footerLabel(),
                  onShow: (): void => {
                    if (this.atBottom) {
                      this.scroller.scrollEdge(Edge.Bottom);
                    }
                  },
                })
              }
            }
          }
          .width('100%')
          .height('100%')
          .cachedCount(8)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          // With the newest messages out of the window the button stays at the end of the
          // loaded rows, so the rows get room to scroll clear of it.
          .contentEndOffset(this.store.awayFromLatest ? BOTTOM_SLACK : 0)
          .onScrollIndex((start: number, end: number): void => {
            this.visibleStart = start;
            this.visibleEnd = end;
            if (this.store.newerCursor !== null && end >= this.shownCount + this.renderedHead - Math.max(2, end - start)) {
              void this.store.loadNewer();
            }
            if (this.landAtBottom && this.shownCount > 0) {
              this.landAtBottom = false;
              this.atBottom = true;
              this.scroller.scrollEdge(Edge.Bottom);
              return;
            }
            this.trackBottom();
          })
          .onDidScroll((_offset: number, state: ScrollState): void => {
            if (state === ScrollState.Scroll && this.settleTimer >= 0) {
              // The reader took the list while its height was still settling: they chose their
              // place, so the settle must not bring them back to the end.
              this.atBottom = false;
            }
            this.trackBottom();
          })
          .onScrollStop((): void => {
            this.trackBottom();
          })
          .onReachStart((): void => {
            void this.store.loadOlder();
          })
          .onReachEnd((): void => { if (this.store.newerCursor !== null) void this.store.loadNewer(); })
          .onAreaChange((oldValue: Area, newValue: Area): void => {
            this.listHeight = newValue.height as number;
            if (this.settleTimer < 0 && newValue.height > oldValue.height) {
              // A taller list has its rows laid out against the new height already, while the
              // scroll report that came just before it was read against the old one.
              this.trackBottom();
            }
            // A shorter list (the keyboard above the composer) leaves the end out of sight, and
            // a scroll asked for while it is still shrinking is dropped along with the keyboard.
            // A reader who was at the end is brought back to it once the height has settled.
            if (this.settleTimer >= 0) {
              clearTimeout(this.settleTimer);
            }
            this.settleTimer = setTimeout((): void => {
              this.settleList();
            }, 200);
          })

          // One control for both ways of being away from the end: rows above the newest ones,
          // or the newest ones out of the loaded window. It floats over the list.
          if (this.store.awayFromLatest || !this.atBottom) {
            JumpToLatest({
              onJump: (): void => {
                this.atBottom = true;
                this.landAtBottom = scrollThreadToLatest(this.store, this.scroller, JUMP_VELOCITY);
              },
            })
          }
        }
        .width('100%')
        .layoutWeight(1)
      }

      if (!this.isReadOnly) {
      ComposerBar({
        draft: this.draft,
        attachments: this.attachments,
        attachmentNotice: this.attachmentNotice,
        picking: this.picking,
        room: this.room,
        replyTarget: this.replyTarget,
        replyQuote: this.replyQuote,
        members: this.store.snapshot?.members ?? [],
        title: this.currentTitle(),
        botId: this.botId,
        groupId: this.groupId,
        modelVisible: !!this.botId && chatModelStore.botId === this.botId && chatModelStore.chipVisible,
        modelLabel: chatModelStore.chipLabel,
        modelThinking: chatModelStore.chipThinking ? thinkingLevelLabel(chatModelStore.chipThinking) : '',
        sending: this.store.send.pending,
        working: this.store.working(),
        uploading: this.store.uploading,
        canSend: this.canSend,
        sendError: this.store.send.error,
        answerError: this.store.answer.error,
        failureLabel: this.sendFailureLabel(),
        voiceNotice: this.voiceNotice,
        voiceNoticeAction: this.voiceNoticeAction,
        sendAfterDictation: this.sendAfterDictation,
        onDraftChange: (value: string): void => { this.draft = value; if (!value && this.route) this.route.pageRef = undefined; },
        onEdit: (): void => { this.store.resetAttempt(); },
        onSend: (): void => { this.sendDraft(); },
        onStop: (): void => { const input: Record<string, Object> = {}; this.store.stop.run(input); },
        onCancelUpload: (): void => { this.store.cancelUpload(); },
        onPick: (source: 'photos' | 'files' | 'camera'): void => { void this.pickFiles(source); },
        onRemoveAttachment: (path: string): void => { this.removeAttachment(path); },
        onCloseReply: (): void => { this.store.resetAttempt(); this.replyTarget = null; this.replyQuote = ''; },
        onModelTap: (): void => {
          if (this.botId) {
            const route: ThreadRoute = {
              botId: this.botId, groupId: '', title: this.currentTitle(), spaceId: this.sourceSpace,
            };
            this.stack.pushPathByName('chatModel', route);
          }
        },
        onVoiceNotice: (message: string, openVoice: boolean): void => {
          if (message) {
            this.voiceNotice = message;
            this.voiceNoticeAction = openVoice;
          } else if (openVoice) {
            this.stack.pushPathByName('voice', null);
          }
        },
        onVoiceNoticeCleared: (): void => { this.voiceNotice = ''; },
        onOpenVoice: (): void => { this.stack.pushPathByName('voice', null); },
        onQueueSend: (): void => { this.sendAfterDictation = true; },
        onSendAfterDictation: (): void => {
          this.sendAfterDictation = false;
          if (this.canSend) {
            this.sendDraft();
          }
        },
        onFailureTap: (): void => { this.sendFailureTap(); },
      })
      }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .onShown((): void => { this.onShown(); })
  }
}
