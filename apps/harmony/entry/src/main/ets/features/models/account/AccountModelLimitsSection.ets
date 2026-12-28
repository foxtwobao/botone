// Per-model context/output/thinking overrides saved through /api/model-account/settings.
import { t } from '../../../i18n/i18n';
import type { ModelCredentialView } from '../../../contract/decode-models';
import { modelAccountStore } from '../../../stores/model-account-store';
import { ActionButton, Field } from '../../../uikit/controls';
import { ModelMenuRow, ModelSecondaryText, thinkingLevelLabel } from '../ui/model-controls';
import type { ModelMenuChoice } from '../ui/model-controls';
import { accountLimitModels, accountLimitsForDraft, canResetAccountLimits } from './model-account-rules';
import { modelSettingsThinkingLevels } from '../settings/model-settings-form';
import type { ConnectionModelView } from '../settings/model-settings-form';

@ComponentV2
export struct AccountModelLimitsSection {
  @Param credential: ModelCredentialView | null = null;
  @Event onSaved: () => void = (): void => {};

  private models(): ConnectionModelView[] {
    return this.credential === null ? [] : accountLimitModels(this.credential);
  }

  private choices(): ModelMenuChoice[] {
    return this.models().map((model: ConnectionModelView): ModelMenuChoice => ({
      key: model.id, label: model.id,
    }));
  }

  private thinkingChoices(): ModelMenuChoice[] {
    if (this.credential === null) return [];
    const choices: ModelMenuChoice[] = [{ key: '', label: t('Default') }];
    for (const level of modelSettingsThinkingLevels(this.credential, undefined, '')) {
      choices.push({ key: level, label: thinkingLevelLabel(level) });
    }
    return choices;
  }

  private thinkingLabel(): string {
    const level = modelAccountStore.limitDraft?.thinkingLevel ?? null;
    return level === null ? t('Default') : thinkingLevelLabel(level);
  }

  private valid(): boolean {
    const draft = modelAccountStore.limitDraft;
    return draft !== null && accountLimitsForDraft(draft) !== null;
  }

  private limitMessage(): string {
    if (modelAccountStore.limitError) return modelAccountStore.limitError;
    return modelAccountStore.limitDraft !== null && !this.valid()
      ? t('Enter positive whole numbers. Output must be below the context limit.') : '';
  }

  private canReset(): boolean {
    const draft = modelAccountStore.limitDraft;
    return this.credential !== null && draft !== null && canResetAccountLimits(this.credential, draft.id);
  }

  private save(resetDefaults: boolean): void {
    if (this.credential === null) return;
    void modelAccountStore.saveLimits(this.credential, resetDefaults).then((saved: boolean): void => {
      if (saved) this.onSaved();
    });
  }

  build() {
    if (this.credential !== null && this.models().length > 0) {
      Column({ space: 12 }) {
        ModelMenuRow({ label: t('Model options'), value: modelAccountStore.limitDraft?.id ?? t('Choose a model'),
          choices: this.choices(), selected: modelAccountStore.limitDraft?.id ?? '',
          disabled: modelAccountStore.limitSaving,
          onSelect: (id: string): void => {
            if (this.credential !== null) modelAccountStore.selectLimitModel(this.credential, id);
          } })
        if (modelAccountStore.limitDraft !== null) {
          Field({ label: t('Context limit'), placeholder: '262144', value: modelAccountStore.limitDraft!.context,
            disabled: modelAccountStore.limitSaving, maxLength: 10,
            onChange: (value: string): void => { modelAccountStore.editLimit('context', value); } })
          Field({ label: t('Maximum output tokens'), placeholder: '4096', value: modelAccountStore.limitDraft!.output,
            disabled: modelAccountStore.limitSaving, maxLength: 10,
            onChange: (value: string): void => { modelAccountStore.editLimit('output', value); } })
          ModelMenuRow({ label: t('Thinking'), value: this.thinkingLabel(), choices: this.thinkingChoices(),
            selected: modelAccountStore.limitDraft!.thinkingLevel ?? '', disabled: modelAccountStore.limitSaving,
            onSelect: (level: string): void => { modelAccountStore.editLimit('thinking', level || null); } })
          ModelSecondaryText({ text: this.limitMessage(), warning: true })
          ActionButton({ label: t('Save'), busy: modelAccountStore.limitSaving, disabled: !this.valid(),
            onTap: (): void => { this.save(false); } })
          if (this.canReset()) {
            ActionButton({ label: t('Restore defaults'), kind: 'secondary', disabled: modelAccountStore.limitSaving,
              onTap: (): void => { this.save(true); } })
          }
        }
      }.width('100%')
    }
  }
}
