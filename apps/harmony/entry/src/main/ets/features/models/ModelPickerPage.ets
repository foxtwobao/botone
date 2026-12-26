// Generic model picker. The owner supplies typed choices and an in-memory selection callback.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { closeModelPicker, modelPickerRequest } from './model-navigation';
import type { ModelPickerRequest } from './model-navigation';
import type { ChatModelChoice } from './chat/chat-model-rules';
import { filterChatModelChoices } from './chat/chat-model-rules';
import type { ThreadRoute } from '../chat/thread-route';
import { ModelPageHeader, ModelSearchField, ModelSecondaryText, ModelSettingsRow } from './ui/model-controls';

@ComponentV2
export struct ModelPickerPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param requestId: string = '';
  @Local query: string = '';

  aboutToDisappear(): void {
    closeModelPicker(this.requestId);
  }

  private request(): ModelPickerRequest | undefined {
    return modelPickerRequest(this.requestId);
  }

  private allChoices(): ChatModelChoice[] {
    const request = this.request();
    return [...(request?.choices ?? []), ...(request?.connectChoices ?? [])];
  }

  private visible(): ChatModelChoice[] {
    return filterChatModelChoices(this.allChoices(), this.query);
  }

  private isConnect(choice: ChatModelChoice): boolean {
    return this.request()?.connectChoices?.some((entry: ChatModelChoice): boolean =>
      entry.key === choice.key) === true;
  }

  private showHeading(choice: ChatModelChoice, index: number, rows: ChatModelChoice[]): boolean {
    if (!choice.providerLabel || choice.providerLabel === this.request()?.providerLabel) return false;
    return index === 0 || rows[index - 1]?.providerLabel !== choice.providerLabel;
  }

  private select(choice: ChatModelChoice): void {
    const request = this.request();
    if (request === undefined) return;
    const result = request.onSelect(choice);
    if (!result.close) return;
    this.stack.pop();
    if (result.connectionRequestId) {
      const route: ThreadRoute = {
        botId: '', groupId: '', title: '', requestId: result.connectionRequestId,
      };
      this.stack.pushPathByName('modelConnection', route);
    }
  }

  build() {
    NavDestination() {
      Column({ space: 12 }) {
        ModelPageHeader({ title: this.request()?.title ?? t('Model'),
          onBack: (): void => { this.stack.pop(); } })
        if (this.request()?.connectionNotice) {
          ModelSecondaryText({ text: this.request()?.connectionNotice ?? '' })
        }
        if (this.allChoices().length >= 6) {
          ModelSearchField({ value: this.query, onChange: (value: string): void => { this.query = value; } })
        }
        if (this.request() === undefined) {
          Text(t('Could not load model settings'))
            .fontSize(typeScale.body.fontSize)
            .fontColor(appearance.tokens().destructive)
            .padding(20)
          ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { this.stack.pop(); } })
        } else {
          List() {
            ForEach(this.visible(), (choice: ChatModelChoice, index: number): void => {
              if (this.showHeading(choice, index, this.visible())) {
                ListItem() {
                  Text(choice.providerLabel)
                    .fontSize(typeScale.secondary.fontSize)
                    .fontColor(appearance.tokens().mutedForeground)
                    .padding({ left: 4, top: 8, bottom: 4 })
                }
              }
              ListItem() {
                ModelSettingsRow({
                  title: choice.modelLabel ?? choice.title ?? choice.label,
                  detail: choice.images === false ? t("Can't read images") : '',
                  value: this.isConnect(choice) ? t('Connect') : '',
                  chevron: this.isConnect(choice), selected: choice.key === this.request()?.selectedKey,
                  onTap: (): void => { this.select(choice); },
                })
              }
            }, (choice: ChatModelChoice): string => choice.key || 'space-default')
            if (this.visible().length === 0) {
              ListItem() {
                Text(this.request()?.emptyMessage ?? t('No matching models'))
                  .fontSize(typeScale.body.fontSize)
                  .fontColor(appearance.tokens().mutedForeground)
                  .textAlign(TextAlign.Center)
                  .width('100%')
                  .padding(24)
              }
            }
          }
          .width('100%')
          .layoutWeight(1)
          .scrollBar(BarState.Off)
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 20 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
