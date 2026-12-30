// Advanced computer/model settings layout, kept separate from the bot form's draft lifecycle.
import { t } from '../../i18n/i18n';
import { ErrorText } from '../../uikit/controls';
import { ModelMenuRow, ModelSectionLabel, ModelSettingsRow } from '../models/ui/model-controls';
import type { ModelMenuChoice } from '../models/ui/model-controls';
import { thinkingLevelLabel } from '../models/ui/model-controls';
import type { BotModelState } from '../models/chat/chat-model-rules';
import { BotComputerSettings } from './BotComputerSettings';
import { ExecutionSettings } from './ExecutionSettings';
import type { BotExecutionConfigurationView } from './computer-settings-rules';

@ComponentV2
export struct BotAdvancedSettings {
  @Param botId: string = '';
  @Param spaceId: string = '';
  @Param computerMode: string = 'team';
  @Param canEdit: boolean = true;
  @Param access: string = '';
  @Param modelState: BotModelState | null = null;
  @Param lockedModel: string = '';
  @Param modelValue: string = '';
  @Param thinkingValue: string = '';
  @Param thinkingChoices: ModelMenuChoice[] = [];
  @Param modelError: string = '';
  @Event onOpenModel: () => void = (): void => {};
  @Event onThinking: (level: string) => void = (): void => {};
  @Event onComputerModeChange: (mode: string) => void = (): void => {};
  @Local executionConfiguration: BotExecutionConfigurationView | null = null;

  build() {
    Column({ space: 20 }) {
      ExecutionSettings({
        botId: this.botId, spaceId: this.spaceId, modelError: this.modelError,
        onConfiguration: (configuration: BotExecutionConfigurationView | null): void => {
          this.executionConfiguration = configuration;
        },
      })
      if (this.executionConfiguration === null) {
        ModelSectionLabel({ label: t('Model') })
        Column() {
          if (this.lockedModel) {
            ModelSettingsRow({ title: t('Model'), value: this.lockedModel, disabled: true, interactive: false })
          } else {
            ModelSettingsRow({ title: t('Model'), value: this.modelValue, chevron: true, disabled: !this.canEdit,
              onTap: (): void => { this.onOpenModel(); } })
            if (this.thinkingChoices.length > 0) {
              ModelMenuRow({ label: t('Thinking'), value: thinkingLevelLabel(this.thinkingValue),
                choices: this.thinkingChoices, selected: this.thinkingValue, disabled: !this.canEdit,
                onSelect: (level: string): void => { this.onThinking(level); } })
            }
          }
        }
        .width('100%').clip(true).borderRadius(12)
        if (this.modelError) ErrorText({ message: this.modelError })
      }
      BotComputerSettings({
        botId: this.botId, spaceId: this.spaceId, computerMode: this.computerMode,
        canEdit: this.canEdit, access: this.access,
        onComputerModeChange: (mode: string): void => { this.onComputerModeChange(mode); },
      })
    }
    .width('100%')
  }
}
