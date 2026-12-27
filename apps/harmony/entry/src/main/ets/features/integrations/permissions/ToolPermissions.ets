// Shared app tool permission editor used by integration detail and MCP personal tool lists.
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { ErrorText } from '../../../uikit/controls';
import { t } from '../../../i18n/i18n';
import type { AppPermissionToolView } from '../../../contract/decode-integrations';
import type { ApprovalRuleView } from '../../../contract/decode-approvals';
import { ModelMenuRow, ModelSectionLabel } from '../../models/ui/model-controls';
import type { ModelMenuChoice } from '../../models/ui/model-controls';
import { integrationSender } from '../catalog/integration-transport';
import { ToolPermissionsController } from './tool-permissions-controller';
import type { ToolPermissionState } from './tool-permissions-controller';
import { appToolInfo, appToolPermissionDisabled, groupAppPermissionTools } from './tool-permission-rules';
import type { AppToolGroup } from './tool-permission-rules';
import { IntegrationCompactButton } from '../catalog/integration-controls';

@ComponentV2
struct ToolPermissionRow {
  @Param tool: AppPermissionToolView = { name: '', description: '', approvalKey: '' };
  @Param rules: ApprovalRuleView[] = [];
  @Param slug: string = '';
  @Param mode: string = '';
  @Param disabled: boolean = false;
  @Param compact: boolean = false;
  @Event onChange: (key: string, permission: string) => void = (_key: string, _permission: string): void => {};

  private choices(): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [{ key: 'default', label: t('Default') }];
    choices.push({ key: 'always_allow', label: t('Allow'), disabled: appToolPermissionDisabled(this.mode, 'always_allow') });
    choices.push({ key: 'require_approval', label: t('Ask'), disabled: appToolPermissionDisabled(this.mode, 'require_approval') });
    choices.push({ key: 'deny', label: t('Block'), disabled: appToolPermissionDisabled(this.mode, 'deny') });
    return choices;
  }

  private value(): string {
    const value = appToolInfo(this.tool, this.rules, this.slug).value;
    return this.choices().find((choice: ModelMenuChoice): boolean => choice.key === value)?.label ?? t('Default');
  }

  build() {
    Column({ space: 4 }) {
      ModelMenuRow({
        label: appToolInfo(this.tool, this.rules, this.slug).label,
        value: this.value(), choices: this.choices(), selected: appToolInfo(this.tool, this.rules, this.slug).value,
        disabled: this.disabled || !appToolInfo(this.tool, this.rules, this.slug).key,
        onSelect: (key: string): void => {
          if (!appToolPermissionDisabled(this.mode, key)) {
            this.onChange(appToolInfo(this.tool, this.rules, this.slug).key, key);
          }
        },
      })
      if (!this.compact && appToolInfo(this.tool, this.rules, this.slug).description) {
        Text(appToolInfo(this.tool, this.rules, this.slug).description)
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .maxLines(2)
          .padding({ left: 16, right: 16, bottom: 8 })
          .width('100%')
      }
    }
    .width('100%')
    .backgroundColor(appearance.tokens().card)
  }
}

@ComponentV2
export struct ToolPermissions {
  @Param tools: AppPermissionToolView[] = [];
  @Param slug: string = '';
  @Param compact: boolean = false;
  @Param spaceId: string = '';
  @Local revision: number = 0;
  @Local readsOpen: boolean = false;
  @Local otherOpen: boolean = false;
  private controller: ToolPermissionsController = new ToolPermissionsController(integrationSender(this.spaceId));
  private active: boolean = false;
  private off: (() => void) | null = null;

  aboutToAppear(): void {
    this.active = true;
    if (this.off === null) {
      this.off = this.controller.subscribe((): void => { if (this.active) this.revision += 1; });
    }
    void this.controller.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.off?.();
    this.off = null;
    this.controller.cancel();
  }

  private state(): ToolPermissionState {
    void this.revision;
    return this.controller.snapshot();
  }

  @Builder
  private permissionGroup(group: AppToolGroup) {
    Column() {
      Row() {
        Text(group.key === 'reads' ? t('Reads') : t('Other actions'))
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().foreground)
          .layoutWeight(1)
        SymbolGlyph($r((group.key === 'reads' ? this.readsOpen : this.otherOpen) ? 'sys.symbol.chevron_down' : 'sys.symbol.chevron_right'))
          .fontSize('16vp')
          .fontColor([appearance.tokens().mutedForeground])
      }
      .width('100%')
      .constraintSize({ minHeight: 48 })
      .padding({ left: 16, right: 12 })
      .accessibilityText(group.key === 'reads' ? t('Reads') : t('Other actions'))
      .onClick((): void => {
        if (group.key === 'reads') this.readsOpen = !this.readsOpen;
        else this.otherOpen = !this.otherOpen;
      })
      if (group.key === 'reads' ? this.readsOpen : this.otherOpen) {
        ForEach(group.tools, (tool: AppPermissionToolView): void => {
          ToolPermissionRow({
            tool: tool, rules: this.state().effective?.rules ?? [], slug: this.slug, mode: this.state().effective?.mode ?? '',
            disabled: this.state().loading || this.state().saving || Boolean(this.state().error),
            onChange: (key: string, permission: string): void => { void this.controller.change(key, permission); },
          })
        }, (tool: AppPermissionToolView): string => tool.approvalKey || tool.name)
      }
    }
    .width('100%')
    .backgroundColor(appearance.tokens().card)
  }

  build() {
    Column({ space: 10 }) {
      if (!this.compact) {
        ModelSectionLabel({ label: t('Tool permissions') })
        if (this.readsOpen || this.otherOpen) {
          Text(t('Other approval rules still apply.'))
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .width('100%')
        }
      }
      if (this.state().effective?.mode === 'never') {
        Text(t('Only Block rules apply in Never ask.'))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .width('100%')
      }
      if (this.state().loading && this.state().effective === null) {
        LoadingProgress().width(24).height(24).color(appearance.tokens().foreground)
      } else if (this.compact) {
        ForEach(groupAppPermissionTools(this.tools), (group: AppToolGroup): void => {
          ForEach(group.tools, (tool: AppPermissionToolView): void => {
            ToolPermissionRow({
              tool: tool, rules: this.state().effective?.rules ?? [], slug: this.slug, mode: this.state().effective?.mode ?? '',
              compact: true, disabled: this.state().loading || this.state().saving || Boolean(this.state().error),
              onChange: (key: string, permission: string): void => { void this.controller.change(key, permission); },
            })
          }, (tool: AppPermissionToolView): string => tool.approvalKey || tool.name)
        }, (group: AppToolGroup): string => group.key)
      } else {
        ForEach(groupAppPermissionTools(this.tools), (group: AppToolGroup): void => {
          this.permissionGroup(group)
        }, (group: AppToolGroup): string => group.key)
      }
      if (this.state().error) {
        ErrorText({ message: this.state().error })
        IntegrationCompactButton({ label: t('Retry'), onTap: (): void => { void this.controller.load(); } })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
