// Rich approval cards: settled rows, email/routine/receipt details, undo and outgoing drafts.
// Plain secret/login/code cards never reach this component; their existing read-only path remains.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { app } from '../../app/app-state';
import { rpc } from '../../net/rpc';
import { errorText, RpcError } from '../../net/errors';
import type { AskActionView, AskView } from '../../thread/block-view';
import { ALLOW_ANY_SITE_ANSWER, approvalAnswerKind, approvalMenuAnswers, emailApprovalContent,
  isApprovalAccepted, outgoingDraftAnswer, outgoingDraftStatus, outgoingDraftValid, richApprovalCanAnswer,
  selectedApprovalAnswer, settledApprovalTitle, undoInstructionInput, undoSettingsInput,
  visibleReceiptItems } from '../../thread/approval-view';
import type { ApprovalAskView, AskReceiptView, EmailEnvelopeView, OutgoingDraftValuesView,
  OutgoingDraftView, ReceiptItemView, RoutineChangeView, RoutineUpdateView } from '../../thread/approval-view';
import { CodeBlock, MarkdownText } from './bubble-markdown';

function values(name: string, value: string | number): Record<string, string | number> {
  const result: Record<string, string | number> = {};
  result[name] = value;
  return result;
}

function answerLabel(approval: ApprovalAskView, actions: AskActionView[]): string {
  const kind = approvalAnswerKind(approval, actions);
  if (kind === 'Answered: {answer}') {
    return t(kind, values('answer', selectedApprovalAnswer(approval.answer, actions)));
  }
  return t(kind);
}

function actionLabel(ask: AskView, action: AskActionView): string {
  const approval = ask.approval;
  if (approval?.routine) {
    if (action.id === 'allow') return t('Approve once');
    if (action.id === 'deny') return t('Decline');
  }
  if (!approval?.isApproval) return action.label;
  if (action.outcome === 'created') return t('Create space');
  if (action.outcome === 'cancelled') return t('Cancel');
  if (action.id === 'allow' && (action.label === 'Allow in this space' || action.label === 'Allow for this chat')) {
    return t('Allow in this space');
  }
  if (action.id === 'allow' && action.label === 'Apply now') return t('Apply now');
  if (action.id === 'allow') return t('Allow once');
  if (action.id === 'always') {
    if (action.label === 'Allow recipients for this bot') return t('Allow recipients for this bot');
    if (action.label === 'Always allow these tools') return t('Always allow these tools');
    return approval?.site ? t('Always allow') : t('Always allow this tool');
  }
  if (action.id === 'deny') return t('Deny');
  return action.label;
}

function routineFieldLabel(field: string): string {
  if (field === 'active') return t('Status');
  if (field === 'name') return t('Name');
  if (field === 'schedule') return t('Schedule');
  if (field === 'timezone') return t('Time zone');
  if (field === 'nextRun') return t('Next run');
  if (field === 'sendToMessagingApp') return t('Send replies to linked messaging app');
  if (field === 'inChat') return t('Where it runs');
  return t('New instructions');
}

function routineValue(field: string, value: string | boolean | null): string {
  if (value === null || value === '') return t('None');
  if (typeof value === 'string') return value;
  if (field === 'sendToMessagingApp') return value ? t('On') : t('Off');
  if (field === 'inChat') return value ? t('In this chat') : t('Separately from this chat');
  return value ? t('Active') : t('Paused');
}

@ComponentV2
struct SettledApprovalCard {
  @Param ask: AskView = { text: '', detail: '', actions: [], answerable: false, textInput: false,
    answered: true, answer: '' };
  @Local expanded: boolean = false;

