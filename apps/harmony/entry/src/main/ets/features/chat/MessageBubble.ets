// One transcript message (M5): the bot's markdown tree rendered as the mobile bubble renders it
// (headings, lists, quotes, fenced code with copy, links, spoilers as plain text), the user's
// plain-text bubble with @Name mentions and links, the reply line above both, the long-press menu
// (select text, copy, copy code), and the select-text sheet. Row-level
// rendering: a changed message re-renders alone (the store's row key carries content).
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { t } from '../../i18n/i18n';
import type { LiveMessage, ThreadMember } from '../../thread/thread-snapshot';
import { isQuietView, messageBlockViews, TIER_ATTACHMENT } from '../../thread/block-view';
import type { BlockView, AttachmentView } from '../../thread/block-view';
import { isPageOriginReply, messageMenu, otherAuthor, previewMessageText, replyLabel } from '../../thread/message-text';
import type { MessageLike, MessageMenu, ReplyAttachment, ReplyPreview } from '../../thread/message-text';
import { userMentionTargets } from '../../thread/message-mentions';
import type { MemberLike, UserMentionTarget } from '../../thread/message-mentions';
import { ChatAvatar } from '../../uikit/avatar';
import { speechFromBlocks } from '../../voice/speech-text';
import { QuoteSheet } from './quote-sheet';
import { UserText } from './bubble-markdown';
import { BlockContent, StreamCaret } from './bubble-blocks';
import { isLiveRow } from '../../thread/thread-window';
import type { BubbleColors } from '../../thread/bot-bubble-colors';
import { putClipboard } from './bubble-clipboard';
import { ArtifactImage } from './media-attachments';

/** A block that is a surface of its own, drawn beside the message's bubble rather than in it
 *  (mobile draws its cards outside the text card the same way). */
function isCardView(view: BlockView): boolean {
  return view.tier === TIER_ATTACHMENT || view.kind === 'ask' || view.kind === 'choice'
    || view.kind === 'computer' || view.kind === 'page';
}

/** The row's space above it: tight under the same sender's previous row, open otherwise. */
function rowGap(continued: boolean): number {
  return continued ? 6 : 14;
}

/* ------------------------------- the bubble ------------------------------- */

/**
 * The reply line above a message: who and what it answers. A parent the transcript has not loaded
 * names nobody and cannot be jumped to. Mobile draws the parent's attachment before it; no
 * artifact surface here yet.
 */
@ComponentV2
struct ReplyLine {
  @Param author: string = '';
  @Param text: string = '';
  @Param unavailable: boolean = false;
  @Param attachment: ReplyAttachment | null = null;
  @Param botId: string = '';
  @Param groupId: string = '';
  /** A reply under the person's own message hugs the right edge, as the message does. */
  @Param alignEnd: boolean = false;
  @Event onJump: () => void = (): void => {};

  build() {
    Row({ space: 4 }) {
      if (this.attachment?.kind === 'image' && this.attachment.artifactId && this.attachment.mimeType) {
        ArtifactImage({ reference: { botId: this.botId, groupId: this.groupId,
          artifactId: this.attachment.artifactId, mimeType: this.attachment.mimeType },
          thumbnail: true, thumbnailId: 'reply-attachment' })
      }
      if (!this.unavailable) {
        SymbolGlyph($r('sys.symbol.arrowshape_turn_up_left'))
          .fontSize('12vp')
          .fontColor([appearance.tokens().mutedForeground])
          .accessibilityLevel('no')
      }
      Text(this.unavailable ? t('Original message unavailable') : `${this.author}: ${this.text}`)
        .fontSize(typeScale.caption.fontSize)
        .fontColor(appearance.tokens().mutedForeground)
        .maxLines(1)
        .textAlign(this.alignEnd ? TextAlign.End : TextAlign.Start)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(this.alignEnd ? 0 : 1)
        .constraintSize({ maxWidth: this.alignEnd ? '78%' : '100%' })
    }
    .width('100%')
    .padding(this.alignEnd ? { left: 16, right: 16 } : { left: 16, right: 48 })
    .alignItems(VerticalAlign.Center)
    .justifyContent(this.alignEnd ? FlexAlign.End : FlexAlign.Start)
    .margin({ bottom: 6 })
    .onClick((): void => {
      if (!this.unavailable) {
        this.onJump();
      }
    })
  }
}

/** The select-text sheet: the message's text, selectable, with a Done row to close. */
@ComponentV2
struct SelectTextSheet {
  @Param text: string = '';
  @Event onClose: () => void = (): void => {};

