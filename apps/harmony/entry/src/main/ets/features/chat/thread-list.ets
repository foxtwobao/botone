// What the thread's list area draws (ThreadPage): one transcript row, the unread divider, the row
// that loads earlier history, the working row under the newest message, and the button that floats
// over the list to bring it back to its end. The page hands these what they draw with and hears
// back what the reader chose.
import { curves, LengthMetrics } from '@kit.ArkUI';
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { t } from '../../i18n/i18n';
import { app } from '../../app/app-state';
import { ChatAvatar } from '../../uikit/avatar';
import type { LiveMessage, ThreadMember } from '../../thread/thread-snapshot';
import type { BubbleColors } from '../../thread/bot-bubble-colors';
import { daySeparatorLabel, ThreadRow } from '../../stores/thread-store';
import { MessageBubble } from './MessageBubble';
import { FailedSendBubble } from './failed-send-bubble';

@ComponentV2
export struct ThreadRowView {
  @Param row: ThreadRow = new ThreadRow();
  /** The row continues the same sender's previous row. */
  @Param continued: boolean = false;
  @Param highlighted: boolean = false;
  @Event onOpenPage: (pageId: string, title: string) => void = (_pageId: string, _title: string): void => {};
  @Param busy: boolean = false;
  @Param members: ThreadMember[] = [];
  @Param computerActive: boolean = false;
  @Param fallbackAuthor: string = '';
  @Param botId: string = '';
  @Param groupId: string = '';
  @Param canReply: boolean = false;
  @Param canRetry: boolean = true;
  @Param readOnly: boolean = false;
  @Param showSender: boolean = false;
  /** The message this row's message answers, when the transcript holds it. */
  @Param parent: LiveMessage | null = null;
  /** What your own bubbles wear in this chat: the bot's color in its own chat, else the neutral
   *  one (null). */
  @Param userBubble: BubbleColors | null = null;
  @Event onSpeak: (message: LiveMessage) => void = (_message: LiveMessage): void => {};
  @Event onReply: (message: LiveMessage) => void = (_message: LiveMessage): void => {};
  @Event onQuote: (message: LiveMessage, excerpt: string) => void =
    (_message: LiveMessage, _excerpt: string): void => {};
  @Event onJumpTo: (messageId: string) => void = (_messageId: string): void => {};
  @Event onAnswer: (message: LiveMessage, answer: string) => Promise<boolean> =
    (_message: LiveMessage, _answer: string): Promise<boolean> => Promise.resolve(false);
  @Event onOpenApprovals: () => void = (): void => {};
  @Event onOpenComputer: (botId: string, name: string) => void = (_botId: string, _name: string): void => {};
  @Event onRetry: (nonce: string) => void = (_nonce: string): void => {};
  @Event onSendAsFile: (nonce: string) => void = (_nonce: string): void => {};
  @Event onDelete: (nonce: string) => void = (_nonce: string): void => {};
  @Event onAddModel: () => void = (): void => {};

  @Builder
  daySeparator(label: string) {
    Text(label)
      .fontSize(typeScale.caption.fontSize)
      .fontColor(appearance.tokens().faintForeground)
      .width('100%')
      .textAlign(TextAlign.Center)
      .padding({ top: 12, bottom: 6 })
  }

  @Builder
  bubble() {
    MessageBubble({
      message: this.row.message,
      parent: this.parent,
      busy: this.busy,
      members: this.members,
      computerActive: this.computerActive,
      meId: app.me?.userId ?? '',
      fallbackAuthor: this.fallbackAuthor,
      botId: this.botId,
      groupId: this.groupId,
      canReply: this.canReply,
      readOnly: this.readOnly,
      showSender: this.showSender,
      continued: this.continued,
      userBubble: this.userBubble,
      onSpeak: (message: LiveMessage): void => { this.onSpeak(message); },
      onReply: (message: LiveMessage): void => { this.onReply(message); },
      onQuote: (message: LiveMessage, excerpt: string): void => { this.onQuote(message, excerpt); },
      onJumpTo: (messageId: string): void => { this.onJumpTo(messageId); },
      onAnswer: (message: LiveMessage, answer: string): Promise<boolean> => this.onAnswer(message, answer),
      onOpenApprovals: (): void => { this.onOpenApprovals(); },
      onOpenComputer: (botId: string, name: string): void => { this.onOpenComputer(botId, name); },
      onOpenPage: (pageId: string, title: string): void => {
        this.onOpenPage(pageId, title);
      },
    })
  }

