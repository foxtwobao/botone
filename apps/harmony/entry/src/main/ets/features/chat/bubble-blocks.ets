// The block surfaces of a message bubble (MessageBubble's BlockContent): attachments, the ask and
// choice cards, and the text-tier rows (cards, routine events, receipts) a bubble stacks.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton } from '../../uikit/controls';
import { currentLocale, t } from '../../i18n/i18n';
import { answerElsewhereHint, unsupportedBlockText } from '../../i18n/harmony-strings';
import { cloudAgentStatusMsgid, routineEventMsgid } from '../../thread/block-view';
import type { AskActionView, AskView, AttachmentView, BlockLine, BlockView, ChoiceOptionView, ChoiceView } from '../../thread/block-view';
import { choiceRequest, DISMISSED_CHOICE_ANSWER_ID } from '../../thread/choice-answer';
import { rpc } from '../../net/rpc';
import { errorText, RpcError } from '../../net/errors';
import { AttachmentBlock } from './media-attachments';
import { MarkdownText } from './bubble-markdown';
import { ApprovalAskCard } from './approval-card';
import { McpApprovalCard } from './mcp-approval-card';
import { AppConnectCard } from '../integrations/oauth/AppConnectCard';
import { ComputerCardView } from '../computers/ComputerCardView';

/* ------------------------------- cards (M3, unchanged rules) ------------------------------- */

/** The ask card: approval actions send action.id; a text question answers from its own field. */
@ComponentV2
struct AskCard {
  @Param ask: AskView = {
    text: '', detail: '', actions: [], answerable: false, textInput: false, answered: false, answer: '',
  };
  @Param busy: boolean = false;
  @Param readOnly: boolean = false;
  @Event onAnswer: (answer: string) => void = (_answer: string): void => {};
  @Local draft: string = '';

  private answerValues(): Record<string, string | number> {
    const values: Record<string, string | number> = { 'answer': this.ask.answer };
    return values;
  }

  build() {
    Column({ space: 8 }) {
      Text(this.ask.text)
        .fontSize(typeScale.body.fontSize)
        .fontColor(appearance.tokens().foreground)
        .width('100%')
      if (this.ask.detail) {
        Text(this.ask.detail)
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .width('100%')
      }
      if (this.ask.answered) {
        Text(this.ask.expired ? t('Expired') : this.ask.dismissed ? t('Dismissed')
          : this.ask.answer ? t('Answered: {answer}', this.answerValues()) : t('Done'))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
      } else if (this.readOnly || this.ask.nativeDelivery) {
        Text(this.ask.nativeDelivery === 'pending' ? t('Reply on the desktop that started this task.')
          : this.ask.nativeDelivery === 'submitted' ? t('Sending…') : t('No longer active'))
          .fontSize(typeScale.caption.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
      } else if (this.ask.answerable) {
        if (this.ask.actions.length > 0) {
          ForEach(this.ask.actions, (action: AskActionView): void => {
            ActionButton({
              label: action.label,
              kind: action.id === 'allow' || action.id === 'always' ? 'primary' : 'secondary',
              busy: this.busy,
              onTap: (): void => {
                this.onAnswer(action.id);
              },
            })
          }, (action: AskActionView): string => action.id)
        } else if (this.ask.textInput) {
          Row({ space: 8 }) {
            TextInput({ text: $$this.draft, placeholder: t('Type your answer') })
              .layoutWeight(1)
              .height(42)
              .fontSize(typeScale.body.fontSize)
              .backgroundColor(appearance.tokens().card)
              .borderRadius(10)
              .onChange((value: string): void => {
                this.draft = value;
              })
            Button(t('Submit'))
              .height(42)
              .fontSize(typeScale.secondary.fontSize)
              .enabled(this.draft.trim().length > 0 && !this.busy)
              .onClick((): void => {
                this.onAnswer(this.draft.trim());
                this.draft = '';
              })
          }
          .width('100%')
        }
      } else {
        // A protected card: the question reads here, its answer is given in the web app.
        Text(answerElsewhereHint(currentLocale()))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .width('100%')
      }
    }
    .width('100%')
    .padding(12)
    .backgroundColor(appearance.tokens().card)
    .borderRadius(12)
    .borderWidth(1)
    .borderColor(appearance.tokens().border)
  }
}

/** A focus choice: a tap answers through the onboarding RPC and the X dismisses the card. The
 *  outcome shows at once and stays until the thread delivers the server's own answer. */
@ComponentV2
struct ChoiceCard {
  @Param choice: ChoiceView = { question: '', subtitle: '', options: [], answerId: '' };
  /** The thread's bot, which the onboarding RPC answers for; empty leaves the card read-only. */
  @Param botId: string = '';
  @Local answered: string = '';
  @Local pending: boolean = false;
  @Local failure: string = '';