  build() {
    Column() {
      Row() {
        Blank()
        Button(t('Done'))
          .height(36)
          .backgroundColor(appearance.tokens().card)
          .fontColor(appearance.tokens().link)
          .onClick((): void => {
            this.onClose();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10, bottom: 6 })
      Scroll() {
        Text(this.text)
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().foreground)
          .copyOption(CopyOptions.LocalDevice)
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 24 })
      }
      .layoutWeight(1)
      .align(Alignment.Start)
    }
    .width('100%')
    .height('70%')
    .backgroundColor(appearance.tokens().background)
  }
}

/** What the reply line shows of a message's parent. */
interface ReplyParts {
  author: string;
  text: string;
  unavailable: boolean;
}

/** Who wrote a message that is not the viewer's own. */
interface Speaker {
  name: string;
  /** 'bot' | 'user': the avatar's kind. */
  kind: string;
  /** A bot's identity color; empty for a person. */
  color: string;
}

@ComponentV2
export struct MessageBubble {
  @Param message: LiveMessage | null = null;
  @Param busy: boolean = false;
  @Param members: ThreadMember[] = [];
  @Param computerActive: boolean = false;
  @Param meId: string = '';
  @Param fallbackAuthor: string = '';
  /** The thread's own target, so attachment downloads carry the authorized botId/groupId. */
  @Param botId: string = '';
  @Param groupId: string = '';
  @Param canReply: boolean = false;
  @Param readOnly: boolean = false;
  /** The chat names its bots (a group, other people in it, or several bots): the page's rule. */
  @Param showSender: boolean = false;
  /** The row continues the same sender's previous row: no label, and a tight space above it. */
  @Param continued: boolean = false;
  /** The message this one answers, when the transcript holds it: its text stands in until the
   *  server's preview arrives, and it names an author the preview leaves out. */
  @Param parent: LiveMessage | null = null;
  /** What your own bubbles wear in this chat: the bot's color in its own chat, else the neutral
   *  one (null). */
  @Param userBubble: BubbleColors | null = null;
  @Event onAnswer: (message: LiveMessage, answer: string) => Promise<boolean> =
    (_message: LiveMessage, _answer: string): Promise<boolean> => Promise.resolve(false);
  @Event onOpenApprovals: () => void = (): void => {};
  @Event onOpenComputer: (botId: string, name: string) => void = (_botId: string, _name: string): void => {};
  @Event onOpenPage: (pageId: string, title: string) => void = (_pageId: string, _title: string): void => {};
  @Event onJumpTo: (messageId: string) => void = (_messageId: string): void => {};
  /** M6: the Reply menu entry hands the message to the composer's reply flow. */
  @Event onReply: (message: LiveMessage) => void = (_message: LiveMessage): void => {};
  /** M7: the Speak menu entry reads the chat aloud from this message on. */
  @Event onSpeak: (message: LiveMessage) => void = (_message: LiveMessage): void => {};
  /** B1: the Quote sheet's confirmed excerpt, for the composer's reply line. */
  @Event onQuote: (message: LiveMessage, excerpt: string) => void =
    (_message: LiveMessage, _excerpt: string): void => {};
  /** Which sheet the long-press menu opened: ArkUI's bindSheet is one slot per node, so one
   *  sheet holds either panel and its kind picks the content. */
  @Local sheetKind: string = 'none';
  /** The menu of the message shown, found once per change of that message: finding it parses. */
  @Computed
  get menu(): MessageMenu {
    const message = this.message;
    if (message === null) {
      return { select: false, copyCode: false, copyText: '', selectText: '', quote: false, code: '' };
    }
    const like: MessageLike = { id: message.id, role: message.role, blocks: message.blocks };
    return messageMenu(like);
  }

  /** The message's blocks as render views, found once per message. */
  @Computed
  get views(): BlockView[] {
    return this.message === null ? [] : messageBlockViews(this.message.blocks);
  }

  /** What the bubble draws: every block but the quiet ones, which the working row speaks for. */
  @Computed
  get shown(): BlockView[] {
    return this.views.filter((view: BlockView): boolean => !isQuietView(view));
  }

  /** Every picture in this message, in block order, for the image viewer's pager. */
  @Computed
  get attachments(): AttachmentView[] {
    return this.shown.filter((view: BlockView): boolean => view.tier === TIER_ATTACHMENT
      && view.attachment !== null).map((view: BlockView): AttachmentView => view.attachment!);
  }

