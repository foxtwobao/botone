// Approval rules and mode for the account or one Space override. Read first; edits live in menus.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { spaceStore } from '../../stores/space-store';
import type { SpaceSummaryView } from '../../contract/decode';
import type { ApprovalRuleView } from '../../contract/decode-approvals';
import { ApprovalController } from './approval-controller';
import type { ApprovalState } from './approval-controller';
import { approvalTransport } from './approval-transport';
import { approvalRuleApplies, approvalRuleEffectChoices, approvalRuleGroups,
  approvalRulePath, approvalRuleTitle } from './approval-rules';
import type { ApprovalRuleGroup } from './approval-rules';
import { ModelMenuRow, ModelPageHeader, ModelSectionLabel, ModelSettingsRow } from '../models/ui/model-controls';
import type { ModelMenuChoice } from '../models/ui/model-controls';
import type { ThreadRoute } from '../chat/thread-route';

function groupTitle(effect: string): string {
  if (effect === 'always_allow') return t('Always allow');
  if (effect === 'require_approval') return t('Always ask');
  return t('Blocked');
}

function modeLabel(mode: string): string {
  if (mode === 'never') return t('Never ask');
  if (mode === 'auto') return t('Auto');
  if (mode === 'ask') return t('Ask');
  return '';
}

function ruleTitle(rule: ApprovalRuleView): string {
  const title = approvalRuleTitle(rule);
  if (title === 'Every site') return t('Every site');
  if (title === 'Tool rule') return t('Tool rule');
  if (title === 'App tool') return t('App tool');
  return title;
}

@ComponentV2
struct ApprovalRuleRow {
  @Param rule: ApprovalRuleView = { id: '', effect: '', matchKind: '', matchValue: '', createdAt: '' };
  @Param disabled: boolean = false;
  @Event onChange: (effect: string) => void = (_effect: string): void => {};
  @Event onRemove: () => void = (): void => {};

  @Builder
  menu() {
    Menu() {
      ForEach(approvalRuleEffectChoices(this.rule), (effect: string): void => {
        MenuItem({ content: groupTitle(effect) })
          .selected(this.rule.effect === effect)
          .selectIcon(true)
          .contentFontColor(appearance.tokens().foreground)
          .onClick((): void => { this.onChange(effect); })
      }, (effect: string): string => effect)
      MenuItem({ content: t('Remove') })
        .contentFontColor(appearance.tokens().destructive)
        .onClick((): void => { this.onRemove(); })
    }
  }

  private optionsAccessibility(): string {
    const values: Record<string, string | number> = { 'name': ruleTitle(this.rule) };
    return t('{name} options', values);
  }

  build() {
    Row() {
      ModelSettingsRow({
        title: ruleTitle(this.rule),
        detail: approvalRulePath(this.rule),
        disabled: this.disabled,
        interactive: false,
      })
        .layoutWeight(1)
        .bindMenu(this.menu)
      Text('⋯')
        .fontSize(24)
        .fontColor(appearance.tokens().mutedForeground)
        .width(44)
        .height(44)
        .textAlign(TextAlign.Center)
        .accessibilityText(this.optionsAccessibility())
        .bindMenu(this.menu)
    }
    .width('100%')
    .backgroundColor(appearance.tokens().card)
  }
}

