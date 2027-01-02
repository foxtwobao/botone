// The chat's composer (ThreadPage's foot): the reply preview, the attachments and their notices,
// the dictation bar, and the message box with its attach, microphone and send/stop buttons. It
// draws what the page hands it and reports intent; the store, the outbox and the draft's
// lifecycle stay the page's.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { app } from '../../app/app-state';
import { devicePreferences } from '../settings/device/device-preferences';
import { hapticImpact } from '../settings/device/haptics';
import { cameraCaptureAvailable } from '../../thread/camera-capture';
import type { DraftAttachment } from '../../thread/attachment-files';
import type { LiveMessage, ThreadMember } from '../../thread/thread-snapshot';
import { DraftDictation } from '../../voice/draft-dictation';
import { ComposerAttachments, ComposerReplyPreview } from './composer-attachments';
import { ComposerDictation, DictationLevels, stopComposerDictation } from './composer-dictation';

/** The size of the composer's round buttons. */
const COMPOSER_CONTROL_SIZE = 46;

@ComponentV2
export struct ComposerBar {
  /** The draft's words; the page owns them (a send, a share and dictation all write them). */
  @Param draft: string = '';
  @Param attachments: DraftAttachment[] = [];
  @Param attachmentNotice: string = '';
  /** A picker or the camera is working: no second round, no send. */
  @Param picking: boolean = false;
  /** How many more attachments the account's limit leaves. */
  @Param room: number = 0;
  @Param replyTarget: LiveMessage | null = null;
  @Param replyQuote: string = '';
  @Param members: ThreadMember[] = [];
  @Param title: string = '';
  @Param botId: string = '';
  @Param groupId: string = '';
  /** B01: the current model chip, hidden by the account/device preference or a Space model lock. */
  @Param modelVisible: boolean = false;
  @Param modelLabel: string = '';
  @Param modelThinking: string = '';
  /** A send is in flight: the box and its buttons wait for it. */
  @Param sending: boolean = false;
  /** The bot is replying: the send button is Stop. */
  @Param working: boolean = false;
  /** Attachments uploaded so far while an upload runs: the send button cancels it. */
  @Param uploading: number = 0;
  @Param canSend: boolean = false;
  /** What the last send and the last answer failed with; each shows its row while it is set. */
  @Param sendError: string = '';
  @Param answerError: string = '';
  /** What the failed send's button offers: send as file, add a model, or retry. */
  @Param failureLabel: string = '';
  @Param voiceNotice: string = '';
  @Param voiceNoticeAction: boolean = false;
  /** Send was tapped while the microphone was open; it sends once the words are in. */
  @Param sendAfterDictation: boolean = false;

  @Event onDraftChange: (value: string) => void = (_value: string): void => {};
  /** The draft was changed by something other than typing: a new attempt. */
  @Event onEdit: () => void = (): void => {};
  @Event onSend: () => void = (): void => {};
  @Event onStop: () => void = (): void => {};
  @Event onCancelUpload: () => void = (): void => {};
  @Event onPick: (source: 'photos' | 'files' | 'camera') => void =
    (_source: 'photos' | 'files' | 'camera'): void => {};
  @Event onRemoveAttachment: (path: string) => void = (_path: string): void => {};
  @Event onCloseReply: () => void = (): void => {};
  @Event onModelTap: () => void = (): void => {};
  @Event onFailureTap: () => void = (): void => {};
  /** What the dictation controller reports to the notice row, and what it leaves to the screen. */
  @Event onVoiceNotice: (message: string, openVoice: boolean) => void =
    (_message: string, _openVoice: boolean): void => {};
  @Event onVoiceNoticeCleared: () => void = (): void => {};
  @Event onOpenVoice: () => void = (): void => {};
  /** Send was tapped while the microphone was open: it goes out when the words are in. */
  @Event onQueueSend: () => void = (): void => {};
  @Event onSendAfterDictation: () => void = (): void => {};

