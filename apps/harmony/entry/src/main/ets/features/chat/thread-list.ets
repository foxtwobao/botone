// What the thread's list area draws (ThreadPage): one transcript row, the row that loads earlier
// history, the tail that waits for a run's first words, and the button that floats over the list
// to bring it back to its end. The page hands these what they draw with and hears back what the
// reader chose.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { t } from '../../i18n/i18n';
import { app } from '../../app/app-state';
import type { LiveMessage, ThreadMember } from '../../thread/thread-snapshot';
import { daySeparatorLabel, ThreadRow } from '../../stores/thread-store';
import { MessageBubble } from './MessageBubble';
import { FailedSendBubble } from './failed-send-bubble';

@ComponentV2
export struct ThreadRowView {
  @Param row: ThreadRow = new ThreadRow();
  /** The row continues the same sender's previous row. */
  @Param continued: boolean = false;
  @Param busy: boolean = false;
  @Param members: ThreadMember[] = [];
  @Param fallbackAuthor: string = '';
  @Param botId: string = '';
  @Param groupId: string = '';
  @Param canReply: boolean = false;
  @Param showSender: boolean = false;
  /** The message this row's message answers, when the transcript holds it. */
  @Param parent: LiveMessage | null = null;
  @Event onSpeak: (message: LiveMessage) => void = (_message: LiveMessage): void => {};
  @Event onReply: (message: LiveMessage) => void = (_message: LiveMessage): void => {};
  @Event onQuote: (message: LiveMessage, excerpt: string) => void =
    (_message: LiveMessage, _excerpt: string): void => {};
  @Event onJumpTo: (messageId: string) => void = (_messageId: string): void => {};
  @Event onAnswer: (message: LiveMessage, answer: string) => void =
    (_message: LiveMessage, _answer: string): void => {};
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

  build() {
    if (this.row.type === 'day') {
      // The label resolves here (build-time t()), never baked into the row: a hot locale switch
      // re-renders separators in the new language.
      this.daySeparator(daySeparatorLabel(this.row.dayAt, Date.now()))
    } else if (this.row.type === 'failed' && this.row.entry !== null) {
      FailedSendBubble({
        entry: this.row.entry,
        // No model is configured yet: retrying cannot help, connecting one can (mobile's
        // failed-send bubble offers Add model in that case).
        needsModel: app.me !== null && app.me.needsModel,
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
      MessageBubble({
        message: this.row.message,
        parent: this.parent,
        busy: this.busy,
        members: this.members,
        meId: app.me?.userId ?? '',
        fallbackAuthor: this.fallbackAuthor,
        botId: this.botId,
        groupId: this.groupId,
        canReply: this.canReply,
        showSender: this.showSender,
        continued: this.continued,
        onSpeak: (message: LiveMessage): void => {
          this.onSpeak(message);
        },
        onReply: (message: LiveMessage): void => {
          this.onReply(message);
        },
        onQuote: (message: LiveMessage, excerpt: string): void => {
          this.onQuote(message, excerpt);
        },
        onJumpTo: (messageId: string): void => {
          this.onJumpTo(messageId);
        },
        onAnswer: (message: LiveMessage, answer: string): void => {
          this.onAnswer(message, answer);
        },
      })
    }
  }
}

/** The way back into older history, shown while the list is at its top. */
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
    .justifyContent(FlexAlign.Center)
    .padding(10)
    .onClick((): void => {
      this.onLoad();
    })
  }
}

/** The tail that waits for the run's first words. It is shorter than the band the floating button
 *  sits in, so the last message still counts as at the end while it shows. */
@ComponentV2
export struct TypingTail {
  /** The bot whose run is working, by name; empty when none is. */
  @Param workingName: string = '';

  build() {
    Row() {
      LoadingProgress()
        .width(20)
        .height(20)
        .color(appearance.tokens().mutedForeground)
    }
    .width('100%')
    .padding({ left: 30, top: 14, bottom: 14 })
    .accessibilityText(this.workingName !== ''
      ? t('{name} is working', { 'name': this.workingName }) : t('Sending…'))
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