  /** The answer shown: the server's once it arrives, else the one this card just sent. */
  @Computed
  get answerId(): string {
    return this.choice.answerId !== '' ? this.choice.answerId : this.answered;
  }

  private submit(optionId: string): void {
    const request = choiceRequest(this.botId, optionId);
    if (this.pending || this.answerId !== '' || request === null) {
      return;
    }
    this.pending = true;
    this.failure = '';
    rpc(request.proc, request.body).then((): void => {
      this.pending = false;
      this.answered = optionId;
    }).catch((err: Error): void => {
      this.pending = false;
      this.failure = errorText(err instanceof RpcError ? err as RpcError : null,
        `${t('Could not complete action')}. ${t('Please try again.')}`);
    });
  }

  /** Every option until answered, then only the picked one (mobile choiceCardOptions). */
  private shownOptions(): ChoiceOptionView[] {
    return this.answerId === '' ? this.choice.options
      : this.choice.options.filter((option: ChoiceOptionView): boolean => option.id === this.answerId);
  }

  build() {
    if (this.answerId !== DISMISSED_CHOICE_ANSWER_ID) {
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            Text(this.choice.question)
              .fontSize(typeScale.body.fontSize)
              .fontColor(appearance.tokens().foreground)
              .width('100%')
            if (this.choice.subtitle) {
              Text(this.choice.subtitle)
                .fontSize(typeScale.secondary.fontSize)
                .fontColor(appearance.tokens().mutedForeground)
                .width('100%')
            }
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          if (this.answerId === '' && this.botId !== '') {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize('16vp')
              .fontColor([appearance.tokens().mutedForeground])
              .padding(8)
              .accessibilityText(t('Dismiss'))
              .enabled(!this.pending)
              .onClick((): void => {
                this.submit(DISMISSED_CHOICE_ANSWER_ID);
              })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)

        ForEach(this.shownOptions(), (option: ChoiceOptionView): void => {
          Row({ space: 8 }) {
            Text(option.letter)
              .fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().mutedForeground)
            Text(option.label)
              .fontSize(typeScale.body.fontSize)
              .fontColor(option.id === this.answerId
                ? appearance.tokens().foreground : appearance.tokens().mutedForeground)
              .fontWeight(option.id === this.answerId ? FontWeight.Bold : FontWeight.Normal)
              .layoutWeight(1)
            if (option.id === this.answerId) {
              SymbolGlyph($r('sys.symbol.checkmark'))
                .fontSize(typeScale.secondary.fontSize + 'vp')
                .fontColor([appearance.tokens().success])
            }
          }
          .width('100%')
          .padding({ top: 4, bottom: 4 })
          .enabled(this.answerId === '' && !this.pending && this.botId !== '')
          .opacity(this.pending ? 0.5 : 1)
          .onClick((): void => {
            this.submit(option.id);
          })
        }, (option: ChoiceOptionView): string => option.id)

        // A failure that a later answer has overtaken would read as the answer's own outcome.
        if (this.failure && this.answerId === '') {
          Text(this.failure)
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().destructive)
            .width('100%')
        }
      }
      .width('100%')
      .padding(12)
      .backgroundColor(appearance.tokens().card)
      .borderRadius(12)
    }
  }
}

/**
 * The cursor at the end of a reply still streaming: a muted bar that is dark for half of every
 * second, as the web app's streaming markdown draws it. A streamed token rebuilds the row it sits
 * in, so its phase comes from the clock rather than from its own timer and stays in step across
 * those rebuilds.
 */