  /** The composer's dictation controller; the draft's merge rule lives in its DraftDictation. */
  @Local dictation: ComposerDictation = new ComposerDictation(
    (message: string, openVoice: boolean): void => {
      this.onVoiceNotice(message, openVoice);
    },
    (text: string, final: boolean): void => {
      this.showDictation(text, final);
    },
  );
  private merge: DraftDictation = new DraftDictation();

  aboutToDisappear(): void {
    this.merge.close();
    stopComposerDictation(this.dictation);
  }

  /** The words the microphone heard land in the draft by the composer's own merge rule. */
  private showDictation(words: string, final: boolean): void {
    const next = this.merge.show(this.draft, words, final);
    if (next !== null) {
      this.onEdit();
      this.onDraftChange(next);
    }
  }

  private toggleDictation(): void {
    if (this.dictation.status === 'idle') {
      this.merge.open(this.draft);
    }
    this.onVoiceNoticeCleared();
    this.dictation.toggle();
  }

  /** Drops the recording and the words it already put in the box. */
  private discardDictation(): void {
    if (this.merge.owns(this.draft)) {
      const base = this.merge.show(this.draft, '', false);
      if (base !== null) {
        this.onEdit();
        this.onDraftChange(base);
      }
    }
    this.merge.close();
    this.dictation.cancel();
  }

  /** Send during dictation stops it first and sends once its words are in. */
  private sendOrFinish(): void {
    // While the bot replies the composer's button is Stop; a return key or a dictation finish
    // must not queue a second send behind it.
    if (this.working) {
      return;
    }
    if (this.dictation.status !== 'idle') {
      this.dictation.finish((): void => {
        this.onQueueSend();
      });
      return;
    }
    hapticImpact();
    this.onSend();
  }

  /** When a hardware keyboard's Enter was pressed; the line break it inserts becomes a send. */
  private enterPressedAt: number = 0;

  private enterKeyDown(event: KeyEvent): void {
    if (event.type === KeyType.Down && (event.keyCode === 2054 || event.keyCode === 2119)) {
      this.enterPressedAt = Date.now();
    }
  }

  /** Enter sends when the switch is on and there is something to send; otherwise it starts a line. */
  private newlineBecomesSend(value: InsertValue): boolean {
    const fromEnter: boolean = value.insertValue === '\n' && Date.now() - this.enterPressedAt < 400;
    this.enterPressedAt = 0;
    return fromEnter && devicePreferences.enterToSend && this.canSend && !this.working;
  }

  @Monitor('dictation.status')
  onDictationEnded(): void {
    if (this.sendAfterDictation && this.dictation.status === 'idle') {
      this.onSendAfterDictation();
    }
  }

  /**
   * The composer's one action button: Stop while the bot is replying (the reply streams in the
   * transcript, so the composer's job is to end it), otherwise Send. One builder because the
   * dictation bar row carries it too.
   */
  @Builder
  sendButton() {
    Button({ type: ButtonType.Circle }) {
      if (this.working) {
        SymbolGlyph($r('sys.symbol.square_fill'))
          .fontSize('16vp')
          .fontColor([appearance.tokens().primaryForeground])
      } else if (this.uploading > 0) {
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize('20vp')
          .fontColor([appearance.tokens().primaryForeground])
      } else if (this.sending) {
        LoadingProgress().width(22).height(22).color(appearance.tokens().primaryForeground)
      } else {
        SymbolGlyph($r('sys.symbol.arrow_up')).fontSize('20vp').fontColor([appearance.tokens().primaryForeground])
      }
    }
    .id(this.working ? 'thread-stop' : 'thread-send')
    .width(COMPOSER_CONTROL_SIZE)
    .height(COMPOSER_CONTROL_SIZE)
    .accessibilityText(t(this.working ? 'Stop'
      : (this.uploading > 0 ? 'Cancel' : 'Send')))
    .backgroundColor(appearance.tokens().primary)
    // Dictating with an empty draft still sends: the send finishes the session and waits for
    // its words rather than staying greyed out until they land.
    .enabled(this.working || this.canSend || this.uploading > 0
      || this.dictation.status !== 'idle')
    .opacity(this.canSend || this.sending || this.working
      || this.dictation.status !== 'idle' ? 1 : 0.5)
    .onClick((): void => {
      if (this.working) {
        this.onStop();
      } else if (this.uploading > 0) {
        this.onCancelUpload();
      } else {
        this.sendOrFinish();
      }
    })
  }

