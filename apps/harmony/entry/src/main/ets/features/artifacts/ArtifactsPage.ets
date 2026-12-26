import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { ChatAvatar } from '../../uikit/avatar';
import { t } from '../../i18n/i18n';
import { formatActivityRelativeTime } from '../../i18n/dates';
import { rosterStore } from '../../stores/roster-store';
import { ArtifactsStore } from '../../stores/artifacts-store';
import type { ArtifactView } from '../../contract/decode-artifacts';
import type { BotView } from '../../contract/decode';
import { artifactTypeLabel } from '../../thread/attachments';
import { mediaArtifactGallery } from './artifact-rules';
import type { ArtifactGalleryTarget } from './artifact-rules';
import type { ThreadRoute } from '../chat/thread-route';
import { ModelPageHeader, ModelSearchField } from '../models/ui/model-controls';

@ComponentV2
struct ArtifactRow {
  @Param item: ArtifactView | null = null;
  @Param botName: string = '';
  @Param deleting: boolean = false;
  @Event onOpen: () => void = (): void => {};
  @Event onDelete: () => void = (): void => {};

  build() {
    if (this.item !== null) {
      Row({ space: 12 }) {
        Text(artifactTypeLabel(this.item.mimeType))
          .fontSize(typeScale.caption.fontSize)
          .fontWeight(FontWeight.Medium)
          .fontColor(appearance.tokens().mutedForeground)
          .textAlign(TextAlign.Center)
          .width(40)
          .height(40)
          .backgroundColor(appearance.tokens().muted)
          .borderRadius(10)
        Column({ space: 4 }) {
          Row({ space: 6 }) {
            Text(this.item.name)
              .fontSize(typeScale.body.fontSize)
              .fontColor(appearance.tokens().foreground)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (this.item.versionCount > 1) {
              Text(`v${this.item.version}`)
                .fontSize(typeScale.caption.fontSize)
                .fontColor(appearance.tokens().mutedForeground)
            }
          }
          .width('100%')
          if (this.item.description) {
            Text(this.item.description)
              .fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().mutedForeground)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          Row({ space: 6 }) {
            if (this.botName && this.item.botId) {
              ChatAvatar({ name: this.botName, color: this.botColor(), diameter: 14 })
              Text(this.botName)
                .fontSize(typeScale.caption.fontSize)
                .fontColor(appearance.tokens().mutedForeground)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
            } else {
              Blank().layoutWeight(1)
            }
            Text(formatActivityRelativeTime(this.item.createdAt, Date.now()))
              .fontSize(typeScale.caption.fontSize)
              .fontColor(appearance.tokens().faintForeground)
          }
          .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 4, right: 4, top: 12, bottom: 12 })
      .opacity(this.deleting ? 0.5 : 1)
      .accessibilityText(this.botName ? `${this.item.name}, ${this.botName}` : this.item.name)
      .accessibilityDescription(t('Long press to delete'))
      .onClick((): void => { this.onOpen(); })
      .gesture(LongPressGesture().onAction((): void => { this.onDelete(); }))
    }
  }

  private botColor(): string {
    return rosterStore.bots.find((bot): boolean => bot.id === this.item?.botId)?.color ?? '';
  }
}

@ComponentV2
export struct ArtifactsPage {
  @Param stack: NavPathStack = new NavPathStack();
  /** B06 passes this optional bot filter directly. */
  @Param botId: string = '';
  @Local store: ArtifactsStore = new ArtifactsStore();
  @Local refreshing: boolean = false;
  private opened: boolean = false;

  aboutToAppear(): void {
    this.store.start();
    if (!this.opened) {
      this.opened = true;
      this.store.activeBotId = this.botId;
      void this.store.load();
    } else {
      this.store.refresh();
    }
  }

  aboutToDisappear(): void {
    this.store.stop();
  }

  @Monitor('store.refreshing')
  onRefreshingChange(): void {
    this.refreshing = this.store.refreshing;
  }

  private open(item: ArtifactView): void {
    const route: ThreadRoute = { botId: '', groupId: '', title: '', artifactId: item.id };
    const gallery = mediaArtifactGallery(this.store.filtered);
    if (gallery.length > 1 && (item.mimeType.startsWith('image/') || item.mimeType === 'video/mp4')) {
      route.gallery = JSON.stringify(gallery.map((entry: ArtifactView): ArtifactGalleryTarget => {
        const target: ArtifactGalleryTarget = { id: entry.id, name: entry.name, mimeType: entry.mimeType };
        return target;
      }));
    }
    this.stack.pushPathByName('artifact', route);
  }

  private botName(item: ArtifactView): string {
    if (this.store.activeBotId || !item.botId) return '';
    return rosterStore.bots.find((bot): boolean => bot.id === item.botId)?.name ?? '';
  }