@ComponentV2
export struct StreamCaret {
  @Local lit: boolean = Math.floor(Date.now() / 500) % 2 === 0;
  private timer: number = -1;

  aboutToAppear(): void {
    this.tick();
  }

  aboutToDisappear(): void {
    clearTimeout(this.timer);
  }

  private tick(): void {
    this.lit = Math.floor(Date.now() / 500) % 2 === 0;
    this.timer = setTimeout((): void => {
      this.tick();
    }, 500 - (Date.now() % 500));
  }

  build() {
    Row()
      .width(3)
      .height(typeScale.body.fontSize)
      .borderRadius(2)
      .backgroundColor(appearance.tokens().mutedForeground)
      .opacity(this.lit ? 1 : 0)
      .accessibilityLevel('no')
  }
}

@ComponentV2
export struct BlockContent {
  @Param view: BlockView = {
    tier: 'placeholder', kind: '', text: '', lines: [], steps: [], ask: null, choice: null,
    title: '', activity: false, attachment: null,
  };
  @Param botMessage: boolean = true;
  /** The ink of a plain-text block: the bubble's own, since a person's message is not a bot's. */
  @Param color: string = '';
  @Param busy: boolean = false;
  @Param active: boolean = false;
  @Param computerActive: boolean = false;
  @Param readOnly: boolean = false;
  @Param botId: string = '';
  @Param groupId: string = '';
  @Param gallery: AttachmentView[] = [];
  @Param messageId: string = '';
  @Param threadId: string = '';
  @Param runId: string = '';
  @Event onOpenComputer: () => void = (): void => {};
  @Event onAnswer: (answer: string) => Promise<boolean> = (_answer: string): Promise<boolean> =>
    Promise.resolve(false);
  @Event onOpenApprovals: () => void = (): void => {};
  @Event onOpenPage: (pageId: string, title: string) => void = (_pageId: string, _title: string): void => {};

  private receiptValues(): Record<string, string | number> {
    const values: Record<string, string | number> = { '0': this.view.lines[0]?.v ?? '' };
    return values;
  }

  /** A routine row's words: the catalog's line for its change (mobile routineEventLabel). */
  private routineEventLine(): string {
    const msgid = routineEventMsgid(this.view.text);
    if (msgid === '') {
      return `${this.view.text}: ${this.view.title}`;
    }
    const values: Record<string, string | number> = { 'name': this.view.title };
    return t(msgid, values);
  }

  /** A T2 line's words: a cloud agent's status reads through the catalog, the rest is its own text. */
  private tierText(): string {
    if (this.view.kind === 'cloud_agent') {
      const msgid = cloudAgentStatusMsgid(this.view.text);
      return msgid === '' ? this.view.text : t(msgid);
    }
    return this.view.text;
  }