  build() {
    Column({ space: 4 }) {
      Row({ space: 7 }) {
        if (this.ask.detail) {
          SymbolGlyph($r(this.expanded ? 'sys.symbol.chevron_down' : 'sys.symbol.chevron_right'))
            .fontSize('12vp')
            .fontColor([appearance.tokens().mutedForeground])
        }
        SymbolGlyph($r(this.ask.approval && isApprovalAccepted(this.ask.approval, this.ask.actions)
          ? 'sys.symbol.checkmark' : 'sys.symbol.xmark'))
          .fontSize('12vp')
          .fontColor([appearance.tokens().mutedForeground])
        Text(settledApprovalTitle(this.ask.text))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .maxLines(this.expanded ? 3 : 1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text(this.ask.approval ? answerLabel(this.ask.approval, this.ask.actions) : t('Answered'))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().faintForeground)
      }
      .width('100%')
      .padding({ top: 4, bottom: 4 })
      .onClick((): void => { if (this.ask.detail) this.expanded = !this.expanded; })
      if (this.expanded && this.ask.detail) {
        Text(this.ask.detail)
          .fontSize(typeScale.caption.fontSize)
          .fontFamily(this.ask.detailFormat === 'text' ? 'sans-serif' : 'monospace')
          .fontColor(appearance.tokens().mutedForeground)
          .margin({ left: 18 })
          .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

@ComponentV2
struct EmailApprovalDetail {
  @Param envelope: EmailEnvelopeView = { to: [], cc: [] };
  @Param recipients: string[] = [];
  @Param detail: string = '';
  @Local expanded: boolean = false;

  private content() {
    return emailApprovalContent(this.detail, this.expanded);
  }

  @Builder
  addresses(label: string, addresses: string[]) {
    if (addresses.length > 0) {
      Row({ space: 12 }) {
        Text(label)
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .width(30)
        Column({ space: 2 }) {
          ForEach(addresses, (address: string): void => {
            Text(this.recipients.includes(address) ? `${address} ${t('New')}` : address)
              .fontSize(typeScale.body.fontSize)
              .fontColor(appearance.tokens().foreground)
          }, (address: string): string => address)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
    }
  }

  build() {
    Column({ space: 7 }) {
      this.addresses(t('To'), this.envelope.to)
      this.addresses(t('Cc'), this.envelope.cc)
      if (this.content().subject) {
        Text(this.content().subject)
          .fontSize(typeScale.body.fontSize)
          .fontWeight(FontWeight.Medium)
          .fontColor(appearance.tokens().foreground)
          .width('100%')
      }
      Text(this.content().body)
        .fontSize(typeScale.body.fontSize)
        .fontColor(appearance.tokens().foreground)
        .width('100%')
      if (this.content().long) {
        Text(this.expanded ? t('Show less') : t('Show more'))
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .padding({ top: 4, bottom: 4 })
          .onClick((): void => { this.expanded = !this.expanded; })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

@ComponentV2
struct RoutineApprovalDetail {
  @Param review: RoutineUpdateView = { reason: '', changes: [] };
  @Local showPrevious: boolean = false;

  build() {
    Column({ space: 12 }) {
      if (this.review.reason) {
        Text(this.review.reason)
          .fontSize(typeScale.caption.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .width('100%')
      }
      ForEach(this.review.changes, (change: RoutineChangeView): void => {
        Column({ space: 4 }) {
          Text(routineFieldLabel(change.field))
            .fontSize(typeScale.caption.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .width('100%')
          Text(routineValue(change.field, change.after))
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().foreground)
            .width('100%')
          if (change.field === 'prompt') {
            Row({ space: 6 }) {
              SymbolGlyph($r(this.showPrevious ? 'sys.symbol.chevron_down' : 'sys.symbol.chevron_right'))
                .fontSize('13vp')
                .fontColor([appearance.tokens().foreground])
              Text(t('Previous instructions'))
                .fontSize(typeScale.caption.fontSize)
                .fontColor(appearance.tokens().foreground)
            }
            .constraintSize({ minHeight: 36 })
            .onClick((): void => { this.showPrevious = !this.showPrevious; })
            if (this.showPrevious) {
              Text(routineValue(change.field, change.before))
                .fontSize(typeScale.caption.fontSize)
                .fontColor(appearance.tokens().mutedForeground)
                .width('100%')
            }
          } else {
            Text(t('Previously: {value}', values('value', routineValue(change.field, change.before))))
              .fontSize(typeScale.caption.fontSize)
              .fontColor(appearance.tokens().mutedForeground)
              .width('100%')
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }, (change: RoutineChangeView): string => change.field)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

@ComponentV2
struct ReceiptApprovalDetail {
  @Param receipt: AskReceiptView = { button: '', items: [], more: null, amount: '', amountSource: 'page', total: '' };

  build() {
    Column({ space: 8 }) {
      ForEach(visibleReceiptItems(this.receipt.items, [t('Total'), t('On the button')]),
        (item: ReceiptItemView): void => {
          Row({ space: 16 }) {
            Text(item.name).fontSize(typeScale.secondary.fontSize).fontColor(appearance.tokens().foreground)
              .layoutWeight(1)
            Text(item.amount).fontSize(typeScale.secondary.fontSize).fontColor(appearance.tokens().foreground)
          }
          .width('100%')
        }, (item: ReceiptItemView, index: number): string => `${index}:${item.name}`)
      if (this.receipt.more) {
        Text(t('{count} more', values('count', `${this.receipt.more.count}${this.receipt.more.atLeast ? '+' : ''}`)))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
      }
      if (this.receipt.total) {
        Row() {
          Text(t('Total')).fontSize(typeScale.secondary.fontSize).fontColor(appearance.tokens().foreground)
          Blank()
          Text(this.receipt.total).fontSize(typeScale.secondary.fontSize).fontColor(appearance.tokens().foreground)
        }
        .width('100%')
      }
      if (this.receipt.amount) {
        Row() {
          Text(this.receipt.amountSource === 'button' ? t('On the button') : t('Total'))
            .fontSize(typeScale.secondary.fontSize).fontWeight(FontWeight.Medium)
            .fontColor(appearance.tokens().foreground)
          Blank()
          Text(this.receipt.amount).fontSize(typeScale.secondary.fontSize).fontWeight(FontWeight.Medium)
            .fontColor(appearance.tokens().foreground)
        }
        .width('100%')
      }
      Text(this.receipt.button
        ? t('Button “{button}” · read from the page, not checked', values('button', this.receipt.button))
        : t('Read from the page, not checked'))
        .fontSize(typeScale.caption.fontSize)
        .fontColor(appearance.tokens().mutedForeground)
        .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

@ComponentV2
struct ChangeUndoCard {
  @Param approval: ApprovalAskView | null = null;
  @Param readOnly: boolean = false;
  @Local pending: boolean = false;
  @Local restored: boolean = false;
  @Local failure: string = '';

  private async undo(): Promise<void> {
    const update = this.approval?.instruction;
    const settings = this.approval?.settings;
    if (this.readOnly || this.pending || this.restored || (!update?.undoVersionId && !settings)) return;
    this.pending = true;
    this.failure = '';
    try {
      if (update?.undoVersionId) await rpc('bots/restoreInstructions', undoInstructionInput(update));
      else if (settings) await rpc('bots/update', undoSettingsInput(settings));
      this.restored = true;
    } catch (error) {
      this.failure = errorText(error instanceof RpcError ? error : null, t('Could not complete action'));
    } finally {
      this.pending = false;
    }
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(this.approval?.instruction ? t('Instructions updated') : t('Settings updated'))
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().foreground)
          .layoutWeight(1)
        Button(this.restored ? t('Restored') : t('Undo'))
          .height(34)
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().link)
          .backgroundColor(appearance.tokens().card)
          .enabled(!this.readOnly && !this.pending && !this.restored)
          .onClick((): void => { void this.undo(); })
      }
      .width('100%')
      if (this.failure) ErrorText({ message: this.failure })
    }
    .width('100%')
    .padding(12)
    .backgroundColor(appearance.tokens().card)
    .borderRadius(12)
  }
}

@ComponentV2
struct OutgoingDraftCard {
  @Param ask: AskView = { text: '', detail: '', actions: [], answerable: false, textInput: false,
    answered: false, answer: '' };
  @Param active: boolean = false;
  @Param busy: boolean = false;
  @Event onAnswer: (answer: string) => Promise<boolean> = (_answer: string): Promise<boolean> =>
    Promise.resolve(false);
  @Local to: string = '';
  @Local subject: string = '';
  @Local body: string = '';
  @Local submitted: string = '';
  @Local failure: string = '';

  aboutToAppear(): void {
    const draft = this.ask.approval?.outgoingDraft;
    if (!draft) return;
    this.to = draft.values.to;
    this.subject = draft.values.subject;
    this.body = draft.values.body;
  }

  private draft(): OutgoingDraftView | null {
    return this.ask.approval?.outgoingDraft ?? null;
  }

  private currentValues(): OutgoingDraftValuesView {
    return { kind: this.draft()?.values.kind ?? 'message', to: this.to, subject: this.subject,
      body: this.body, replyTo: this.draft()?.values.replyTo ?? '' };
  }

  private status(): string {
    return this.ask.approval ? outgoingDraftStatus(this.ask.approval,
      this.active && this.ask.answerable, this.submitted) : 'inactive';
  }

  private shown(): OutgoingDraftValuesView {
    return this.ask.answered ? this.draft()?.values ?? this.currentValues() : this.currentValues();
  }

  private async submit(answer: string): Promise<void> {
    if (this.busy || this.status() !== 'pending' || !this.active) return;
    this.submitted = answer;
    this.failure = '';
    const ok = await this.onAnswer(answer);
    if (!ok) {
      this.submitted = '';
      this.failure = t('Couldn’t submit the draft');
    }
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        Text(this.draft()?.values.kind === 'post' && this.draft()?.values.replyTo
          ? t('{0} reply', values('0', this.draft()?.source ?? ''))
          : t('{0} draft', values('0', this.draft()?.source ?? '')))
          .fontSize(typeScale.caption.fontSize)
          .fontWeight(FontWeight.Medium)
          .fontColor(appearance.tokens().mutedForeground)
          .layoutWeight(1)
        if (this.draft()?.values.kind === 'post' && this.draft()?.replyLink) {
          Text(t('View post'))
            .fontSize(typeScale.caption.fontSize)
            .fontColor(appearance.tokens().link)
            .onClick((): void => { void app.openExternal(this.draft()?.replyLink ?? ''); })
        }
      }
      .width('100%')
      if (this.status() === 'pending' && this.ask.detail) {
        Text(this.ask.detail)
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().foreground)
          .borderWidth({ left: 2 })
          .borderColor({ left: appearance.tokens().warning })
          .padding({ left: 10 })
          .width('100%')
      }
      if (this.shown().kind === 'email') {
        if (this.status() === 'pending') {
          TextInput({ text: $$this.subject, placeholder: t('Subject') })
            .fontSize(typeScale.headline.fontSize)
            .fontColor(appearance.tokens().foreground)
            .backgroundColor(appearance.tokens().card)
            .enabled(!this.busy)
            .accessibilityText(t('Subject'))
        } else if (this.shown().subject) {
          Text(this.shown().subject)
            .fontSize(typeScale.headline.fontSize)
            .fontColor(appearance.tokens().foreground)
            .width('100%')
        }
      }
      if (this.shown().kind !== 'post') {
        Row({ space: 10 }) {
          Text(t('To')).fontSize(typeScale.caption.fontSize).fontColor(appearance.tokens().mutedForeground)
          if (this.status() === 'pending') {
            TextInput({ text: $$this.to })
              .layoutWeight(1)
              .fontSize(typeScale.body.fontSize)
              .fontColor(appearance.tokens().foreground)
              .backgroundColor(appearance.tokens().card)
              .enabled(!this.busy)
              .accessibilityText(t('To'))
          } else {
            Text(this.shown().to).fontSize(typeScale.body.fontSize).fontColor(appearance.tokens().foreground)
              .layoutWeight(1)
          }
        }
        .width('100%')
      }
      if (this.status() === 'pending') {
        TextArea({ text: $$this.body, placeholder: t('Message') })
          .width('100%')
          .constraintSize({ minHeight: this.shown().kind === 'post' ? 42 : 80 })
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().foreground)
          .backgroundColor(appearance.tokens().card)
          .enabled(!this.busy)
          .accessibilityText(t('Message'))
        Row({ space: 8 }) {
          ActionButton({
            label: this.shown().kind === 'post' ? t('Post') : t('Send'),
            kind: 'primary', busy: this.busy,
            disabled: !outgoingDraftValid(this.currentValues()),
            onTap: (): void => {
              const current = this.currentValues();
              if (outgoingDraftValid(current) && !this.busy) void this.submit(outgoingDraftAnswer(current));
            },
          })
          ActionButton({ label: t('Discard'), kind: 'secondary', busy: this.busy, onTap: (): void => {
            if (!this.busy) void this.submit('deny');
          } })
        }
        .width('100%')
      } else {
        Text(this.shown().body)
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().foreground)
          .width('100%')
        Text(this.status() === 'expired' ? t('Expired') : this.status() === 'discarded' ? t('Discarded')
          : this.status() === 'approved' ? t('Approved') : t('No longer active'))
          .fontSize(typeScale.caption.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
      }
      if (this.failure) ErrorText({ message: this.failure })
    }
    .width('100%')
    .padding(14)
    .backgroundColor(appearance.tokens().card)
    .borderRadius(16)
  }
}

@ComponentV2
export struct ApprovalAskCard {
  @Param ask: AskView = { text: '', detail: '', actions: [], answerable: false, textInput: false,
    answered: false, answer: '' };
  @Param active: boolean = false;
  @Param busy: boolean = false;
  @Param readOnly: boolean = false;
  @Event onAnswer: (answer: string) => Promise<boolean> = (_answer: string): Promise<boolean> =>
    Promise.resolve(false);
  @Event onOpenApprovals: () => void = (): void => {};
  @Local editing: boolean = false;
  @Local instructions: string = '';

  aboutToAppear(): void {
    this.instructions = this.ask.approval?.instruction?.after ?? '';
  }

  private canAnswer(): boolean {
    const approval = this.ask.approval;
    if (approval === null || approval === undefined || approval.settings
      || approval.instruction?.undoVersionId) return false;
    return richApprovalCanAnswer({
      active: this.active,
      answerable: this.ask.answerable,
      answered: this.ask.answered,
      expired: this.ask.expired === true,
      dismissed: this.ask.dismissed === true,
      nativeDelivery: this.ask.nativeDelivery ?? '',
      instruction: approval.instruction !== null,
      hasAnswers: this.ask.actions.length > 0 || approval.outgoingDraft !== null,
    });
  }

  private menuAnswers(): string[] {
    return this.ask.approval ? approvalMenuAnswers(this.ask.approval, this.ask.actions) : [];
  }

  private inlineActions(): AskActionView[] {
    const menu = this.menuAnswers();
    return this.ask.actions.filter((action: AskActionView): boolean => !menu.includes(action.id));
  }

  private menuLabel(answer: string): string {
    if (answer === ALLOW_ANY_SITE_ANSWER) return t('Allow every site');
    const action = this.ask.actions.find((candidate: AskActionView): boolean => candidate.id === answer);
    return action ? actionLabel(this.ask, action) : answer;
  }

  private status(): string {
    if (this.ask.expired || this.ask.nativeDelivery === 'expired') return t('Expired');
    if (this.ask.dismissed || this.ask.nativeDelivery === 'dismissed') return t('Dismissed');
    return this.ask.approval ? answerLabel(this.ask.approval, this.ask.actions) : t('Answered');
  }

  @Builder
  approvalMenu() {
    Menu() {
      ForEach(this.menuAnswers(), (answer: string): void => {
        MenuItem({ content: this.menuLabel(answer) })
          .onClick((): void => { if (!this.busy && this.canAnswer()) void this.onAnswer(answer); })
      }, (answer: string): string => answer)
      MenuItem({ content: t('Approval settings…') })
        .onClick((): void => { this.onOpenApprovals(); })
    }
  }

  @Builder
  detail() {
    if (this.ask.approval?.email) {
      EmailApprovalDetail({ envelope: this.ask.approval.email, recipients: this.ask.approval.emailRecipients,
        detail: this.ask.detail })
    } else if (this.ask.approval?.routine) {
      RoutineApprovalDetail({ review: this.ask.approval.routine })
    } else if (this.ask.approval?.receipt) {
      ReceiptApprovalDetail({ receipt: this.ask.approval.receipt })
    } else if (this.ask.detail && this.ask.approval?.detailMarkdown) {
      MarkdownText({ text: this.ask.detail, color: appearance.tokens().foreground })
    } else if (this.ask.detail && this.ask.approval?.detailCode) {
      CodeBlock({ code: this.ask.detail, copyCode: this.ask.detail })
    } else if (this.ask.detail) {
      Text(this.ask.detail)
        .fontSize(typeScale.body.fontSize)
        .fontColor(appearance.tokens().mutedForeground)
        .width('100%')
    }
  }

  build() {
    if (this.ask.approval?.settled) {
      SettledApprovalCard({ ask: this.ask })
    } else if (this.ask.approval?.outgoingDraft) {
      OutgoingDraftCard({ ask: this.ask, active: this.active, busy: this.busy, onAnswer: this.onAnswer })
    } else if (this.ask.approval?.settings || this.ask.approval?.instruction?.undoVersionId) {
      ChangeUndoCard({ approval: this.ask.approval, readOnly: this.readOnly })
    } else {
      Column({ space: 10 }) {
        if (this.ask.text) {
          Row({ space: 4 }) {
            Text(this.ask.text)
              .fontSize(typeScale.body.fontSize)
              .fontColor(this.ask.answered ? appearance.tokens().mutedForeground : appearance.tokens().foreground)
              .layoutWeight(1)
            if (this.canAnswer() && this.ask.approval?.isApproval && !this.ask.approval.instruction) {
              Text('⋯')
                .fontSize(24)
                .fontColor(appearance.tokens().foreground)
                .width(44)
                .height(44)
                .textAlign(TextAlign.Center)
                .accessibilityText(t('More approval options'))
                .bindMenu(this.approvalMenu)
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
        }
        this.detail()
        if (this.ask.approval?.instruction && this.editing) {
          TextArea({ text: $$this.instructions, placeholder: t('Instructions') })
            .width('100%')
            .constraintSize({ minHeight: 90 })
            .backgroundColor(appearance.tokens().secondary)
            .fontColor(appearance.tokens().foreground)
            .padding(10)
        }
        if (this.ask.answered || this.ask.expired || this.ask.dismissed
          || this.ask.nativeDelivery === 'expired' || this.ask.nativeDelivery === 'dismissed') {
          Text(this.status())
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(this.ask.expired || this.ask.approval?.answer === 'deny' ? appearance.tokens().mutedForeground
              : appearance.tokens().success)
        } else if (this.canAnswer()) {
          if (this.ask.approval?.instruction) {
            Row({ space: 8 }) {
              ActionButton({ label: t('Apply'), kind: 'primary', busy: this.busy, onTap: (): void => {
                if (this.editing) {
                  const payload: Record<string, Object> = {};
                  payload['instructions'] = this.instructions;
                  void this.onAnswer(JSON.stringify(payload));
                } else void this.onAnswer('allow');
              } })
              ActionButton({ label: this.editing ? t('Cancel') : t('Edit'), kind: 'secondary', busy: this.busy,
                onTap: (): void => { if (!this.busy) this.editing = !this.editing; } })
              ActionButton({ label: t('Dismiss'), kind: 'secondary', busy: this.busy, onTap: (): void => {
                if (!this.busy) void this.onAnswer('deny');
              } })
            }
            .width('100%')
          } else {
            ForEach(this.inlineActions(), (action: AskActionView): void => {
              ActionButton({
                label: actionLabel(this.ask, action),
                kind: action.id === 'allow' || action.id === 'always' ? 'primary' : 'secondary',
                busy: this.busy,
                onTap: (): void => { if (!this.busy) void this.onAnswer(action.id); },
              })
            }, (action: AskActionView): string => action.id)
          }
        } else {
          Text(this.ask.nativeDelivery === 'pending' ? t('Reply on the desktop that started this task.')
            : this.ask.nativeDelivery === 'submitted' ? t('Sending…') : t('No longer active'))
            .fontSize(typeScale.caption.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
        }
      }
      .width('100%')
      .padding(12)
      .backgroundColor(appearance.tokens().card)
      .borderRadius(12)
      .alignItems(HorizontalAlign.Start)
    }
  }
}
