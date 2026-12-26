// Pick a built-in tool for a new Always ask rule. The shared catalog supplies structured choices;
// there is no free-form tool name, argument or regular-expression field.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { ApprovalController } from './approval-controller';
import type { ApprovalState } from './approval-controller';
import { approvalTransport } from './approval-transport';
import { approvalRuleChoices, searchApprovalRuleChoices } from './approval-rules';
import type { ApprovalRuleChoice } from './approval-rules';
import { ModelPageHeader, ModelSearchField, ModelSettingsRow } from '../models/ui/model-controls';

@ComponentV2
export struct ApprovalRuleAddPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param spaceId: string = '';
  @Local revision: number = 0;
  @Local query: string = '';
  private controller: ApprovalController = new ApprovalController(approvalTransport);
  private opened: boolean = false;
  private active: boolean = false;
  private offController: (() => void) | null = null;

  aboutToAppear(): void {
    this.active = true;
    if (!this.opened) {
      this.controller.configure(this.spaceId ? 'space' : 'account', this.spaceId);
      this.opened = true;
    }
    if (this.offController === null) {
      this.offController = this.controller.subscribe((): void => {
        if (this.active) this.revision += 1;
      });
    }
    void this.controller.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.offController?.();
    this.offController = null;
  }

  private choices(): ApprovalRuleChoice[] {
    void this.revision;
    return searchApprovalRuleChoices(approvalRuleChoices(this.state().rules ?? []), this.query);
  }

  private state(): ApprovalState {
    void this.revision;
    return this.controller.snapshot();
  }

  private async save(choice: ApprovalRuleChoice): Promise<void> {
    if (this.state().saving) return;
    if (await this.controller.addRule(choice)) this.stack.pop();
  }

  build() {
    NavDestination() {
      Column({ space: 18 }) {
        ModelPageHeader({ title: t('Add rule'), onBack: (): void => { this.stack.pop(); } })
        ModelSearchField({
          value: this.query,
          placeholder: t('Search tools'),
          onChange: (value: string): void => { this.query = value; },
        })
        if (this.state().error) ErrorText({ message: this.state().error })
        if (this.state().loading && this.state().rules === null) {
          Row({ space: 10 }) {
            LoadingProgress().width(24).height(24).color(appearance.tokens().foreground)
            Text(t('Loading…'))
              .fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().mutedForeground)
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding(24)
        } else if (this.state().rules === null) {
          ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => {
            void this.controller.load();
          } })
        } else if (this.choices().length === 0) {
          Text(t('No matches'))
            .fontSize(typeScale.body.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding(30)
        } else {
          Scroll() {
            Column() {
              ForEach(this.choices(), (choice: ApprovalRuleChoice): void => {
                ModelSettingsRow({
                  title: choice.label,
                  disabled: this.state().saving,
                  onTap: (): void => { void this.save(choice); },
                })
              }, (choice: ApprovalRuleChoice): string => `${choice.matchKind}:${choice.matchValue}`)
            }
            .width('100%')
            .clip(true)
            .borderRadius(12)
          }
          .layoutWeight(1)
          .scrollBar(BarState.Off)
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20, top: 12, bottom: 20 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