@ComponentV2
export struct ApprovalsPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param spaceId: string = '';
  @Local revision: number = 0;
  @Local selectedSpace: string = '';
  private controller: ApprovalController = new ApprovalController(approvalTransport);
  private configured: boolean = false;
  private active: boolean = false;
  private offController: (() => void) | null = null;

  aboutToAppear(): void {
    this.active = true;
    if (!this.configured) {
      this.selectedSpace = this.spaceId;
      this.controller.configure(this.selectedSpace ? 'space' : 'account', this.selectedSpace);
      this.configured = true;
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

  private state(): ApprovalState {
    void this.revision;
    return this.controller.snapshot();
  }

  private scopeChoices(): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [{ key: '', label: t('Account') }];
    for (const space of spaceStore.spaces) {
      const choice: ModelMenuChoice = { key: space.id, label: space.name };
      choices.push(choice);
    }
    return choices;
  }

  private scopeValue(): string {
    if (!this.selectedSpace) return t('Account');
    return spaceStore.spaces.find((space: SpaceSummaryView): boolean => space.id === this.selectedSpace)?.name
      ?? t('Unavailable Space');
  }

  private modeChoices(): ModelMenuChoice[] {
    const settings = this.state().settings;
    const choices: ModelMenuChoice[] = [{ key: 'never', label: t('Never ask') }];
    if (settings?.checkerAvailable || settings?.mode === 'auto') {
      choices.push({ key: 'auto', label: t('Auto') });
    }
    choices.push({ key: 'ask', label: t('Ask') });
    return choices;
  }

  private modeDetail(): string {
    const settings = this.state().settings;
    if (settings?.mode === 'auto' && !settings.checkerAvailable) {
      return t('Add a model in Settings to use this.');
    }
    if (settings?.mode === 'auto') {
      return t('A model approves routine actions and asks you about the rest.');
    }
    if (settings?.mode === 'never' && (settings.awayMode === 'ask' || settings.awayMode === 'auto')) {
      return t('In your chats, asks only before purchases and the first use of your computer.');
    }
    if (settings?.mode === 'never') {
      return t('Asks only before purchases and the first use of your computer. Only Block rules apply.');
    }
    if (settings?.mode === 'ask') {
      return t('Asks before sending, spending or changing anything in your apps.');
    }
    return '';
  }

  private openRules(): void {
    if (!this.state().rules || this.state().followingAccount || this.state().error) return;
    const route: ThreadRoute = { botId: '', groupId: '', title: '', spaceId: this.selectedSpace || undefined };
    this.stack.pushPathByName('approvalRuleAdd', route);
  }

  private openModels(): void {
    const route: ThreadRoute = { botId: '', groupId: '', title: '', spaceId: this.selectedSpace || undefined };
    this.stack.pushPathByName('models', route);
  }

  build() {
    NavDestination() {
      Column({ space: 18 }) {
        ModelPageHeader({
          title: t('Approvals'),
          actionLabel: this.state().rules !== null && !this.state().followingAccount ? t('Add rule') : '',
          actionEnabled: !this.state().saving && !this.state().error,
          onBack: (): void => { this.stack.pop(); },
          onAction: (): void => { this.openRules(); },
        })
        Scroll() {
          Column({ space: 18 }) {
            ModelMenuRow({
              label: t('Approval scope'),
              value: this.scopeValue(),
              choices: this.scopeChoices(),
              selected: this.selectedSpace,
              disabled: this.state().saving,
              onSelect: (key: string): void => {
                if (key === this.selectedSpace) return;
                this.selectedSpace = key;
                this.controller.configure(key ? 'space' : 'account', key);
                void this.controller.load();
              },
            })
            if (this.state().followingAccount) {
              Text(t('This Space follows the account.'))
                .fontSize(typeScale.secondary.fontSize)
                .fontColor(appearance.tokens().mutedForeground)
                .width('100%')
            } else if (this.state().loading && this.state().rules === null) {
              Row({ space: 10 }) {
                LoadingProgress().width(24).height(24).color(appearance.tokens().foreground)
                Text(t('Loading…'))
                  .fontSize(typeScale.secondary.fontSize)
                  .fontColor(appearance.tokens().mutedForeground)
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .padding(24)
            } else if (this.state().error && this.state().rules === null) {
              ErrorText({ message: this.state().error })
              ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => {
                void this.controller.load();
              } })
            } else if (this.state().rules !== null) {
              Column() {
                ModelMenuRow({
                  label: t('Approvals'),
                  value: modeLabel(this.state().settings?.mode ?? ''),
                  choices: this.modeChoices(),
                  selected: this.state().settings?.mode ?? '',
                  disabled: this.state().saving || this.state().loading || this.state().settings === null,
                  onSelect: (key: string): void => { void this.controller.setMode(key); },
                })
              }
              .width('100%')
              .backgroundColor(appearance.tokens().card)
              .borderRadius(12)
              if (this.modeDetail()) {
                Text(this.modeDetail())
                  .fontSize(typeScale.secondary.fontSize)
                  .fontColor(appearance.tokens().mutedForeground)
                  .width('100%')
              }
              if (this.state().settings?.mode === 'auto' && this.state().settings?.checkerAvailable === false) {
                ModelSettingsRow({ title: t('Models'), chevron: true, onTap: (): void => { this.openModels(); } })
              }
              if (this.state().error) ErrorText({ message: this.state().error })
              ForEach(approvalRuleGroups(this.state().rules ?? []), (group: ApprovalRuleGroup): void => {
                Column({ space: 6 }) {
                  ModelSectionLabel({ label: `${groupTitle(group.effect)} · ${group.rules.length}` })
                  Column() {
                    ForEach(group.rules, (rule: ApprovalRuleView): void => {
                      ApprovalRuleRow({
                        rule: rule,
                        disabled: this.state().saving || this.state().loading
                          || !approvalRuleApplies(this.state().settings?.mode ?? null, rule.effect, this.state().settings?.awayMode),
                        onChange: (effect: string): void => { void this.controller.changeRule(rule, effect); },
                        onRemove: (): void => { void this.controller.removeRule(rule); },
                      })
                    }, (rule: ApprovalRuleView): string => rule.id)
                  }
                  .width('100%')
                  .clip(true)
                  .borderRadius(12)
                }
                .width('100%')
              }, (group: ApprovalRuleGroup): string => group.effect)
            }
          }
          .width('100%')
          .padding({ bottom: 32 })
        }
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20, top: 12 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
