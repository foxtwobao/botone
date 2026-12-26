// Per-model limits, capabilities and thinking; Save appears only for a dirty draft.
import { appearance } from '../../uikit/theme';
import { ActionButton, ErrorText, Field } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { ModelSettingsStore } from '../../stores/model-settings-store';
import { ModelMenuRow, ModelPageHeader, ModelSecondaryText, ModelSettingsRow,
  ModelToggleRow, thinkingLevelLabel } from './ui/model-controls';
import type { ModelMenuChoice } from './ui/model-controls';

@ComponentV2
export struct ModelSettingsPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param credentialId: string = '';
  @Param modelId: string = '';
  @Param spaceId: string = '';
  @Local store: ModelSettingsStore = new ModelSettingsStore();
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.store.open(this.credentialId, this.modelId, this.spaceId);
    void this.store.load();
  }

  aboutToDisappear(): void {
    this.active = false;
  }

  @Monitor('store.removed')
  onRemoved(): void {
    if (this.store.removed && this.active) this.stack.pop();
  }

  private thinkingChoices(): ModelMenuChoice[] {
    return this.store.thinkingLevels.map((level: string): ModelMenuChoice => ({
      key: level, label: thinkingLevelLabel(level),
    }));
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 18 }) {
          ModelPageHeader({ title: this.store.title,
            actionLabel: this.store.dirty && this.store.loaded ? t('Save') : '',
            actionBusy: this.store.pending, actionEnabled: !this.store.loading && !this.store.pending,
            onBack: (): void => { this.stack.pop(); },
            onAction: (): void => { void this.store.save(); } })
          if (this.store.loading && !this.store.loaded) {
            Row() {
              LoadingProgress().width(28).height(28).color(appearance.tokens().foreground)
            }
            .width('100%').justifyContent(FlexAlign.Center).padding(30)
          } else if (this.store.loaded) {
            Field({ label: t('Context limit'), value: this.store.fields.contextWindow,
              placeholder: this.store.defaults.contextWindow?.toString() ?? '', numeric: true,
              maxLength: 10, disabled: this.store.pending || this.store.loading,
              onChange: (value: string): void => { this.store.updateText('contextWindow', value); } })
            Field({ label: t('Maximum output tokens'), value: this.store.fields.maxTokens,
              placeholder: this.store.defaults.maxTokens?.toString() ?? '', numeric: true,
              maxLength: 10, disabled: this.store.pending || this.store.loading,
              onChange: (value: string): void => { this.store.updateText('maxTokens', value); } })
            if (this.store.capabilities) {
              Column() {
                ModelToggleRow({ label: t('Supports images'), value: this.store.fields.images,
                  disabled: this.store.pending || this.store.loading,
                  onChange: (value: boolean): void => { this.store.updateImages(value); } })
                ModelMenuRow({ label: t('Thinking'),
                  value: thinkingLevelLabel(this.store.fields.thinkingLevel),
                  choices: this.thinkingChoices(), selected: this.store.fields.thinkingLevel,
                  disabled: this.store.pending || this.store.loading,
                  onSelect: (level: string): void => { this.store.updateThinking(level); } })
              }
              .width('100%').clip(true).borderRadius(12)
            }
            if (this.store.fields.images) {
              Field({ label: t('Maximum images per request'), value: this.store.fields.maxImagesPerPrompt,
                numeric: true, maxLength: 4, disabled: this.store.pending || this.store.loading,
                onChange: (value: string): void => { this.store.updateText('maxImagesPerPrompt', value); } })
            }
            if (this.store.hasOwnSettings) {
              ActionButton({ label: t('Reset to defaults'), kind: 'secondary',
                disabled: this.store.pending || this.store.loading,
                onTap: (): void => { void this.store.reset(); } })
            }
          }
          ErrorText({ message: this.store.error })
          if (!this.store.error && this.store.notice) {
            ModelSecondaryText({ text: this.store.notice })
          }
          if (this.store.error && !this.store.loaded) {
            ModelSettingsRow({ title: t('Retry'), disabled: this.store.loading,
              onTap: (): void => { void this.store.load(); } })
          }
        }
        .width('100%')
        .padding(20)
      }
      .width('100%').height('100%')
      .backgroundColor(appearance.tokens().background)
      .scrollBar(BarState.Off)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
