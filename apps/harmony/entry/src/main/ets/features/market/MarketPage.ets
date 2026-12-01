// MarketPage (M14): the bot market's list, grouped by the contract's category order with each
// group's heading. A row's Added mark comes from the answer's own botId; the row opens the
// listing page. Copy reuses catalog msgids where they exist; the rest live in harmony-strings.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ChatAvatar } from '../../uikit/avatar';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { MARKET_BOT, MARKET_CATEGORY_ENGINEERING, MARKET_CATEGORY_OPERATIONS,
  MARKET_CATEGORY_SALES, MARKET_EMPTY_CATALOG } from '../../i18n/harmony-strings';
import { marketStore } from '../../stores/market-store';
import { groupCatalogEntries } from './market-rules';
import type { MarketCatalogEntryView } from '../../contract/decode-market';
import type { ThreadRoute } from '../chat/thread-route';

function categoryLabel(category: string): string {
  if (category === 'personal') {
    return t('Personal');
  }
  if (category === 'engineering') {
    return t(MARKET_CATEGORY_ENGINEERING);
  }
  if (category === 'sales') {
    return t(MARKET_CATEGORY_SALES);
  }
  return t(MARKET_CATEGORY_OPERATIONS);
}

@ComponentV2
export struct MarketPage {
  @Param stack: NavPathStack = new NavPathStack();

  aboutToAppear(): void {
    marketStore.start();
    void marketStore.load();
  }

  aboutToDisappear(): void {
    marketStore.stop();
  }

  private openListing(slug: string): void {
    const route: ThreadRoute = { botId: '', groupId: '', title: '', slug: slug };
    this.stack.pushPathByName('marketBot', route);
  }

  /** The groups in the contract's category order; a group missing from the order is dropped. */
  private groups(): MarketCatalogEntryView[][] {
    const groups = groupCatalogEntries(marketStore.entries);
    return groups ?? [];
  }

  private categoryOf(group: MarketCatalogEntryView[]): string {
    return group.length > 0 ? group[0].category : '';
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 16 }) {
          Row({ space: 12 }) {
            SymbolGlyph($r('sys.symbol.chevron_left'))
              .fontSize('24vp')
              .fontColor([appearance.tokens().foreground])
              .padding({ left: 8, right: 8 })
              .accessibilityText(t('Back'))
              .onClick((): void => {
                this.stack.pop();
              })
            Text(MARKET_BOT)
              .fontSize(typeScale.title.fontSize)
              .fontWeight(FontWeight.Bold)
              .fontColor(appearance.tokens().foreground)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
          if (marketStore.loading && !marketStore.loaded) {
            Row({ space: 10 }) {
              LoadingProgress().width(24).height(24).color(appearance.tokens().foreground)
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .padding(30)
          }
          ErrorText({ message: marketStore.error })
          if (marketStore.error) {
            ActionButton({
              label: t('Retry'),
              kind: 'secondary',
              onTap: (): void => {
                void marketStore.load();
              },
            })
          }
          if (marketStore.loaded && marketStore.entries.length === 0) {
            Text(MARKET_EMPTY_CATALOG)
              .fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().mutedForeground)
              .width('100%')
              .padding({ top: 24 })
          }
          ForEach(this.groups(), (group: MarketCatalogEntryView[]): void => {
            Column({ space: 4 }) {
              Text(categoryLabel(this.categoryOf(group)))
                .fontSize(typeScale.secondary.fontSize)
                .fontColor(appearance.tokens().mutedForeground)
                .width('100%')
                .padding({ left: 16, right: 16, top: 8, bottom: 4 })
              Column() {
                ForEach(group, (entry: MarketCatalogEntryView): void => {
                  Row({ space: 12 }) {
                    // Not a bot yet: the avatar reads the palette fallback, not an identity color.
                    ChatAvatar({ kind: 'bot', name: entry.name, color: '', diameter: 40 })
                    Column({ space: 2 }) {
                      Text(entry.name)
                        .fontSize(typeScale.body.fontSize)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(appearance.tokens().foreground)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(entry.tagline)
                        .fontSize(typeScale.secondary.fontSize)
                        .fontColor(appearance.tokens().mutedForeground)
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    if (entry.botId !== null) {
                      Text(t('Added'))
                        .fontSize(typeScale.secondary.fontSize)
                        .fontColor(appearance.tokens().mutedForeground)
                    }
                  }
                  .width('100%')
                  .padding({ left: 16, right: 16, top: 12, bottom: 12 })
                  .onClick((): void => {
                    this.openListing(entry.slug);
                  })
                }, (entry: MarketCatalogEntryView): string => entry.slug)
              }
              .width('100%')
              .backgroundColor(appearance.tokens().card)
              .borderRadius(12)
            }
            .width('100%')
          }, (group: MarketCatalogEntryView[]): string => this.categoryOf(group))
        }
        .width('100%')
        .padding(20)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(appearance.tokens().background)
      .scrollBar(BarState.Off)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