  private confirmDelete(item: ArtifactView): void {
    const names: Record<string, string | number> = {};
    names['name'] = item.name;
    const counts: Record<string, string | number> = {};
    counts['count'] = item.versionCount;
    this.getUIContext().showAlertDialog({
      title: t('Delete "{name}"?', names),
      message: item.versionCount > 1
        ? t('This deletes all {count} versions of this artifact. This can\'t be undone.', counts)
        : t('This can\'t be undone.'),
      autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Delete'), fontColor: appearance.tokens().destructive,
          action: (): void => {
            void this.store.remove(item).then((ok: boolean): void => {
              if (!ok && this.store.deleteError) {
                this.getUIContext().showAlertDialog({
                  title: t('Could not delete this artifact'), message: this.store.deleteError,
                  confirm: { value: t('OK'), action: (): void => {} },
                });
              }
            });
          } },
      ],
    });
  }

  @Builder
  sourceFilter() {
    Row({ space: 4 }) {
      ForEach([false, true], (bots: boolean): void => {
        Text(bots ? t('Made by bots') : t('All files'))
          .fontSize(typeScale.secondary.fontSize)
          .fontWeight(this.store.madeByBots === bots ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.store.madeByBots === bots
            ? appearance.tokens().foreground : appearance.tokens().mutedForeground)
          .textAlign(TextAlign.Center)
          .padding({ top: 8, bottom: 8 })
          .layoutWeight(1)
          .borderRadius(9)
          .backgroundColor(this.store.madeByBots === bots
            ? appearance.tokens().background : Color.Transparent)
          .accessibilityText(bots ? t('Made by bots') : t('All files'))
          .onClick((): void => { this.store.setMadeByBots(bots); })
      }, (bots: boolean): string => bots ? 'bots' : 'all')
    }
    .width('100%')
    .padding(4)
    .backgroundColor(appearance.tokens().muted)
    .borderRadius(12)
  }

  @Builder
  botFilters() {
    Scroll() {
      Row({ space: 8 }) {
        Text(t('All bots'))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().foreground)
          .padding({ left: 12, right: 12, top: 7, bottom: 7 })
          .borderRadius(16)
          .backgroundColor(!this.store.activeBotId ? appearance.tokens().input : appearance.tokens().card)
          .onClick((): void => { this.store.setBot(''); })
        ForEach(rosterStore.bots, (bot: BotView): void => {
          Row({ space: 6 }) {
            ChatAvatar({ name: bot.name, color: bot.color, diameter: 16 })
            Text(bot.name)
              .fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().foreground)
              .maxLines(1)
          }
          .padding({ left: 10, right: 12, top: 6, bottom: 6 })
          .borderRadius(16)
          .backgroundColor(this.store.activeBotId === bot.id
            ? appearance.tokens().input : appearance.tokens().card)
          .accessibilityText(bot.name)
          .onClick((): void => { this.store.setBot(bot.id); })
        }, (bot: BotView): string => bot.id)
      }
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
  }

  @Builder
  listContent() {
    List({ space: 0 }) {
      if (this.store.items === null) {
        ListItem() {
          Column({ space: 12 }) {
            if (this.store.error) {
              ErrorText({ message: this.store.error })
              ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.store.load(); } })
            } else {
              LoadingProgress().width(28).height(28).color(appearance.tokens().foreground)
            }
          }
          .width('100%').padding(32).alignItems(HorizontalAlign.Center)
        }
      } else {
        ForEach(this.store.filtered, (item: ArtifactView): void => {
          ListItem() {
            ArtifactRow({ item: item, botName: this.botName(item), deleting: this.store.deletingId === item.id,
              onOpen: (): void => { this.open(item); }, onDelete: (): void => { this.confirmDelete(item); } })
          }
        }, (item: ArtifactView): string => item.id)
        if (this.store.filtered.length === 0) {
          ListItem() {
            Column({ space: 10 }) {
              Text(this.store.searchPageFailed ? t('Could not load artifacts.')
                : this.store.query.trim() || this.store.madeByBots ? t('No matching artifacts') : t('No artifacts yet'))
                .fontSize(typeScale.body.fontSize)
                .fontColor(appearance.tokens().mutedForeground)
              if (this.store.searchPageFailed) {
                ActionButton({ label: t('Try again.'), kind: 'secondary', onTap: (): void => { this.store.retrySearch(); } })
              }
            }
            .width('100%').padding(32).alignItems(HorizontalAlign.Center)
          }
        }
        if (this.store.refreshError) {
          ListItem() { ErrorText({ message: this.store.refreshError }) }
        }
        if (this.store.loadingMore) {
          ListItem() {
            LoadingProgress().width(24).height(24).color(appearance.tokens().mutedForeground)
              .width('100%').padding(16)
          }
        }
      }
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .onReachEnd((): void => { void this.store.loadMore(); })
  }

  build() {
    NavDestination() {
      Column({ space: 12 }) {
        ModelPageHeader({ title: t('Artifacts'), onBack: (): void => { this.stack.pop(); } })
        ModelSearchField({ value: this.store.query, placeholder: t('Search artifacts…'),
          onChange: (value: string): void => { this.store.setQuery(value); } })
        if (this.store.items === null || this.store.items.length > 0 || this.store.madeByBots
          || this.store.activeBotId || this.store.query.trim()) {
          this.sourceFilter()
          this.botFilters()
        }
        Refresh({ refreshing: this.refreshing }) {
          this.listContent()
        }
        .layoutWeight(1)
        .onRefreshing((): void => {
          this.refreshing = true;
          this.store.refresh();
        })
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20, bottom: 12 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
