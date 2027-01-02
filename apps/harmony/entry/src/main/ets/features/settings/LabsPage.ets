// B10: Labs (mobile labs.tsx): the finished features this deployment lets the account opt into.
// A switch saves the account at once and answers with it, so it keeps its value even if a later
// read fails. Features this release no longer know stay saved and unlisted.
import { appearance } from '../../uikit/theme';
import { ErrorText } from '../../uikit/controls';
import { ModelPageHeader, ModelToggleRow } from '../models/ui/model-controls';
import { t } from '../../i18n/i18n';
import { app } from '../../app/app-state';
import { RpcError, errorText } from '../../net/errors';
import { updateAccountPreferences } from './account-preferences';
import { hasLab, labDetail, labTitle, labToggleInput, parseLabs } from './labs-rules';

@ComponentV2
export struct LabsPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Local saving: boolean = false;
  @Local error: string = '';

  private async toggle(feature: string, enabled: boolean): Promise<void> {
    if (this.saving || app.me === null || app.me.labs === undefined) {
      return;
    }
    this.saving = true;
    this.error = '';
    try {
      await updateAccountPreferences(labToggleInput(feature, enabled));
    } catch (err) {
      this.error = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not save'));
    } finally {
      this.saving = false;
    }
  }

  build() {
    NavDestination() {
      Column() {
        ModelPageHeader({
          title: t('Labs'),
          onBack: (): void => { this.stack.pop(); },
        })
        Scroll() {
          Column({ space: 16 }) {
            if (app.me?.labs !== undefined && parseLabs(app.me.labsAvailable).length) {
              Column() {
                ForEach(parseLabs(app.me.labsAvailable), (feature: string): void => {
                  ModelToggleRow({
                    label: labTitle(feature), detail: labDetail(feature), value: hasLab(app.me?.labs, feature),
                    disabled: this.saving,
                    onChange: (value: boolean): void => { void this.toggle(feature, value); },
                  })
                }, (feature: string): string => feature)
              }
              .width('100%')
              .backgroundColor(appearance.tokens().card)
              .borderRadius(12)
            }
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
