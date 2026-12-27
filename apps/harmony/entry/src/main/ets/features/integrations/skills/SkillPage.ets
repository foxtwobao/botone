// One SKILL.md editor: personal/organization skills are editable, built-in and plugin skills read only.
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../../uikit/controls';
import { t } from '../../../i18n/i18n';
import { ModelPageHeader, ModelSecondaryText, ModelToggleRow } from '../../models/ui/model-controls';
import { integrationSender } from '../catalog/integration-transport';
import { SkillController } from './skills-controller';
import type { SkillEditorState } from './skills-controller';
import { NEW_SKILL_TEMPLATE, skillCanSave, skillDeleteAction } from './skill-rules';

@ComponentV2
export struct SkillPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param skillId: string = '';
  @Param spaceId: string = '';
  @Local revision: number = 0;
  @Local draft: string = NEW_SKILL_TEMPLATE;
  @Local edited: boolean = false;
  @Local forOrganization: boolean = false;
  private controller: SkillController = new SkillController(integrationSender(this.spaceId), this.skillId, this.spaceId);
  private active: boolean = false;
  private off: (() => void) | null = null;

  aboutToAppear(): void {
    this.active = true;
    if (this.off === null) {
      this.off = this.controller.subscribe((): void => { if (this.active) this.revision += 1; });
    }
    void this.load();
  }

  private async load(): Promise<void> {
    await this.controller.load();
    if (!this.active || this.edited) return;
    this.draft = this.state().skill?.content ?? (this.skillId ? '' : NEW_SKILL_TEMPLATE);
  }

  aboutToDisappear(): void {
    this.active = false;
    this.off?.();
    this.off = null;
    this.controller.cancel();
  }

  private state(): SkillEditorState {
    void this.revision;
    return this.controller.snapshot();
  }

  private content(): string {
    void this.revision;
    return this.edited ? this.draft : this.state().skill?.content ?? (this.skillId ? '' : NEW_SKILL_TEMPLATE);
  }

  private readOnly(): boolean {
    return this.state().skill?.readOnly === true;
  }

  private unloaded(): boolean {
    return Boolean(this.skillId) && this.state().skill === null;
  }

  private canSave(): boolean {
    return !this.state().busy && skillCanSave(this.skillId, this.state().skill, this.content());
  }

  private title(): string {
    return this.state().skill?.name ?? (this.skillId ? '' : t('New skill'));
  }

  private nameValues(): Record<string, string | number> {
    const values: Record<string, string | number> = {};
    values['name'] = this.state().skill?.name ?? '';
    return values;
  }

  private async save(): Promise<void> {
    const result = await this.controller.save(this.content(), this.forOrganization);
    if (result.ok && result.created && this.active) this.stack.pop();
  }

  private confirmDelete(): void {
    const action = skillDeleteAction(this.state().skill);
    if (!action) return;
    this.getUIContext().showAlertDialog({
      title: action === 'remove' ? t('Remove {name}?', this.nameValues()) : t('Delete {name}?', this.nameValues()),
      message: '', autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        {
          value: action === 'remove' ? t('Remove') : t('Delete'), fontColor: appearance.tokens().destructive,
          action: (): void => {
            void this.controller.remove().then((ok: boolean): void => { if (ok && this.active) this.stack.pop(); });
          },
        },
      ],
    });
  }

  build() {
    NavDestination() {
      Column({ space: 14 }) {
        ModelPageHeader({
          title: this.title(), actionLabel: this.readOnly() ? '' : t('Save'), actionEnabled: this.canSave(),
          actionBusy: this.state().busy === 'save', onBack: (): void => { this.stack.pop(); },
          onAction: (): void => { void this.save(); },
        })
        Scroll() {
          Column({ space: 14 }) {
            if (!this.skillId && (this.state().canShare || this.forOrganization)) {
              ModelToggleRow({
                label: t('Share with organization'), value: this.forOrganization, disabled: Boolean(this.state().busy),
                onChange: (value: boolean): void => { this.forOrganization = value; },
              })
            }
            if (this.state().skill?.organization) ModelSecondaryText({ text: t('Organization') })
            if (this.state().loading && this.unloaded()) ModelSecondaryText({ text: t('Loading…') })
            if (!this.unloaded()) {
              TextArea({ text: this.content() })
                .width('100%')
                .height(360)
                .padding(14)
                .borderRadius(12)
                .backgroundColor(appearance.tokens().card)
                .fontColor(appearance.tokens().foreground)
                .fontSize(typeScale.body.fontSize)
                .fontFamily('monospace')
                .enabled(!this.readOnly() && !this.state().busy)
                .accessibilityText('SKILL.md')
                .onChange((value: string): void => {
                  this.draft = value;
                  this.edited = true;
                })
            }
            if (this.state().error) {
              ErrorText({ message: this.state().error })
              if (this.unloaded() && !this.state().loading) {
                ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.load(); } })
              }
            }
            if (skillDeleteAction(this.state().skill)) {
              ActionButton({
                label: skillDeleteAction(this.state().skill) === 'remove' ? t('Remove') : t('Delete'),
                kind: 'destructive', busy: this.state().busy === 'remove', disabled: Boolean(this.state().busy),
                onTap: (): void => { this.confirmDelete(); },
              })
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
