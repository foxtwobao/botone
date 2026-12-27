// Bot-level model picker. Selection returns through the owner's ephemeral request and becomes a
// bot-settings draft; only that screen's Save writes bots/update.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { closeModelPicker, modelPickerRequest } from '../models/model-navigation';
import type { ModelPickerRequest } from '../models/model-navigation';
import type { ChatModelChoice } from '../models/chat/chat-model-rules';
import { collapseChatModelChoices, filterChatModelChoices } from '../models/chat/chat-model-rules';
import type { ThreadRoute } from '../chat/thread-route';
import {
  ModelPageHeader,
  ModelSearchField,
  ModelSettingsRow,
} from '../models/ui/model-controls';

@ComponentV2
export struct BotModelPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param botId: string = '';
  @Param spaceId: string = '';
  @Param requestId: string = '';
  @Local expandedProviders: string[] = [];
  @Local query: string = '';

  aboutToDisappear(): void {
    closeModelPicker(this.requestId);
  }

  private request(): ModelPickerRequest | undefined {
    return modelPickerRequest(this.requestId);
  }

  private collapsed() {
    const request = this.request();
    return collapseChatModelChoices(filterChatModelChoices(request?.choices ?? [], this.query),
      request?.selectedKey ?? '', this.expandedProviders);
  }

  private visible(): ChatModelChoice[] {
    return [...this.collapsed().visible,
      ...filterChatModelChoices(this.request()?.connectChoices ?? [], this.query)];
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
        ModelPageHeader({ title: t('Model'), onBack: (): void => { this.stack.pop(); } })
        ErrorText({ message: this.request() === undefined ? t('Could not load model settings') : '' })
        if ((this.request()?.choices.length ?? 0) === 0
          && (this.request()?.connectChoices?.length ?? 0) === 0) {
          ModelSettingsRow({ title: t('Connect a model'), chevron: true,
            onTap: (): void => { this.stack.pushPathByName('models', null); } })
            .clip(true)
            .borderRadius(12)
        }
        if ((this.request()?.choices.length ?? 0) + (this.request()?.connectChoices?.length ?? 0) >= 6
          || this.query) {
          ModelSearchField({ value: this.query,
            onChange: (value: string): void => { this.query = value; } })
        }
        List() {
          ForEach(this.visible(), (choice: ChatModelChoice): void => {
            ListItem() {
              ModelSettingsRow({
                title: choice.modelLabel ?? choice.title ?? choice.label,
                detail: choice.images === false ? t("Can't read images") : choice.providerLabel ?? '',
                value: choice.connect === true ? t('Connect') : '',
                chevron: choice.connect === true, selected: choice.key === this.request()?.selectedKey,
                onTap: (): void => { this.select(choice); },
              })
            }
          }, (choice: ChatModelChoice): string => choice.key || 'space-default')
          ForEach(this.collapsed().collapsedProviders, (provider: string): void => {
            ListItem() {
              ModelSettingsRow({ title: t('Show more'), detail: provider, tinted: true,
                onTap: (): void => {
                  if (!this.expandedProviders.includes(provider)) {
                    this.expandedProviders = [...this.expandedProviders, provider];
                  }
                } })
            }
          }, (provider: string): string => `show-more:${provider}`)
          if (this.visible().length === 0) {
            ListItem() {
              Text(t('No matching models'))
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
      .width('100%')
      .height('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 20 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
