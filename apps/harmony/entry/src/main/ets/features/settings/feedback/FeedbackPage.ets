// B10: Send feedback (mobile feedback/index.tsx): a Feedback or Bug report with a description.
// The server answers with an id; the form clears, thanks, and closes.
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../../uikit/controls';
import { ModelMenuRow, ModelPageHeader } from '../../models/ui/model-controls';
import type { ModelMenuChoice } from '../../models/ui/model-controls';
import { t } from '../../../i18n/i18n';
import { rpc } from '../../../net/rpc';
import { RpcError, errorText } from '../../../net/errors';
import { asRecord, readString } from '../../../contract/decode';

/** contracts FEEDBACK_DESCRIPTION_MAX_LENGTH. */
const DESCRIPTION_MAX_LENGTH: number = 2000;

@ComponentV2
export struct FeedbackPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Local kind: string = 'feedback';
  @Local description: string = '';
  @Local sending: boolean = false;
  @Local error: string = '';

  private kindChoices(): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [{ key: 'feedback', label: t('Feedback') }, { key: 'bug', label: t('Bug') }];
    return choices;
  }

  private async submit(): Promise<void> {
    const trimmed: string = this.description.trim();
    if (this.sending || !trimmed) {
      return;
    }
    this.sending = true;
    this.error = '';
    try {
      const input: Record<string, Object> = { 'kind': this.kind, 'description': trimmed };
      const answer = asRecord(await rpc('feedback/submit', input));
      if (answer === null || readString(answer, 'id') === null) {
        throw new RpcError('Unexpected response from the server');
      }
      this.description = '';
      this.kind = 'feedback';
      this.getUIContext().showAlertDialog({
        title: t('Thanks for your feedback'),
        message: '',
        autoCancel: true,
        alignment: DialogAlignment.Center,
        buttons: [{ value: t('OK'), fontColor: appearance.tokens().foreground, action: (): void => {} }],
      });
      this.stack.pop();
    } catch (err) {
      this.error = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not send feedback'));
    } finally {
      this.sending = false;
    }
  }

  build() {
    NavDestination() {
      Column() {
        ModelPageHeader({
          title: t('Send feedback'),
          onBack: (): void => { this.stack.pop(); },
        })
        Scroll() {
          Column({ space: 16 }) {
            Column() {
              ModelMenuRow({
                label: t('Type'), value: this.kind === 'bug' ? t('Bug') : t('Feedback'),
                choices: this.kindChoices(), selected: this.kind, disabled: this.sending,
                onSelect: (key: string): void => { this.kind = key; },
              })
            }
            .width('100%')
            .backgroundColor(appearance.tokens().card)
            .borderRadius(12)
            TextArea({ text: this.description, placeholder: t('What happened or what would you like to see?') })
              .fontSize(typeScale.body.fontSize)
              .fontColor(appearance.tokens().foreground)
              .placeholderColor(appearance.tokens().mutedForeground)
              .backgroundColor(appearance.tokens().card)
              .borderRadius(12)
              .padding({ left: 16, right: 16, top: 14, bottom: 14 })
              .constraintSize({ minHeight: 140 })
              .maxLength(DESCRIPTION_MAX_LENGTH)
              .enabled(!this.sending)
              .accessibilityText(t('Message'))
              .defaultFocus(true)
              .onChange((value: string): void => { this.description = value; })
            ErrorText({ message: this.error })
            ActionButton({
              label: this.sending ? t('Sending…') : t('Send'), kind: 'primary',
              disabled: !this.description.trim(), busy: this.sending,
              onTap: (): void => { void this.submit(); },
            })
          }
          .width('100%')
          .padding({ left: 20, right: 20, bottom: 24 })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
