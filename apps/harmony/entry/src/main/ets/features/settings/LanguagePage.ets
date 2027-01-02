// B10: the app language (mobile language.tsx). A choice applies at once on this device and is
// then written to the account, so mail follows the app's language; a failed write waits for the
// next change rather than undoing the choice. System follows the device language.
import { appearance } from '../../uikit/theme';
import { ErrorText } from '../../uikit/controls';
import { ModelPageHeader, ModelSettingsRow } from '../models/ui/model-controls';
import { currentLocale, localePreference, setLocalePreference, t } from '../../i18n/i18n';
import { SHIPPED_LOCALES } from '../../i18n/i18n';
import { appLocaleLabel, reportUiLocale } from '../../i18n/ui-locale';
import { updateAccountPreferences } from './account-preferences';

@ComponentV2
export struct LanguagePage {
  @Param stack: NavPathStack = new NavPathStack();
  @Local saving: boolean = false;
  @Local error: string = '';

  private async apply(code: string): Promise<void> {
    if (this.saving || code === localePreference()) {
      return;
    }
    this.saving = true;
    this.error = '';
    try {
      await setLocalePreference(code);
      // Emails follow the app's language too; a failure leaves the next change to save it.
      void reportUiLocale((): string => currentLocale(),
        async (locale: string): Promise<void> => {
          const input: Record<string, Object> = {};
          input['locale'] = locale;
          await updateAccountPreferences(input);
        }).catch((): void => {});
    } catch (err) {
      this.error = t('Could not change language');
    } finally {
      this.saving = false;
    }
  }

  build() {
    NavDestination() {
      Column() {
        ModelPageHeader({
          title: t('Language'),
          onBack: (): void => { this.stack.pop(); },
        })
        Scroll() {
          Column({ space: 16 }) {
            Column() {
              ModelSettingsRow({
                title: t('System'), selected: localePreference() === 'system', disabled: this.saving,
                onTap: (): void => { void this.apply('system'); },
              })
              ForEach(SHIPPED_LOCALES, (code: string): void => {
                ModelSettingsRow({
                  title: appLocaleLabel(code), selected: localePreference() === code, disabled: this.saving,
                  onTap: (): void => { void this.apply(code); },
                })
              }, (code: string): string => code)
            }
            .width('100%')
            .backgroundColor(appearance.tokens().card)
            .borderRadius(12)
            ErrorText({ message: this.error })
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
