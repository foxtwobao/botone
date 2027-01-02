// B10: the Approvals rows of the Settings home (mobile approval-settings-rows.tsx): the mode as
// a menu with what it does underneath, and the number of saved rules, which opens their page. The
// mode belongs to the account here; a Space's own choice is on the Approvals page.
import { appearance } from '../../uikit/theme';
import { ModelMenuRow, ModelSettingsRow } from '../models/ui/model-controls';
import { t } from '../../i18n/i18n';
import type { ThreadRoute } from '../chat/thread-route';
import { ApprovalController } from '../approvals/approval-controller';
import type { ApprovalState } from '../approvals/approval-controller';
import { approvalTransport } from '../approvals/approval-transport';
import { approvalModeChoices, approvalModeDetail, approvalModeLabel } from '../approvals/approval-rules';

@ComponentV2
export struct ApprovalRows {
  @Param stack: NavPathStack = new NavPathStack();
  /** Counts the home's visits: rules saved on the page are counted again on return. */
  @Param visit: number = 0;
  @Local revision: number = 0;
  private controller: ApprovalController = new ApprovalController(approvalTransport);
  private offController: (() => void) | null = null;

  aboutToAppear(): void {
    this.controller.configure('account', '');
    this.offController = this.controller.subscribe((): void => { this.revision += 1; });
    void this.controller.load();
  }

  aboutToDisappear(): void {
    this.offController?.();
    this.offController = null;
  }

  @Monitor('visit')
  reload(): void {
    void this.controller.load();
  }

  private state(): ApprovalState {
    void this.revision;
    return this.controller.snapshot();
  }

  private openRules(): void {
    const route: ThreadRoute = { botId: '', groupId: '', title: '' };
    this.stack.pushPathByName('approvals', route);
  }

  build() {
    Column() {
      if (this.state().error && this.state().settings === null) {
        // A failed read may leave the mode out of date, so offer to read it again.
        ModelSettingsRow({
          title: t('Approvals'), detail: this.state().error, value: t('Retry'),
          onTap: (): void => { void this.controller.load(); },
        })
      } else {
        ModelMenuRow({
          label: t('Approvals'),
          value: approvalModeLabel(this.state().settings?.mode ?? ''),
          detail: approvalModeDetail(this.state().settings),
          choices: approvalModeChoices(this.state().settings),
          selected: this.state().settings?.mode ?? '',
          disabled: this.state().saving || this.state().loading || this.state().settings === null,
          onSelect: (key: string): void => { void this.controller.setMode(key); },
        })
      }
      if (this.state().rules?.length) {
        ModelSettingsRow({
          title: t('Rules'), value: String(this.state().rules?.length), chevron: true,
          onTap: (): void => { this.openRules(); },
        })
      }
    }
    .width('100%')
    .backgroundColor(appearance.tokens().card)
    .borderRadius(12)
  }
}