  build() {
    if (this.row.type === 'day') {
      // The label resolves here (build-time t()), never baked into the row: a hot locale switch
      // re-renders separators in the new language.
      this.daySeparator(daySeparatorLabel(this.row.dayAt, Date.now()))
    } else if (this.row.type === 'unread') {
      UnreadDivider({ afterSeparator: this.row.afterSeparator })
    } else if (this.row.type === 'failed' && this.row.entry !== null) {
      FailedSendBubble({
        entry: this.row.entry,
        // No model is configured yet: retrying cannot help, connecting one can (mobile's
        // failed-send bubble offers Add model in that case).
        needsModel: app.me !== null && app.me.needsModel,
        canRetry: this.canRetry,
        userBubble: this.userBubble,
        onRetry: (): void => {
          this.onRetry(this.row.entry!.record.nonce);
        },
        onSendAsFile: (): void => {
          this.onSendAsFile(this.row.entry!.record.nonce);
        },
        onDelete: (): void => {
          this.onDelete(this.row.entry!.record.nonce);
        },
        onAddModel: (): void => {
          this.onAddModel();
        },
      })
    } else {
      if (this.highlighted) {
        Column() { this.bubble() }
          .id('thread-highlight').backgroundColor(appearance.tokens().accent)
          .borderRadius(12)
      } else {
        this.bubble()
      }
    }
  }
}

/** Marks where the messages the user hadn't seen yet begin (mobile UnreadDivider). */
@ComponentV2
export struct UnreadDivider {
  /** A day separator sits right above it: that row's own spacing is the gap, so none is added. */
  @Param afterSeparator: boolean = false;

  build() {
    Row({ space: 10 }) {
      Row()
        .layoutWeight(1)
        .height(1)
        .backgroundColor(appearance.tokens().unread)
        .opacity(0.5)
      Text(t('New'))
        .fontSize(typeScale.footnote.fontSize)
        .fontWeight(600)
        .letterSpacing(0.5)
        .textCase(TextCase.UpperCase)
        .fontColor(appearance.tokens().unread)
        .accessibilityLevel('no')
      Row()
        .layoutWeight(1)
        .height(1)
        .backgroundColor(appearance.tokens().unread)
        .opacity(0.5)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: this.afterSeparator ? 0 : 14, bottom: 8 })
    .accessibilityText(t('New messages'))
  }
}

/** The way back into older history: the list's first row while older pages exist (mobile's list
 *  header). It scrolls with the rows, so nothing it does moves a message. */
@ComponentV2
export struct LoadOlderRow {
  @Param loading: boolean = false;
  @Event onLoad: () => void = (): void => {};

  build() {
    Row() {
      if (this.loading) {
        LoadingProgress()
          .width(20)
          .height(20)
          .color(appearance.tokens().mutedForeground)
      } else {
        Text(t('Load earlier messages'))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().link)
      }
    }
    .width('100%')
    .height(40)
    .justifyContent(FlexAlign.Center)
    .onClick((): void => {
      this.onLoad();
    })
  }
}

/** The row a history prepend holds on to, and where it sits (vp from the list's top edge). */
export interface AnchorRow {
  key: string;
  y: number;
}

/** The first message on screen and where it sits, before rows land above it: the load-earlier
 *  row and a day separator are not rows to hold on to (older history goes in under the
 *  separator). Null when that message's row is not built. */
export function topRow(scroller: Scroller, rows: ThreadRow[], head: number, visibleStart: number): AnchorRow | null {
  for (let index = Math.max(visibleStart, head); index - head < rows.length; index += 1) {
    const row = rows[index - head];
    if (row.message === null) {
      continue;
    }
    try {
      return { key: row.key, y: scroller.getItemRect(index).y };
    } catch (err) {
      return null;
    }
  }
  return null;
}

/** Puts the list back on the row a history prepend held on to, now at `index` (a negative one is
 *  nowhere to go): START puts the row's top edge at the list's, minus the extra offset, so the row
 *  keeps the place it had. */
export function holdRow(scroller: Scroller, anchor: AnchorRow | null, index: number): void {
  if (anchor !== null && index >= 0) {
    scroller.scrollToIndex(index, false, ScrollAlign.START, { extraOffset: LengthMetrics.vp(-anchor.y) });
  }
}

/** One pass of the glint and how much of the line's width it covers (mobile ShimmerText). */
const SWEEP_MS = 1400;
const BAND = 0.6;
const SLICES: number[] = [0.2, 0.45, 0.7, 0.9, 1, 0.9, 0.7, 0.45, 0.2];