  @Builder
  attachmentMenu() {
    Menu() {
      MenuItem({ content: t('Photo library') }).onClick((): void => { this.onPick('photos'); })
      if (cameraCaptureAvailable()) {
        MenuItem({ content: t('Camera') }).onClick((): void => { this.onPick('camera'); })
      }
      MenuItem({ content: t('File') }).onClick((): void => { this.onPick('files'); })
    }
  }

  @Builder
  modelChip() {
    Button({ type: ButtonType.Capsule, stateEffect: true }) {
      Row({ space: 6 }) {
        Text(this.modelLabel)
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().foreground)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: 180 })
        if (this.modelThinking) {
          Text(this.modelThinking)
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .maxLines(1)
        }
        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize('12vp')
          .fontColor([appearance.tokens().mutedForeground])
      }
      .padding({ left: 12, right: 10 })
    }
    .height(32)
    .backgroundColor(appearance.tokens().card)
    .accessibilityText(this.modelAccessibility())
    .onClick((): void => { this.onModelTap(); })
  }

  private modelAccessibility(): string {
    const values: Record<string, string | number> = {};
    values['model'] = this.modelLabel;
    return t('Model: {model}', values);
  }

  build() {
    Column() {
    if (this.sendError) {
      Row({ space: 8 }) {
        ErrorText({ message: this.sendError }).layoutWeight(1)
        Button(this.failureLabel)
          .fontSize(typeScale.secondary.fontSize)
          .backgroundColor(appearance.tokens().card)
          .fontColor(appearance.tokens().foreground)
          .onClick((): void => { this.onFailureTap(); })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 4 })
    }
    if (this.answerError) {
      ErrorText({ message: this.answerError })
        .padding({ left: 16, right: 16, top: 4 })
    }
    if (this.replyTarget !== null) {
      ComposerReplyPreview({
        message: this.replyTarget, quote: this.replyQuote,
        members: this.members, meId: app.me?.userId ?? '',
        title: this.title, botId: this.botId, groupId: this.groupId, busy: this.sending,
        onClose: (): void => {
          this.onCloseReply();
        },
      }).padding({ left: 16, right: 16, top: 4 })
    }
    if (this.attachments.length) {
      ComposerAttachments({ attachments: this.attachments, busy: this.sending || this.picking,
        onRemove: (path: string): void => { this.onRemoveAttachment(path); } })
        .padding({ left: 16, right: 16, top: 4 })
    }
    if (this.attachmentNotice) {
      ErrorText({ message: this.attachmentNotice }).padding({ left: 16, right: 16, top: 4 })
    }
    if (this.uploading > 0) {
      Progress({ value: this.uploading, total: this.attachments.length, type: ProgressType.Linear })
        .color(appearance.tokens().primary)
        .accessibilityText(t('Sending…'))
        .padding({ left: 16, right: 16, top: 4 })
    }
    if (this.dictation.status !== 'idle') {
      Row({ space: 8 }) {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize('20vp')
            .fontColor([appearance.tokens().foreground])
        }
          .width(COMPOSER_CONTROL_SIZE)
          .height(COMPOSER_CONTROL_SIZE)
          .backgroundColor(appearance.tokens().muted)
          .accessibilityText(t('Cancel dictation'))
          .onClick((): void => {
            this.discardDictation();
          })
        if (this.dictation.status === 'transcribing') {
          Row()
            .height(COMPOSER_CONTROL_SIZE)
            .layoutWeight(1)
        } else {
          DictationLevels({ dictation: this.dictation })
            .height(COMPOSER_CONTROL_SIZE)
        }
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.square_fill'))
            .fontSize('16vp')
            .fontColor([appearance.tokens().foreground])
        }
          .width(COMPOSER_CONTROL_SIZE)
          .height(COMPOSER_CONTROL_SIZE)
          .backgroundColor(appearance.tokens().muted)
          .accessibilityText(t('Stop dictating'))
          .enabled(this.dictation.status !== 'transcribing')
          .opacity(this.dictation.status === 'transcribing' ? 0.5 : 1)
          .onClick((): void => {
            this.toggleDictation();
          })
        this.sendButton()
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8 })
    } else {
    if (this.modelVisible) {
      Row() {
        this.modelChip()
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8 })
    }
    Row({ space: 8 }) {
      Button({ type: ButtonType.Circle }) {
        if (this.picking) {
          LoadingProgress().width(20).height(20).color(appearance.tokens().mutedForeground)
        } else {
          Text('+').fontSize(24).fontColor(appearance.tokens().foreground)
        }
      }
      .id('thread-attach')
      .width(COMPOSER_CONTROL_SIZE)
      .height(COMPOSER_CONTROL_SIZE)
      .backgroundColor(appearance.tokens().card)
      .accessibilityText(t('Attach file'))
      .enabled(this.room > 0 && !this.picking && !this.sending)
      .bindMenu(this.attachmentMenu)
      // Grows with the text up to five lines, then scrolls inside. The keyboard's return key
      // starts a new line unless a hardware Enter and the Send with Enter switch send (B10). The text follows the page's draft: what the
      // field reports becomes the draft, and a draft the composer did not type (a send,
      // dictation, a share) comes back through the same param.
      TextArea({ text: this.draft, placeholder: t('Message…') })
        .layoutWeight(1)
        .maxLines(5)
        .fontSize(typeScale.body.fontSize)
        .fontColor(appearance.tokens().foreground)
        .placeholderColor(appearance.tokens().faintForeground)
        .backgroundColor(appearance.tokens().card)
        .borderRadius(23)
        .padding({ left: 14, right: 14, top: 12, bottom: 12 })
        .enterKeyType(EnterKeyType.NEW_LINE)
        .enabled(!this.sending)
        .onKeyEvent((event: KeyEvent): void => { this.enterKeyDown(event); })
        .onWillInsert((value: InsertValue): boolean => {
          if (this.newlineBecomesSend(value)) {
            this.sendOrFinish();
            return false;
          }
          return true;
        })
        .onChange((value: string): void => {
          if (value !== this.draft) {
            this.onEdit();
            this.onDraftChange(value);
          }
        })
      Button({ type: ButtonType.Circle }) {
        SymbolGlyph($r('sys.symbol.mic'))
          .fontSize('20vp')
          .fontColor([appearance.tokens().foreground])
      }
        .id('thread-mic')
        .width(COMPOSER_CONTROL_SIZE)
        .height(COMPOSER_CONTROL_SIZE)
        .backgroundColor(appearance.tokens().card)
        .accessibilityText(t('Dictate'))
        .enabled(!this.sending)
        .onClick((): void => {
          this.toggleDictation();
        })
      this.sendButton()
    }
    .width('100%')
    .alignItems(VerticalAlign.Bottom)
    .padding({ left: 16, right: 16, top: 8, bottom: 12 })
    }
    if (this.voiceNotice) {
      Row({ space: 8 }) {
        ErrorText({ message: this.voiceNotice }).layoutWeight(1)
        if (this.voiceNoticeAction) {
          Text(t('Open Voice'))
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().link)
            .onClick((): void => {
              this.onOpenVoice();
            })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 4 })
    }
    }
    .width('100%')
  }
}
