// Built-in and reviewed server templates, grouped exactly like the Expo settings page.
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../../uikit/controls';
import { ModelPageHeader } from '../../models/ui/model-controls';
import { botTemplatesStore } from '../../../stores/bot-templates-store';
import type { BotTemplateListingView } from '../../../contract/decode-bot-templates';
import { groupBotTemplates, templateName, templateSummary } from './bot-template-rules';
import type { BotTemplateGroupView } from './bot-template-rules';
import { BotTemplateIcon } from './TemplateAddsSection';
import type { ThreadRoute } from '../../chat/thread-route';
import { t } from '../../../i18n/i18n';

@ComponentV2
export struct BotTemplatesPage {
  @Param stack: NavPathStack = new NavPathStack();
  private shownOnce: boolean = false;

  aboutToAppear(): void {
    botTemplatesStore.start();
    void botTemplatesStore.load();
  }

  aboutToDisappear(): void {
    botTemplatesStore.stop();
  }

  private onShown(): void {
    if (this.shownOnce) void botTemplatesStore.load();
    this.shownOnce = true;
  }

  private open(template: BotTemplateListingView): void {
    const route: ThreadRoute = {
      botId: '', groupId: '', title: templateName(template), templateId: template.id,
    };
    this.stack.pushPathByName('botTemplate', route);
  }

  @Builder
  templateRow(template: BotTemplateListingView) {
    Row({ space: 12 }) {
      BotTemplateIcon({ templateId: template.id, dimension: 40 })
      Column({ space: 3 }) {
        Text(templateName(template))
          .fontSize(typeScale.body.fontSize)
          .fontWeight(FontWeight.Medium)
          .fontColor(appearance.tokens().foreground)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(templateSummary(template))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize('16vp')
        .fontColor([appearance.tokens().mutedForeground])
    }
    .width('100%')
    .constraintSize({ minHeight: 64 })
    .padding({ left: 14, right: 12, top: 10, bottom: 10 })
    .accessibilityText(`${templateName(template)}, ${templateSummary(template)}`)
    .onClick((): void => { this.open(template); })
  }

  build() {
    NavDestination() {
      Column({ space: 14 }) {
        ModelPageHeader({ title: t('Bot templates'), onBack: (): void => { this.stack.pop(); } })
        Scroll() {
          Column({ space: 14 }) {
            if (botTemplatesStore.loading && !botTemplatesStore.loaded) {
              Row() {
                LoadingProgress().width(28).height(28).color(appearance.tokens().foreground)
              }
              .width('100%').padding(30).justifyContent(FlexAlign.Center)
            }
            if (botTemplatesStore.error) {
              ErrorText({ message: botTemplatesStore.error })
              ActionButton({ label: t('Retry'), kind: 'secondary',
                onTap: (): void => { void botTemplatesStore.load(); } })
            }
            if (botTemplatesStore.loaded && botTemplatesStore.templates.length === 0) {
              Text(t('No bot templates yet.'))
                .fontSize(typeScale.secondary.fontSize)
                .fontColor(appearance.tokens().mutedForeground)
                .width('100%')
                .padding(24)
            }
            ForEach(groupBotTemplates(botTemplatesStore.templates), (group: BotTemplateGroupView): void => {
              Column({ space: 7 }) {
                if (group.key === 'shared') {
                  Text(t('Shared on this server'))
                    .fontSize(typeScale.secondary.fontSize)
                    .fontColor(appearance.tokens().mutedForeground)
                    .width('100%')
                    .padding({ left: 4 })
                }
                Column() {
                  ForEach(group.templates, (template: BotTemplateListingView): void => {
                    this.templateRow(template)
                  }, (template: BotTemplateListingView): string => template.id)
                }
                .width('100%')
                .clip(true)
                .borderRadius(12)
                .backgroundColor(appearance.tokens().card)
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }, (group: BotTemplateGroupView): string => group.key)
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
    .onShown((): void => { this.onShown(); })
  }
}