/**
 * The working row's words: muted, with a brighter band sweeping across them. The band is the same
 * line in the foreground color seen through narrow windows that fade in toward its middle, as
 * mobile draws it without a gradient mask.
 */
@ComponentV2
struct ShimmerLabel {
  @Param label: string = '';
  /** The line's size, and how far along its pass the band is (0..1). */
  @Local lineWidth: number = 0;
  @Local lineHeight: number = 0;
  @Local progress: number = 0;
  private started: boolean = false;

  /** Where slice `index` of the band sits: it starts just off the leading edge, ends past the
   *  trailing one. */
  private left(index: number): number {
    return -this.lineWidth * BAND + this.progress * this.lineWidth * (1 + BAND)
      + index * this.lineWidth * BAND / SLICES.length;
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Text(this.label)
        .fontSize(typeScale.secondary.fontSize)
        .fontColor(appearance.tokens().mutedForeground)
        .maxLines(1)
        .onAreaChange((_oldValue: Area, newValue: Area): void => {
          this.lineWidth = newValue.width as number;
          this.lineHeight = newValue.height as number;
          if (!this.started && this.lineWidth > 0) {
            // The windows exist by now, so setting the far end starts the sweep from the near one.
            this.started = true;
            this.progress = 1;
          }
        })
      ForEach(SLICES, (opacity: number, index: number): void => {
        Row() {
          Text(this.label)
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().foreground)
            .maxLines(1)
            .width(this.lineWidth)
            .translate({ x: -this.left(index) })
            .animation({ duration: SWEEP_MS, curve: Curve.Linear, iterations: -1 })
        }
        .width(this.lineWidth * BAND / SLICES.length)
        .height(this.lineHeight)
        .clip(true)
        .opacity(opacity)
        .position({ x: this.left(index), y: 0 })
        .animation({ duration: SWEEP_MS, curve: Curve.Linear, iterations: -1 })
        .accessibilityLevel('no')
      }, (opacity: number, index: number): string => `${index}`)
    }
  }
}

/**
 * The bot at the end of the chat while it works: its avatar and what it is doing (mobile's
 * ThreadWorkingFooter / ActivityMark). It fades in over 260ms, its avatar springs in, and it
 * fades out the same way when the run ends.
 */
@ComponentV2
export struct WorkingFooter {
  /** The bot whose run is working, by name. */
  @Param name: string = '';
  /** Its identity color. */
  @Param color: string = '';
  @Param label: string = '';
  /** The row has been laid out; a reader at the end of the list is brought down to it. */
  @Event onShow: () => void = (): void => {};
  @Local shown: boolean = false;

  build() {
    Row({ space: 8 }) {
      ChatAvatar({ kind: 'bot', name: this.name, color: this.color, diameter: 28 })
        .scale({ x: this.shown ? 1 : 0, y: this.shown ? 1 : 0 })
        // A small, friendly overshoot as the avatar grows in (mobile's MARK_SPRING: 480ms, 0.6).
        .animation({ duration: 480, curve: curves.springMotion(0.48, 0.6) })
      ShimmerLabel({ label: this.label })
    }
    .width('100%')
    .height(40)
    .margin({ top: 12 })
    .padding({ left: 16, right: 16 })
    .opacity(this.shown ? 1 : 0)
    .animation({ duration: 260, curve: Curve.EaseOut })
    .transition(TransitionEffect.OPACITY.animation({ duration: 260 }))
    .accessibilityText(`${t('{name} is working', { 'name': this.name })}. ${this.label}`)
    .onAppear((): void => {
      this.shown = true;
      this.onShow();
    })
  }
}

/** The one control for both ways of being away from the end: rows above the newest ones, or the
 *  newest ones out of the loaded window. It floats over the list. */
@ComponentV2
export struct JumpToLatest {
  @Event onJump: () => void = (): void => {};

  build() {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph($r('sys.symbol.chevron_down'))
        .fontSize('20vp')
        .fontColor([appearance.tokens().foreground])
    }
    .id('thread-jump')
    .width(44)
    .height(44)
    .margin({ right: 16, bottom: 12 })
    .backgroundColor(appearance.tokens().glassFill)
    .borderWidth(1)
    .borderColor(appearance.tokens().glassStroke)
    .shadow({ radius: 8, offsetY: 2, color: appearance.tokens().overlay })
    .accessibilityText(t('Jump to latest'))
    .onClick((): void => {
      this.onJump();
    })
  }
}