  /** The reply's words are still streaming: the row is the open run's and its last drawn block is
   *  the answer's text, not a status line. */
  @Computed
  get streaming(): boolean {
    const message = this.message;
    if (message === null || !isLiveRow(message)) {
      return false;
    }
    const last = this.shown[this.shown.length - 1];
    return last !== undefined && (last.kind === 'text' || (last.kind === 'progress' && !last.activity));
  }

  /** The viewer's own message: the only kind that sits on the right (mobile's outgoing). */
  @Computed
  get own(): boolean {
    const message = this.message;
    return message !== null && message.role === 'user'
      && otherAuthor(message.author, this.meId === '' ? undefined : this.meId) === undefined;
  }

  /** Who wrote the message, when it is not the viewer: another person, or the bot. */
  @Computed
  get speaker(): Speaker | null {
    const message = this.message;
    if (message === null || this.own) {
      return null;
    }
    if (message.role === 'user') {
      const name = message.author?.['name'];
      const person: Speaker = { name: typeof name === 'string' ? name as string : '', kind: 'user', color: '' };
      return person;
    }
    const member = this.members.find((candidate: ThreadMember): boolean => candidate.botId === message.botId);
    const bot: Speaker = {
      name: member !== undefined && member.name.trim() !== '' ? member.name
        : (this.fallbackAuthor !== '' ? this.fallbackAuthor : t('Bot')),
      kind: 'bot',
      color: member?.color ?? '',
    };
    return bot;
  }

  /** Whether the row names its sender: someone else wrote it or the chat names its bots, and the
   *  row does not continue the same sender's previous row. */
  @Computed
  get labelled(): boolean {
    const message = this.message;
    if (message === null || this.continued || this.speaker === null || this.speaker.name === '') {
      return false;
    }
    return message.role === 'user' || this.showSender;
  }

  /** The wire's reply metadata narrowed to the shape the rules read. */
  private previewOf(message: LiveMessage): ReplyPreview | null {
    const raw = message.replyPreview;
    if (raw === undefined || raw === null) {
      return null;
    }
    const out: ReplyPreview = { page: raw['page'] === true };
    if (typeof raw['text'] === 'string') {
      out.text = raw['text'] as string;
    }
    if (typeof raw['role'] === 'string') {
      out.role = raw['role'] as string;
    }
    if (typeof raw['botId'] === 'string') {
      out.botId = raw['botId'] as string;
    }
    if (raw['author'] !== null && typeof raw['author'] === 'object' && !Array.isArray(raw['author'] as Object)) {
      out.author = raw['author'] as Record<string, Object>;
    }
    const attachment = raw['attachment'];
    if (attachment !== null && typeof attachment === 'object' && !Array.isArray(attachment as Object)) {
      const record = attachment as Record<string, Object>;
      const view: ReplyAttachment = {
        kind: typeof record['kind'] === 'string' ? record['kind'] as string : '',
        name: '',
      };
      if (typeof record['name'] === 'string') {
        view.name = record['name'] as string;
      }
      if (typeof record['artifactId'] === 'string') {
        view.artifactId = record['artifactId'] as string;
      }
      if (typeof record['mimeType'] === 'string') {
        view.mimeType = record['mimeType'] as string;
      }
      out.attachment = view;
    }
    return out;
  }

  /** The reply line's words, found once per change of what they depend on: the build reads them
   *  more than once, and a parent's preview parses the parent. */
  @Computed
  get reply(): ReplyParts | null {
    const message = this.message;
    return message === null ? null : this.replyParts(message);
  }

  private replyParts(message: LiveMessage): ReplyParts | null {
    if (!message.replyToMessageId && message.replyQuote === undefined) {
      return null;
    }
    const preview = this.previewOf(message);
    if (isPageOriginReply({ replyQuote: message.replyQuote, replyPreview: preview })) {
      return null;
    }
    const unavailable = preview === null || !message.replyToMessageId;
    const previewText = preview !== null && typeof preview.text === 'string' ? preview.text : '';
    const parent = this.parent;
    const parentText = parent === null ? undefined
      : previewMessageText({ id: parent.id, role: parent.role, blocks: parent.blocks },
        { photo: t('Photo'), attachment: t('Attachment'), message: t('Message') });
    const text = replyLabel(message.replyQuote,
      previewText || (preview?.attachment ? undefined : parentText),
      preview?.attachment ?? null,
      { photo: t('Photo'), attachment: t('Attachment') });
    return { author: this.replyAuthor(preview), text: text, unavailable: unavailable };
  }