  build() {
    if (this.view.tier === 'attachment' && this.view.attachment !== null) {
      AttachmentBlock({
        view: this.view.attachment,
        botId: this.botId,
        groupId: this.groupId,
        gallery: this.gallery,
        messageId: this.messageId,
        threadId: this.threadId,
      })
    } else if (this.view.tier === 'placeholder') {
      Text(unsupportedBlockText(currentLocale()))
        .fontSize(typeScale.secondary.fontSize)
        .fontColor(appearance.tokens().faintForeground)
        .width('100%')
    } else if (this.view.kind === 'page' && this.view.page !== undefined) {
      Row({ space: 12 }) {
        SymbolGlyph($r('sys.symbol.doc_text'))
          .fontSize('24vp')
          .fontColor([appearance.tokens().mutedForeground])
        Column({ space: 4 }) {
          Text(this.view.page.title)
            .fontSize(typeScale.cardTitle.fontSize)
            .fontColor(appearance.tokens().foreground)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (!this.readOnly) {
            Text(t('Open page'))
              .fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().link)
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .enabled(!this.readOnly)
      .width('100%')
      .padding(12)
      .backgroundColor(appearance.tokens().card)
      .borderRadius(12)
      .onClick((): void => { this.onOpenPage(this.view.page!.pageId, this.view.page!.title); })
    } else if (this.view.kind === 'computer' && this.view.computer !== undefined) {
      ComputerCardView({
        state: this.view.computer.state, text: this.view.computer.text, botId: this.botId,
        runId: this.runId, canRelease: this.computerActive, readOnly: this.readOnly,
        onOpen: (): void => { this.onOpenComputer(); },
      })
    } else if (this.view.kind === 'app_connect' && this.view.appConnect !== undefined) {
      AppConnectCard({ card: this.view.appConnect, botId: this.botId, threadId: this.threadId,
        messageId: this.messageId, readOnly: this.readOnly })
    } else if (this.view.kind === 'mcp_approval' && this.view.mcp !== undefined) {
      McpApprovalCard({ card: this.view.mcp, botId: this.botId, threadId: this.threadId,
        messageId: this.messageId, readOnly: this.readOnly })
    } else if (this.view.kind === 'ask' && this.view.ask !== null) {
      if (this.view.ask.approval) {
        ApprovalAskCard({ ask: this.view.ask, active: this.active && !this.readOnly, busy: this.busy,
          readOnly: this.readOnly, onAnswer: this.onAnswer, onOpenApprovals: this.onOpenApprovals })
      } else {
        AskCard({ ask: this.view.ask, busy: this.busy, readOnly: this.readOnly, onAnswer: this.onAnswer })
      }
    } else if (this.view.kind === 'choice' && this.view.choice !== null) {
      ChoiceCard({ choice: this.view.choice!, botId: this.readOnly ? '' : this.botId })
    } else if (this.view.kind === 'card') {
      Column({ space: 4 }) {
        ForEach(this.view.lines, (line: BlockLine): void => {
          Row({ space: 8 }) {
            Text(line.k)
              .fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().mutedForeground)
            Text(line.v)
              .fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().foreground)
              .layoutWeight(1)
          }
          .width('100%')
        }, (line: BlockLine): string => `${line.k}:${line.v}`)
      }
      .width('100%')
    } else if (this.view.kind === 'routine_event') {
      Text(this.routineEventLine())
        .fontSize(typeScale.secondary.fontSize)
        .fontColor(appearance.tokens().mutedForeground)
    } else if (this.view.kind === 'progress') {
      if (this.botMessage) {
        MarkdownText({ text: this.view.text, color: appearance.tokens().foreground })
      } else {
        Text(this.view.text)
          .fontSize(typeScale.body.fontSize)
          .lineHeight(typeScale.body.lineHeight)
          .fontColor(appearance.tokens().foreground)
      }
    } else if (this.view.tier === 'text' && (this.view.title || this.view.kind === 'cloud_agent')) {
      Column({ space: 2 }) {
        if (this.view.title) {
          Text(this.view.title)
            .fontSize(typeScale.secondary.fontSize)
            .fontWeight(FontWeight.Medium)
            .fontColor(appearance.tokens().mutedForeground)
        }
        if (this.tierText()) {
          Text(this.tierText())
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().foreground)
            .maxLines(4)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    } else if (this.view.kind === 'feedback_receipt') {
      // lines[0]: k is the report kind (bug | feedback), v the receipt id (block-view).
      Column({ space: 4 }) {
        Text(this.view.lines[0]?.k === 'bug' ? t('Bug report sent') : t('Feedback sent'))
          .fontSize(typeScale.secondary.fontSize)
          .fontWeight(FontWeight.Medium)
          .fontColor(appearance.tokens().foreground)
        if (this.view.text) {
          Text(this.view.text)
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().foreground)
        }
        if (this.view.lines.length > 0) {
          Text(t('Receipt {0}', this.receiptValues()))
            .fontSize(typeScale.caption.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    } else if (this.view.kind === 'meta') {
      Text(this.view.text)
        .fontSize(typeScale.secondary.fontSize)
        .fontColor(appearance.tokens().mutedForeground)
    } else if (this.botMessage) {
      MarkdownText({ text: this.view.text, color: appearance.tokens().foreground })
    } else {
      Text(this.view.text)
        .fontSize(typeScale.body.fontSize)
        .lineHeight(typeScale.body.lineHeight)
        .fontColor(this.color)
    }
  }
}

