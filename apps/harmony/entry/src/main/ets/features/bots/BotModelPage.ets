// Bot-level model picker. It reuses B01's real model state and immediate bots/update writes; a
// successful model pick returns to Chat settings, whose model and Thinking labels read the same store.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { chatModelStore } from '../../stores/chat-model-store';
import type { ChatModelChoice } from '../models/chat/chat-model-rules';
import { collapseChatModelChoices, filterChatModelChoices } from '../models/chat/chat-model-rules';
import { openModelConnection } from '../models/model-navigation';
import type { ThreadRoute } from '../chat/thread-route';
import {
  ModelMenuRow,
  ModelPageHeader,
  ModelSearchField,
  ModelSettingsRow,
  thinkingLevelLabel,
} from '../models/ui/model-controls';
import type { ModelMenuChoice } from '../models/ui/model-controls';

@ComponentV2
export struct BotModelPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param botId: string = '';
  @Param spaceId: string = '';
  @Local expandedProviders: string[] = [];
  private shownOnce: boolean = false;

  aboutToAppear(): void {
    void chatModelStore.load(this.botId, this.spaceId);
  }

  private onShown(): void {
    if (this.shownOnce) void chatModelStore.load(this.botId, this.spaceId);
    this.shownOnce = true;
  }

  private collapsed() {
    return collapseChatModelChoices(chatModelStore.choices, chatModelStore.selectedKey, this.expandedProviders);
  }

  private visible(): ChatModelChoice[] {
    return [...this.collapsed().visible,
      ...filterChatModelChoices(chatModelStore.connectChoices, chatModelStore.query)];
  }

  private thinkingChoices(): ModelMenuChoice[] {
    return (chatModelStore.state?.thinkingLevels ?? []).map((level: string): ModelMenuChoice => ({
      key: level, label: thinkingLevelLabel(level),
    }));
  }

  private openCli(choice: ChatModelChoice): void {
    const provider = choice.provider ?? choice.key.slice('connect:'.length);
    if (!provider) return;
    const requestId = openModelConnection({
      provider: provider, credentialId: null,
      makeDefault: (chatModelStore.me?.needsModel === true || chatModelStore.me?.starterCredits === true)
        && chatModelStore.credentials.length === 0,
      scope: 'account', returnOnSaved: true,
    });
    const route: ThreadRoute = { botId: '', groupId: '', title: '', requestId: requestId };
    this.stack.pushPathByName('modelConnection', route);
  }

  private async select(choice: ChatModelChoice): Promise<void> {
    if (choice.connect === true) {
      this.openCli(choice);
      return;
    }
    if (await chatModelStore.selectModel(choice)) this.stack.pop();
  }

  build() {
    NavDestination() {
      Column({ space: 12 }) {
        ModelPageHeader({ title: t('Model'), onBack: (): void => { this.stack.pop(); } })
        if (chatModelStore.loading && !chatModelStore.loaded) {
          Row() {
            LoadingProgress().width(28).height(28).color(appearance.tokens().foreground)
          }.width('100%').justifyContent(FlexAlign.Center).padding(30)
        } else if (chatModelStore.modelLocked) {
          ModelSettingsRow({
            title: t('Model'), value: chatModelStore.chipLabel, disabled: true, interactive: false,
          })
          .clip(true)
          .borderRadius(12)
        } else {
          if ((chatModelStore.state?.thinkingLevels.length ?? 0) > 0) {
            ModelMenuRow({
              label: t('Thinking'), value: thinkingLevelLabel(chatModelStore.thinking),
              choices: this.thinkingChoices(), selected: chatModelStore.thinking,
              disabled: chatModelStore.pending,
              onSelect: (level: string): void => { void chatModelStore.setThinking(level); },
            })
            .clip(true)
            .borderRadius(12)
          }
          if (chatModelStore.state?.nothingConnected === true) {
            ModelSettingsRow({ title: t('Connect a model'), chevron: true,
              onTap: (): void => { this.stack.pushPathByName('models', null); } })
              .clip(true)
              .borderRadius(12)
          }
          if (chatModelStore.choices.length + chatModelStore.connectChoices.length >= 6
            || chatModelStore.query) {
            ModelSearchField({ value: chatModelStore.query,
              onChange: (value: string): void => { chatModelStore.query = value; } })
          }
          List() {
            ForEach(this.visible(), (choice: ChatModelChoice): void => {
              ListItem() {
                ModelSettingsRow({
                  title: choice.modelLabel ?? choice.title ?? choice.label,
                  detail: choice.images === false ? t("Can't read images") : choice.providerLabel ?? '',
                  value: choice.connect === true ? t('Connect') : '',
                  chevron: choice.connect === true, selected: choice.key === chatModelStore.selectedKey,
                  disabled: chatModelStore.pending,
                  onTap: (): void => { void this.select(choice); },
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
        ErrorText({ message: chatModelStore.error })
      }
      .width('100%')
      .height('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 20 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
    .onShown((): void => { this.onShown(); })
  }
}