  /** Who the parent speaks for: its preview says, else the parent itself. */
  private replyAuthor(preview: ReplyPreview | null): string {
    const parent = this.parent;
    const role = preview?.role ?? (parent !== null ? parent.role : undefined);
    if (role === 'user') {
      const author = preview?.author ?? (parent !== null ? parent.author : null);
      const other = otherAuthor(author, this.meId === '' ? undefined : this.meId);
      return other !== undefined && typeof other['name'] === 'string' ? other['name'] as string : t('You');
    }
    const botId = preview?.botId ?? (parent !== null ? parent.botId : undefined);
    const member = this.members.find((candidate: ThreadMember): boolean => candidate.botId === botId);
    if (member !== undefined && member.name.trim() !== '') {
      return member.name;
    }
    return this.fallbackAuthor !== '' ? this.fallbackAuthor : t('Bot');
  }

  private targetsOf(text: string): UserMentionTarget[] {
    if (this.members.length === 0) {
      return [];
    }
    const likes: MemberLike[] = this.members.map((member: ThreadMember): MemberLike => {
      const like: MemberLike = { botId: member.botId, name: member.name, color: member.color };
      return like;
    });
    return userMentionTargets(likes, text);
  }

  /** Who wrote the row: a small avatar and the name, above the bubble (mobile's SpeakerLabel). */
  @Builder
  senderLabel() {
    Row({ space: 6 }) {
      ChatAvatar({
        kind: this.speaker!.kind, name: this.speaker!.name, color: this.speaker!.color, diameter: 24,
      })
      Text(this.speaker!.name)
        .fontSize(typeScale.footnote.fontSize)
        .fontWeight(FontWeight.Medium)
        .fontColor(appearance.tokens().mutedForeground)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .margin({ bottom: 2 })
  }

  private computerTarget(message: LiveMessage): string {
    return message.botId ?? (this.groupId ? '' : this.botId);
  }

  /** One block: a person's plain text keeps its mentions and links, a bot's goes through markdown. */
  @Builder
  blockContent(message: LiveMessage, view: BlockView, color: string) {
    if (message.role === 'user' && (view.kind === 'text' || view.kind === 'progress')) {
      UserText({
        text: view.text,
        targets: this.targetsOf(view.text),
        fontSize: typeScale.body.fontSize,
        color: color,
      })
    } else {
      BlockContent({
        view: view,
        botMessage: message.role !== 'user',
        color: color,
        busy: this.busy,
        readOnly: this.readOnly,
        active: message.runId !== undefined,
        computerActive: this.computerActive,
        botId: view.kind === 'computer' ? this.computerTarget(message) : this.botId,
        groupId: this.groupId,
        gallery: this.attachments,
        messageId: message.id,
        threadId: message.threadId,
        runId: message.runId ?? '',
        onOpenComputer: (): void => {
          this.onOpenComputer(this.computerTarget(message), this.speaker?.name ?? (this.fallbackAuthor || t('Bot')));
        },
        onAnswer: (answer: string): Promise<boolean> => {
          return message.role === 'bot' ? this.onAnswer(message, answer) : Promise.resolve(false);
        },
        onOpenApprovals: (): void => { this.onOpenApprovals(); },
        onOpenPage: (pageId: string, title: string): void => { this.onOpenPage(pageId, title); },
      })
    }
  }

  @Builder
  bodyOf(message: LiveMessage) {
    // Each bubble sits in a lane of a definite width: a percentage width inside a bubble that only
    // has a maximum resolves against the whole row, not against the bubble, and runs out of it.
    // The bubble itself has no width, so it still hugs short text.
    if (this.own) {
      Row() {
        Blank()
        Column() {
          Column({ space: 8 }) {
            ForEach(this.shown, (view: BlockView, index: number): void => {
              this.blockContent(message, view,
                this.userBubble?.foreground ?? appearance.tokens().chatUserForeground)
            }, (view: BlockView, index: number): string => `${index}:${view.kind}:${view.text}`)
          }
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .backgroundColor(this.userBubble?.background ?? appearance.tokens().chatUser)
          .borderRadius(20)
        }
        .width('82%')
        .alignItems(HorizontalAlign.End)
      }
      .width('100%')
      .padding({ left: 16, right: 16 })
    } else {
      Column({ space: 4 }) {
        if (this.labelled) {
          this.senderLabel()
        }
        if (this.shown.some((view: BlockView): boolean => !isCardView(view))) {
          Column() {
            // The cursor sits over the bubble's bottom-right corner, clear of its padding, where
            // the web app puts it at the end of the streaming block.
            Stack({ alignContent: Alignment.BottomEnd }) {
              Column({ space: 8 }) {
                ForEach(this.shown.filter((view: BlockView): boolean => !isCardView(view)),
                  (view: BlockView, index: number): void => {
                    this.blockContent(message, view, appearance.tokens().foreground)
                  }, (view: BlockView, index: number): string => `${index}:${view.kind}:${view.text}`)
              }
              .alignItems(HorizontalAlign.Start)
              .padding({ left: 14, right: 14, top: 12, bottom: 12 })
              .backgroundColor(appearance.tokens().muted)
              .borderRadius(20)
              if (this.streaming) {
                StreamCaret().margin({ right: 14, bottom: 16 })
              }
            }
          }
          .width('90%')
          .alignItems(HorizontalAlign.Start)
        }
        ForEach(this.shown.filter((view: BlockView): boolean => isCardView(view)),
          (view: BlockView, index: number): void => {
            this.blockContent(message, view, appearance.tokens().foreground)
          }, (view: BlockView, index: number): string => `${index}:${view.kind}:${view.text}`)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 16, right: 16 })
    }
  }

