import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { formatActivityRelativeTime } from '../../i18n/dates';
import { ModelPageHeader } from '../models/ui/model-controls';
import type { ThreadRoute } from '../chat/thread-route';
import { decodePageDetail, type PageSummaryView } from '../../contract/decode-pages';
import { rpc, captureContext } from '../../net/rpc';
import { contextIsCurrent } from '../../query/query-cache';
import { safePageUrl } from './page-bridge-rules';
import { PagesStore } from '../../stores/pages-store';
import { pageListScopeLabel, pageSharingLabel, PAGE_TITLE_MAX_LENGTH } from './page-rules';
import { putClipboard } from '../chat/bubble-clipboard';

@ComponentV2
export struct PagesPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param botId: string = '';
  @Param groupId: string = '';
  @Param spaceId: string = '';
  @Local store: PagesStore = new PagesStore();
  @Local problem: string = '';
  private copyAttempt: number = 0;
  @Local renamingId: string = '';
  @Local renameDraft: string = '';

  aboutToAppear(): void {
    this.store.setScope(this.botId, this.groupId, this.spaceId);
    this.store.start();
    void this.store.load(true);
  }

  aboutToDisappear(): void {
    this.copyAttempt += 1;
    this.store.stop();
  }

  @Monitor('botId', 'groupId', 'spaceId')
  onScopeChange(): void {
    this.copyAttempt += 1;
    this.problem = '';
    this.renamingId = '';
    this.renameDraft = '';
    this.store.setScope(this.botId, this.groupId, this.spaceId);
    void this.store.load(true);
  }

  private route(page: PageSummaryView): ThreadRoute {
    return {
      botId: this.botId, groupId: this.groupId, title: page.title, pageId: page.id, spaceId: this.spaceId,
    };
  }

  private open(page: PageSummaryView): void {
    this.stack.pushPathByName('page', this.route(page));
  }

  private share(page: PageSummaryView): void {
    this.stack.pushPathByName('pageShare', this.route(page));
  }

  private askRename(page: PageSummaryView): void {
    this.renamingId = page.id;
    this.renameDraft = page.title;
  }

  private async commitRename(): Promise<void> {
    const pageId = this.renamingId;
    const title = this.renameDraft.trim();
    this.renamingId = '';
    const page = this.store.items.find((item: PageSummaryView): boolean => item.id === pageId);
    if (!page || !title || title === page.title) return;
    this.problem = '';
    const current = this.store.captureScope();
    try {
      await this.store.rename(pageId, title);
    } catch (err) {
      if (current()) this.problem = t('Could not rename the page.');
    }
  }

  private async copyLink(page: PageSummaryView): Promise<void> {
    const attempt = ++this.copyAttempt;
    this.problem = '';
    const current = this.store.captureScope();
    try {
      const context = await captureContext(this.spaceId || null);
      if (attempt !== this.copyAttempt || !contextIsCurrent(context)) return;
      const input: Record<string, Object> = {};
      input['pageId'] = page.id;
      input['link'] = true;
      const detail = decodePageDetail(await rpc('pages/get', input, { context: context }) as Object);
      if (attempt !== this.copyAttempt || !contextIsCurrent(context)) return;
      if (detail !== null && detail.id === page.id && detail.visibility === 'link' && detail.shareUrl !== null
        && /^https?:/i.test(detail.shareUrl) && safePageUrl(detail.shareUrl)) {
        const copied = await putClipboard(detail.shareUrl);
        if (attempt !== this.copyAttempt || !contextIsCurrent(context)) return;
        if (!copied) this.problem = t('Could not copy the link.');
      } else {
        this.share(page);
      }
    } catch (err) {
      if (attempt === this.copyAttempt && current()) this.problem = t('Could not copy the link.');
    }
  }

  private async togglePin(page: PageSummaryView): Promise<void> {
    this.problem = '';
    const current = this.store.captureScope();
    try {
      await this.store.pin(page.id, !page.pinned);
    } catch (err) {
      if (current()) this.problem = t('Could not pin the page.');
    }
  }

  private confirmDelete(page: PageSummaryView): void {
    this.getUIContext().showAlertDialog({
      title: t('Delete {name}?', { 'name': page.title }),
      message: t('Its link stops working. This cannot be undone.'),
      autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Delete'), fontColor: appearance.tokens().destructive, action: (): void => {
          void this.remove(page);
        } },
      ],
    });
  }

  private async remove(page: PageSummaryView): Promise<void> {
    this.problem = '';
    const current = this.store.captureScope();
    try {
      await this.store.remove(page.id);
    } catch (err) {
      if (current()) this.problem = t('Could not delete the page.');
    }
  }

  private rowDetail(page: PageSummaryView): string {
    const sharing = pageSharingLabel(page.visibility, page.spaceWide);
    const updated = formatActivityRelativeTime(page.updatedAt, Date.now());
    return sharing ? `${sharing} · ${updated}` : updated;
  }

  @Builder
  pageMenu(page: PageSummaryView) {
    Menu() {
      MenuItem({ content: t('Open') }).onClick((): void => { this.open(page); })
      MenuItem({ content: t('Rename') }).onClick((): void => { this.askRename(page); })
      MenuItem({ content: t('Share') }).onClick((): void => { this.share(page); })
      if (page.visibility === 'link') {
        MenuItem({ content: t('Copy link') }).onClick((): void => { void this.copyLink(page); })
      }
      MenuItem({ content: page.pinned ? t('Unpin from chat list') : t('Pin to chat list') })
        .onClick((): void => { void this.togglePin(page); })
      MenuItem({ content: t('Delete') })
        .contentFontColor(appearance.tokens().destructive)
        .onClick((): void => { this.confirmDelete(page); })
    }
  }

  @Builder
  pageRow(page: PageSummaryView) {
    Row({ space: 8 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(page.title)
            .fontSize(typeScale.body.fontSize)
            .fontColor(appearance.tokens().foreground)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          Text(this.rowDetail(page))
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize('16vp')
          .fontColor([appearance.tokens().mutedForeground])
          .accessibilityLevel('no')
      }
      .layoutWeight(1)
      .constraintSize({ minHeight: 44 })
      .accessibilityText(page.title)
      .onClick((): void => { this.open(page); })
      Text('⋯')
        .fontSize(24)
        .fontColor(appearance.tokens().foreground)
        .width(44)
        .height(44)
        .textAlign(TextAlign.Center)
        .accessibilityText(t('More actions'))
        .bindMenu(this.pageMenu(page))
    }
    .width('100%')
    .constraintSize({ minHeight: 60 })
    .padding({ left: 16, right: 8, top: 10, bottom: 10 })
    .backgroundColor(appearance.tokens().card)
    .borderRadius(12)
  }

  @Builder
  renameSheet() {
    Column({ space: 16 }) {
      Text(t('Rename'))
        .fontSize(typeScale.headline.fontSize)
        .fontColor(appearance.tokens().foreground)
        .width('100%')
      TextInput({ text: $$this.renameDraft, placeholder: t('Title') })
        .height(44)
        .maxLength(PAGE_TITLE_MAX_LENGTH)
        .fontSize(typeScale.body.fontSize)
        .backgroundColor(appearance.tokens().card)
        .borderRadius(10)
        .accessibilityText(t('Title'))
      ErrorText({ message: this.problem })
      ActionButton({
        label: t('Save'), kind: 'primary',
        disabled: this.renameDraft.trim().length === 0,
        onTap: (): void => { void this.commitRename(); },
      })
    }
    .width('100%')
    .padding(16)
    .backgroundColor(appearance.tokens().background)
  }

  build() {
    NavDestination() {
      Column({ space: 12 }) {
        ModelPageHeader({
          title: t('Pages'),
          onBack: (): void => { this.stack.pop(); },
        })
        ErrorText({ message: this.problem || this.store.actionError })
        if (this.store.loading && this.store.items.length === 0) {
          LoadingProgress().width(28).height(28).color(appearance.tokens().foreground)
        } else if (this.store.error) {
          ErrorText({ message: this.store.error })
          ActionButton({
            label: t('Try again'), kind: 'secondary',
            onTap: (): void => { void this.store.load(true); },
          })
        } else if (this.store.items.length === 0) {
          Text(pageListScopeLabel(this.botId, this.groupId))
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .padding(16)
        } else {
          Scroll() {
            Column({ space: 8 }) {
              ForEach(this.store.items, (page: PageSummaryView): void => {
                this.pageRow(page)
              }, (page: PageSummaryView): string => `${page.id}-${page.title}-${page.pinned}-${page.visibility}-${page.updatedAt}`)
              if (this.store.nextCursor) {
                ActionButton({
                  label: t('Show more'), kind: 'secondary', busy: this.store.loadingMore,
                  onTap: (): void => { void this.store.loadMore(); },
                })
              }
            }
            .width('100%')
            .padding({ bottom: 28 })
          }
          .layoutWeight(1)
        }
      }
      .width('100%')
      .height('100%')
      .padding(16)
      .backgroundColor(appearance.tokens().background)
      .bindSheet(this.renamingId !== '', this.renameSheet(), {
        height: SheetSize.MEDIUM, showClose: true,
        onWillDismiss: (action: DismissSheetAction): void => {
          this.renamingId = '';
          action.dismiss();
        },
      })
    }
    .hideTitleBar(true)
  }
}
