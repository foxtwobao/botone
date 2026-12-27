// Archived chats across Spaces: tap opens a read-only bot thread; long press restores or deletes.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ChatAvatar, previewSnippet } from '../../uikit/avatar';
import { ListSource } from '../../uikit/list-source';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { ModelPageHeader } from '../models/ui/model-controls';
import { t } from '../../i18n/i18n';
import { archivedStore } from '../../stores/archived-store';
import type { ArchivedStore } from '../../stores/archived-store';
import { RosterHolder } from '../../realtime/roster-holder';
import { archivedChatRoute, archivedRowKey } from './archived-rules';
import type { ArchivedRowView } from './archived-rules';
import type { ArchivedDeletionView } from './archived-rules';
import { CreationLock } from '../../query/save-controller';
import { captureContext, rpc } from '../../net/rpc';
import { errorText, RpcError } from '../../net/errors';
import { selectedSpaceId } from '../../net/session';
import { spaceSwitcher } from '../spaces/space-switch-controller';
import { rosterStore } from '../../stores/roster-store';
import type { RemovedGroupView } from '../../contract/decode-bots';

@ComponentV2
export struct ArchivedPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param organizationId: string = '';
  @Param store: ArchivedStore = archivedStore;
  @Local source: ListSource<ArchivedRowView> = new ListSource<ArchivedRowView>([]);
  @Local opening: CreationLock = new CreationLock();
  private holder: RosterHolder = new RosterHolder();
  private offChanges: (() => void) | null = null;
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.source.reload(this.store.rows);
    this.offChanges = this.store.subscribeChanges((): void => {
      this.source.reload(this.store.rows);
    });
    this.holder.start();
    this.store.hold();
    void this.store.load(this.organizationId);
  }

  aboutToDisappear(): void {
    this.active = false;
    this.offChanges?.();
    this.offChanges = null;
    this.holder.stop();
    this.store.release();
    this.store.deletePreview = null;
  }

  private busy(row: ArchivedRowView): boolean {
    return this.store.actionPending || this.opening.pending || this.store.isDeleting(row);
  }

  private async open(row: ArchivedRowView): Promise<void> {
    if (row.kind !== 'bot' || this.busy(row)) return;
    this.store.actionError = '';
    await this.opening.run(async (): Promise<void> => {
      try {
        const context = await captureContext(row.spaceId);
        const input: Record<string, Object> = {};
        input['botId'] = row.id;
        await rpc('threads/get', input, { context: context, skipSpaceAuthRecovery: true });
        if (!this.active || this.store.isDeleting(row)) return;
        if (row.spaceId !== selectedSpaceId()) await spaceSwitcher.switchTo(row.spaceId);
        if (selectedSpaceId() !== row.spaceId) throw new RpcError(t('Could not switch spaces'));
        await rosterStore.load();
        if (!this.active) return;
        this.stack.clear();
        this.stack.pushPathByName('chat', archivedChatRoute(row));
      } catch (err) {
        if (this.active) {
          this.store.actionError = errorText(err instanceof RpcError ? err as RpcError : null,
            t('Could not load bot'));
        }
      }
    });
  }

  private async restore(row: ArchivedRowView): Promise<void> {
    if (this.busy(row) || this.store.restoreBlocked(row)) return;
    if (await this.store.restoreRow(row)) {
      await rosterStore.load();
      if (this.active) void this.store.load(this.organizationId);
    }
  }

  private groupWarning(groups: RemovedGroupView[] | null): string {
    if (groups === null) {
      return t('Groups left with fewer than two active bots are deleted too, including their messages, files, and pages.');
    }
    if (groups.length === 0) return '';
    const names = groups.map((group: RemovedGroupView): string => group.name).join(', ');
    return groups.length === 1
      ? t('The group {names} will be deleted too, including its messages, files, and pages.', { 'names': names })
      : t('The groups {names} will be deleted too, including its messages, files, and pages.', { 'names': names });
  }

  private async confirmDelete(row: ArchivedRowView): Promise<void> {
    if (row.kind !== 'bot' || this.busy(row) || this.store.deletePreview !== null) return;
    this.store.deletePreview = row;
    const groups = await this.store.removalPreview(row);
    if (!this.active || this.store.deletePreview !== row) return;
    const warning = this.groupWarning(groups);
    const detail = t('Its conversation, files, and routines will be permanently deleted. What should happen to its memories?');
    this.getUIContext().showAlertDialog({
      title: t('Delete {name}?', { 'name': row.name }),
      message: warning ? `${warning}\n\n${detail}` : detail,
      autoCancel: false,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground,
          action: (): void => { this.store.deletePreview = null; } },
        { value: t('Keep memories'), fontColor: appearance.tokens().destructive,
          action: (): void => { void this.remove(row, false); } },
        { value: t('Delete memories too'), fontColor: appearance.tokens().destructive,
          action: (): void => { void this.remove(row, true); } },
      ],
    });
  }

  private async remove(row: ArchivedRowView, deleteMemories: boolean): Promise<void> {
    if (await this.store.removeBot(row, deleteMemories)) {
      await rosterStore.load();
      if (this.active) void this.store.load(this.organizationId);
    }
  }

  @Builder
  rowMenu(row: ArchivedRowView) {
    Menu() {
      MenuItem({ content: t('Restore') })
        .enabled(!this.busy(row) && !this.store.restoreBlocked(row))
        .onClick((): void => { void this.restore(row); })
      if (row.kind === 'bot') {
        MenuItem({ content: t('Delete') })
          .contentFontColor(appearance.tokens().destructive)
          .enabled(!this.busy(row) && this.store.deletePreview === null)
          .onClick((): void => { void this.confirmDelete(row); })
      }
    }
  }

  @Builder
  archivedRow(row: ArchivedRowView) {
    Row({ space: 12 }) {
      ChatAvatar({ kind: row.kind, name: row.name, color: row.color, working: false, diameter: 44 })
      Column({ space: 3 }) {
        Text(row.name)
          .fontSize(typeScale.body.fontSize)
          .fontWeight(FontWeight.Medium)
          .fontColor(appearance.tokens().foreground)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(previewSnippet(row.preview, 40) || t('No messages yet'))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (this.store.spaceCount > 1) {
          Text(row.spaceName)
            .fontSize(typeScale.caption.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      if (this.store.deleting.some((entry: ArchivedDeletionView): boolean => entry.botId === row.id)) {
        LoadingProgress().width(20).height(20).color(appearance.tokens().foreground)
      } else if (row.kind === 'bot') {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize('16vp')
          .fontColor([appearance.tokens().mutedForeground])
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 10, bottom: 10 })
    .backgroundColor(appearance.tokens().card)
    .opacity(this.busy(row) ? 0.55 : 1)
    .accessibilityText(this.store.spaceCount > 1 ? `${row.name}, ${row.spaceName}` : row.name)
    .bindContextMenu(this.rowMenu(row), ResponseType.LongPress)
    .onClick((): void => { void this.open(row); })
  }

  build() {
    NavDestination() {
      Column({ space: 12 }) {
        ModelPageHeader({ title: t('Archived'), onBack: (): void => {
          if (!this.opening.pending) this.stack.pop();
        } })
        if (this.store.error) {
          ErrorText({ message: this.store.error })
          ActionButton({ label: t('Retry'), kind: 'secondary',
            onTap: (): void => { void this.store.load(this.organizationId); } })
        }
        ErrorText({ message: this.store.actionError })
        if (this.store.loading && !this.store.loaded) {
          Row() {
            LoadingProgress().width(28).height(28).color(appearance.tokens().foreground)
          }.width('100%').padding(30).justifyContent(FlexAlign.Center)
        } else if (this.store.loaded && this.store.rows.length === 0) {
          Text(t('No archived chats'))
            .fontSize(typeScale.body.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .width('100%').padding(24)
        }
        List() {
          LazyForEach(this.source, (row: ArchivedRowView): void => {
            ListItem() { this.archivedRow(row) }
          }, (row: ArchivedRowView): string => archivedRowKey(row))
        }
        .layoutWeight(1).width('100%').cachedCount(8).scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        if (this.store.deleting.length > 0) {
          Row({ space: 8 }) {
            LoadingProgress().width(18).height(18).color(appearance.tokens().foreground)
            Text(t('Deleting…')).fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().foreground)
          }
          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
          .backgroundColor(appearance.tokens().card).borderRadius(20)
        }
      }
      .width('100%').height('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 12 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