  build() {
    if (this.message !== null) {
      Column() {
        // The line's parts are read here, not passed through a builder: a builder keeps the
        // values it was first built with, and these change (a parent loads, the language changes).
        if (this.reply !== null) {
          ReplyLine({
            author: this.reply!.author,
            text: this.reply!.text,
            unavailable: this.reply!.unavailable,
            attachment: this.previewOf(this.message!)?.attachment ?? null,
            botId: this.botId, groupId: this.groupId,
            alignEnd: this.own,
            onJump: (): void => {
              const parentId = this.message?.replyToMessageId;
              if (parentId !== undefined) {
                this.onJumpTo(parentId);
              }
            },
          })
        }
        this.bodyOf(this.message!)
      }
      .padding({ top: rowGap(this.continued) })
      .bindContextMenu(this.menuBuilder(), ResponseType.LongPress)
      .bindSheet(this.sheetKind !== 'none', this.messageSheet(), {
        height: SheetSize.MEDIUM,
        showClose: false,
        onWillDismiss: (action: DismissSheetAction): void => {
          this.sheetKind = 'none';
          action.dismiss();
        },
      })
    }
  }

  @Builder
  messageSheet() {
    if (this.sheetKind === 'quote') {
      QuoteSheet({
        message: this.message,
        onCancel: (): void => {
          this.sheetKind = 'none';
        },
        onQuote: (excerpt: string): void => {
          this.sheetKind = 'none';
          if (this.message !== null) {
            this.onQuote(this.message, excerpt);
          }
        },
      })
    } else {
      SelectTextSheet({
        text: this.menu.selectText,
        onClose: (): void => {
          this.sheetKind = 'none';
        },
      })
    }
  }

  /** The mobile menu's subset, in its order. */
  @Builder
  menuBuilder() {
    Menu() {
      // A row of the open run has no id the server would accept as a parent; the message that
      // replaces it does, even before a refresh gives it its seq (mobile canSwipeToReply).
      if (this.canReply && this.message !== null && !isLiveRow(this.message)) {
        MenuItem({ content: t('Reply') })
          .onClick((): void => {
            if (this.message !== null) {
              this.onReply(this.message);
            }
          })
        if (this.menu.quote) {
          MenuItem({ content: t('Cite') })
            .onClick((): void => {
              this.sheetKind = 'quote';
            })
        }
      }
      if (this.message !== null && this.message.role === 'bot'
        && speechFromBlocks(this.message.blocks)) {
        MenuItem({ content: t('Speak message') })
          .onClick((): void => {
            if (this.message !== null) {
              this.onSpeak(this.message);
            }
          })
      }
      if (this.menu.select) {
        MenuItem({ content: t('Select text') })
          .onClick((): void => {
            this.sheetKind = 'select';
          })
      }
      MenuItem({ content: t('Copy') })
        .onClick((): void => {
          if (this.menu.copyText !== '') {
            void putClipboard(this.menu.copyText);
          }
        })
      if (this.menu.copyCode) {
        MenuItem({ content: t('Copy code') })
          .onClick((): void => {
            void putClipboard(this.menu.code);
          })
      }
    }
    .backgroundColor(appearance.tokens().popover)
    .borderRadius(16)
    .fontColor(appearance.tokens().popoverForeground)
  }
}
