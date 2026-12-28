// Bots pinned to their own model, shared by Models and the connected model-account page.
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { t } from '../../../i18n/i18n';
import { modelsPageStore } from '../../../stores/models-page-store';
import { ModelSecondaryText, ModelSettingsRow } from '../ui/model-controls';

@ComponentV2
export struct ModelBotsSection {
  private pinnedBotsText(): string {
    const values: Record<string, string | number> = {};
    values['count'] = modelsPageStore.pinnedBots.length;
    values['names'] = modelsPageStore.pinnedBots.map((bot): string => bot.name).join(', ');
    return t('{count, plural, one {# bot has its own model: {names}} other {# bots have their own model: {names}}}',
      values);
  }

  private movedBotsText(): string {
    const values: Record<string, string | number> = {};
    values['moved'] = modelsPageStore.movedBots;
    return t('{moved, plural, one {# bot now uses the space default.} other {# bots now use the space default.}}',
      values);
  }

  private failedBotsText(): string {
    const values: Record<string, string | number> = {};
    values['failedNames'] = modelsPageStore.failedBots.map((bot): string => bot.name).join(', ');
    return t('Could not switch {failedNames}. Try again.', values);
  }

  private switchBotsTitle(count: number): string {
    const values: Record<string, string | number> = {};
    values['count'] = count;
    return t('{count, plural, one {Switch # bot to the space default?} other {Switch # bots to the space default?}}',
      values);
  }

  private confirm(): void {
    const buttons: AlertDialogButtonOptions[] = [
      { value: t('Cancel'), action: (): void => {} },
      { value: t('Switch'), action: (): void => { void modelsPageStore.switchBotsToDefault(); } },
    ];
    this.getUIContext().showAlertDialog({
      title: this.switchBotsTitle(modelsPageStore.pinnedBots.length),
      message: t('Their own model is cleared. You can pick one again in each bot.'),
      autoCancel: true,
      buttons: buttons,
    });
  }

  build() {
    if (modelsPageStore.pinnedBots.length > 0 || modelsPageStore.movedBots > 0) {
      Column({ space: 6 }) {
        Text(t('Bot models')).fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground).width('100%').padding({ left: 4 })
        if (modelsPageStore.pinnedBots.length > 0) {
          if (modelsPageStore.failedBots.length > 0) {
            ModelSecondaryText({ text: this.failedBotsText(), warning: true })
            ModelSettingsRow({ title: modelsPageStore.switchingBots ? t('Switching…') : t('Retry'),
              tinted: true, disabled: modelsPageStore.switchingBots,
              onTap: (): void => { void modelsPageStore.switchBotsToDefault(); } })
          } else {
            ModelSecondaryText({ text: this.pinnedBotsText() })
            ModelSettingsRow({ title: modelsPageStore.switchingBots ? t('Switching…') : t('Use space default'),
              tinted: true, disabled: modelsPageStore.switchingBots,
              onTap: (): void => { this.confirm(); } })
          }
        }
        if (modelsPageStore.movedBots > 0) ModelSecondaryText({ text: this.movedBotsText() })
      }.width('100%')
    }
  }
}
