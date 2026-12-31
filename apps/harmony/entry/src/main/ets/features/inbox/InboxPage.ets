// Inbox: Space/section projections and native row menus, with writes delegated to InboxActions.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ChatAvatar, UnreadDot, previewSnippet } from '../../uikit/avatar';
import { formatRowTime } from '../../i18n/dates';
import { BotDeleteConfirmation } from '../bots/confirm-delete-bot';
import { BotManagementStore } from '../bots/bot-management-store';
import { buildInboxRows, groupCanBeDeleted, inboxRowRenderKey, inboxRowTitle, organizationChoices, organizationFilter,
  organizeSpace, snoozeTime, toggleCollapsed } from './inbox-organization';
import type { InboxListRow, InboxSpaceView, BotSectionView, OrganizationChoice } from './inbox-organization';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { GET_A_BOT } from '../../i18n/harmony-strings';
import { app } from '../../app/app-state';
import { selectedSpaceId, subscribeSpaceSelection } from '../../net/session';
import { subscribeSpaceChange } from '../../realtime/roster';
import { foreground } from '../../realtime/foreground';
import { spaceStore } from '../../stores/space-store';
import { spaceSwitcher } from '../spaces/space-switch-controller';
import type { SpaceSummaryView } from '../../contract/decode';
import type { SpaceSwitchController } from '../spaces/space-switch-controller';
import { rosterStore } from '../../stores/roster-store';
import type { RosterStore } from '../../stores/roster-store';
import { RosterHolder } from '../../realtime/roster-holder';
import { rpc } from '../../net/rpc';
import { RpcError, errorText } from '../../net/errors';
import type { ThreadRoute } from '../chat/thread-route';
import { decodeActivityRuns, decodeInboxSpaces } from './inbox-decode';
import type { ActivityRunView } from './inbox-decode';
import { moveBotWithinSpace } from './inbox-reorder';
import { InboxActions } from './inbox-actions';
import type { ReorderTarget } from './inbox-actions';
import { cachedInboxSpaces } from './inbox-offline';
import { buildActivityRows } from './inbox-activity';
import type { ActivityListRow } from './inbox-activity';
import { queryCache } from '../../query/query-cache';
import { PinnedPagesStrip } from '../pages/PinnedPagesStrip';

@ComponentV2
export struct InboxPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param store: RosterStore = rosterStore;
  @Local rows: InboxListRow[] = [];
  @Local spaces: InboxSpaceView[] = [];
  @Local collapsed: Set<string> = new Set();
  @Local filter: string | null = null;
  @Local activityMode: boolean = false;
  @Local activityRows: ActivityListRow[] = [];
  private activeActivity: ActivityRunView[] = [];
  private recentActivity: ActivityRunView[] = [];
  @Local activityLoading: boolean = false;
  @Local activityError: string = '';
  private offSpace: (() => void) | null = null;
  private offRuns: (() => void) | null = null;
  private offForeground: (() => void) | null = null;
  private activityRequest: number = 0;
  private wakeTimer: number = -1;
  @Local actionError: string = '';
  @Local switcher: SpaceSwitchController = spaceSwitcher;
  private holder: RosterHolder = new RosterHolder();
  private offChanges: (() => void) | null = null;
  private actions: InboxActions = new InboxActions();
  private deletion: BotDeleteConfirmation = new BotDeleteConfirmation();
  private loadingSpaces: boolean = false;

  @Computed get spaceTitle(): string { return spaceStore.currentName || t('Chats'); }
  @Computed get switchable(): boolean { return spaceStore.spaces.length > 1; }
  @Computed get organizations(): OrganizationChoice[] { return organizationChoices(this.spaces); }

  aboutToAppear(): void {
    this.loadCached();
    this.offSpace = subscribeSpaceSelection((): void => {
      this.activeActivity = [];
      this.recentActivity = [];
      this.activityRequest += 1;
      this.activityLoading = false;
      this.loadCached();
      if (this.activityMode && selectedSpaceId()) void this.loadActivity();
    });
    this.offRuns = subscribeSpaceChange((kind: string): void => {
      if (this.activityMode && kind === 'runs') void this.loadActivity();
    });
    this.offForeground = foreground.subscribe((active: boolean): void => {
      if (active && this.activityMode) void this.loadActivity();
    });
    this.offChanges = this.store.subscribeChanges((): void => { this.reload(); });
    this.holder.start();
    void this.loadSpaces();
  }

  aboutToDisappear(): void {
    this.offChanges?.(); this.offChanges = null; this.holder.stop();
    this.offSpace?.(); this.offRuns?.(); this.offForeground?.();
    this.activityRequest += 1;
    if (this.wakeTimer >= 0) clearTimeout(this.wakeTimer);
  }

  private loadCached(): void {
    this.spaces = cachedInboxSpaces();
    this.reload();
  }

  private reload(): void {
    const navigation = queryCache.peek('spaces/list', {});
    if (navigation !== null) {
      const decoded = decodeInboxSpaces(navigation);
      if (decoded !== null) this.spaces = decoded;
    }
    if (this.filter !== null
      && !this.organizations.some((choice: OrganizationChoice): boolean => choice.id === `organization:${this.filter}`)) {
      this.filter = null;
    }
    this.rows = buildInboxRows(this.spaces, this.collapsed, selectedSpaceId(), Date.now(), this.filter);
    const current = this.spaces.find((space: InboxSpaceView): boolean => space.id === selectedSpaceId());
    this.activityRows = buildActivityRows(current, this.activeActivity, this.recentActivity, this.collapsed, Date.now());
    if (this.wakeTimer >= 0) clearTimeout(this.wakeTimer);
    const now = Date.now();
    let nextWake = Number.POSITIVE_INFINITY;
    for (const space of this.spaces) {
      for (const chat of [...space.bots, ...space.groups]) {
        const wake = Date.parse(chat.snoozedUntil ?? '');
        if (wake > now) nextWake = Math.min(nextWake, wake);
      }
    }
    if (Number.isFinite(nextWake)) {
      this.wakeTimer = setTimeout((): void => { this.reload(); }, Math.min(nextWake - now, 2147483647));
    }
    this.actionError = this.actions.error;
  }

  private async loadSpaces(): Promise<void> {
    if (this.loadingSpaces) return;
    this.loadingSpaces = true;
    try {
      await this.store.load();
      this.reload();
    } finally { this.loadingSpaces = false; }
  }

  private chatTarget(row: InboxListRow): ThreadRoute {
    return { botId: row.bot?.id ?? '', groupId: row.group?.id ?? '', title: row.title,
      spaceId: row.spaceId || undefined, threadId: row.bot?.threadId ?? undefined };
  }

  private async openChat(row: InboxListRow): Promise<void> {
    if (row.spaceId !== selectedSpaceId() && !await this.switcher.switchTo(row.spaceId)) return;
    this.stack.pushPathByName('chat', this.chatTarget(row));
  }

  private headingTapped(row: InboxListRow): void {
    this.collapsed = toggleCollapsed(this.collapsed, row.key);
    this.reload();
  }

  private confirm(title: string, message: string, destructive: boolean, action: () => Promise<void>): void {
    this.getUIContext().showAlertDialog({ title, message,
      primaryButton: { value: t('Cancel'), action: (): void => {} },
      secondaryButton: { value: destructive ? t('Delete') : t('OK'), fontColor: destructive ? appearance.tokens().destructive : appearance.tokens().foreground,
        action: (): void => { void action(); } } });
  }

  private async perform(action: Promise<boolean>): Promise<void> {
    await action;
    this.reload();
  }

  private async confirmDelete(row: InboxListRow): Promise<void> {
    if (row.bot === null) {
      if (!this.canDeleteGroup(row)) return;
      const groupId = row.group!.id;
      this.confirm(t('Delete {name}?', { 'name': row.title }), t('Bots and their own chats stay.'), true,
        (): Promise<void> => this.perform(this.actions.removeGroup(groupId, row.spaceId)));
      return;
    }
    const botId = row.bot.id;
    const store = new BotManagementStore(row.spaceId);
    const removed = await this.deletion.confirmDeleteBot(store, botId, row.title,
      (): boolean => this.offChanges !== null && this.stack.size() === 0,
      (dialog: AlertDialogParamWithOptions): void => { this.getUIContext().showAlertDialog(dialog); });
    if (removed === null) {
      if (store.actionError && this.offChanges !== null) {
        this.actions.error = store.actionError;
        this.actionError = store.actionError;
      }
      return;
    }
    this.actions.error = '';
    const space = this.spaces.find((entry: InboxSpaceView): boolean => entry.id === row.spaceId);
    if (space && this.offChanges !== null) {
      space.bots = space.bots.filter((bot): boolean => bot.id !== botId);
      space.groups = space.groups.filter((group): boolean => !removed.includes(group.id));
      this.reload();
    }
    await this.store.load();
  }

  @Builder chatMenu(row: InboxListRow) {
    Menu() {
      if (row.bot !== null || row.group !== null) {
        MenuItem({ content: t((row.bot?.unread ?? row.group?.unread) ? 'Mark as read' : 'Mark as unread') })
          .onClick((): void => { this.readRow(row); })
        MenuItem({ content: t((row.bot?.pinned ?? row.group?.pinned) ? 'Unpin' : 'Pin') })
          .onClick((): void => { this.pinRow(row); })
        if (row.bot !== null && row.bot.notifyOnFinish !== null) {
          MenuItem({ content: t(row.bot.notifyOnFinish ? 'Silence notifications' : 'Resume notifications') })
            .onClick((): void => { void this.perform(this.actions.update('bot', row.bot!.id, row.spaceId, 'notifyOnFinish', !row.bot!.notifyOnFinish)); })
        }
        if ((row.bot?.snoozedUntil ?? row.group?.snoozedUntil) && this.isSnoozed(row)) {
          MenuItem({ content: t('Unsnooze') }).onClick((): void => { void this.perform(this.actions.snooze(row.bot ? 'bot' : 'group', row.bot?.id ?? row.group!.id, row.spaceId, null)); })
        } else {
          MenuItem({ content: `${t('Snooze')}: ${t('1 hour')}` }).onClick((): void => { void this.perform(this.actions.snooze(row.bot ? 'bot' : 'group', row.bot?.id ?? row.group!.id, row.spaceId, snoozeTime('hour', Date.now()))); })
          MenuItem({ content: `${t('Snooze')}: ${t('3 hours')}` }).onClick((): void => { void this.perform(this.actions.snooze(row.bot ? 'bot' : 'group', row.bot?.id ?? row.group!.id, row.spaceId, snoozeTime('threeHours', Date.now()))); })
          MenuItem({ content: `${t('Snooze')}: ${t('Tomorrow')}` }).onClick((): void => { void this.perform(this.actions.snooze(row.bot ? 'bot' : 'group', row.bot?.id ?? row.group!.id, row.spaceId, snoozeTime('tomorrow', Date.now()))); })
          MenuItem({ content: `${t('Snooze')}: ${t('Next week')}` }).onClick((): void => { void this.perform(this.actions.snooze(row.bot ? 'bot' : 'group', row.bot?.id ?? row.group!.id, row.spaceId, snoozeTime('nextWeek', Date.now()))); })
        }
        ForEach(this.sectionSpace(row)?.botSections ?? [], (section: BotSectionView): void => {
          MenuItem({ content: `${t('Move to')} ${section.name}` })
            .selected(row.sectionId === section.id).selectIcon(true)
            .onClick((): void => { void this.perform(this.actions.update(row.bot ? 'bot' : 'group', row.bot?.id ?? row.group!.id, row.spaceId, 'sectionId', section.id)); })
        }, (section: BotSectionView): string => section.id)
        if (this.sectionSpace(row) !== undefined) {
          MenuItem({ content: t('Unassigned') }).selected(row.sectionId === null).selectIcon(true)
            .onClick((): void => { void this.perform(this.actions.update(row.bot ? 'bot' : 'group', row.bot?.id ?? row.group!.id, row.spaceId, 'sectionId', null)); })
          MenuItem({ content: t('New section') }).onClick((): void => { this.openSection(row); })
          if (row.sectionId !== null && this.sectionSpace(row)?.botSections.some((section: BotSectionView): boolean => section.id === row.sectionId)) {
            MenuItem({ content: t('Rename section') }).onClick((): void => { this.renameChatSection(row); })
          }
          if (row.bot !== null && this.canMove(row, -1)) {
            MenuItem({ content: t('Move up') }).onClick((): void => { this.move(row, -1); })
          }
          if (row.bot !== null && this.canMove(row, 1)) {
            MenuItem({ content: t('Move down') }).onClick((): void => { this.move(row, 1); })
          }
        }
        MenuItem({ content: t('Archive') }).onClick((): void => { this.archiveRow(row); })
        // Only the creator or a Space owner may delete; an older server leaves the field out.
        if (row.bot !== null || this.canDeleteGroup(row)) {
          MenuItem({ content: t('Delete') }).contentFontColor(appearance.tokens().destructive)
            .onClick((): void => { void this.confirmDelete(row); })
        }
      }
    }.backgroundColor(appearance.tokens().popover)
  }

  private sectionSpace(row: InboxListRow): InboxSpaceView | undefined {
    return organizeSpace(this.spaces, row);
  }

  private openSection(row: InboxListRow): void {
    const route: ThreadRoute = { botId: row.bot?.id ?? '', groupId: row.group?.id ?? '', title: row.title, spaceId: row.spaceId };
    this.stack.pushPathByName('newSection', route);
  }

  private renameChatSection(row: InboxListRow): void {
    const section = this.sectionSpace(row)?.botSections.find((candidate: BotSectionView): boolean => candidate.id === row.sectionId);
    if (!section) return;
    const route: ThreadRoute = { botId: row.bot?.id ?? '', groupId: row.group?.id ?? '', title: section.name, spaceId: row.spaceId };
    route.renameSectionId = section.id;
    this.stack.pushPathByName('newSection', route);
  }

  private canMove(row: InboxListRow, direction: number): boolean {
    const space = this.sectionSpace(row);
    return space !== undefined && row.bot !== null && moveBotWithinSpace(space, row.bot.id, direction, Date.now()) !== null;
  }

  private isSnoozed(row: InboxListRow): boolean {
    const until = row.bot?.snoozedUntil ?? row.group?.snoozedUntil ?? null;
    return until !== null && Date.parse(until) > Date.now();
  }

  private canDeleteGroup(row: InboxListRow): boolean {
    return row.group !== null && groupCanBeDeleted(row.group);
  }

  private move(row: InboxListRow, direction: number): void {
    const space = this.sectionSpace(row);
    const bot = row.bot;
    if (!space || !bot) return;
    const result = moveBotWithinSpace(space, bot.id, direction, Date.now());
    if (result !== null) {
      const target: ReorderTarget = { botId: bot.id, spaceId: space.id, sectionId: result.sectionId };
      void this.perform(this.actions.reorder(space, result, target));
    }
  }

  @Builder sectionMenu(row: InboxListRow) {
    Menu() {
      if (row.sectionId) {
        MenuItem({ content: t('Rename section') }).onClick((): void => {
          const route: ThreadRoute = { botId: '', groupId: '', title: row.title, spaceId: row.spaceId };
          route.renameSectionId = row.sectionId ?? undefined;
          this.stack.pushPathByName('newSection', route);
        })
        MenuItem({ content: t('Delete section') }).contentFontColor(appearance.tokens().destructive)
          .onClick((): void => { this.confirm(t('Delete section'), t('Chats in this section become unassigned.'), true,
            (): Promise<void> => this.perform(this.actions.deleteSection(row.spaceId, row.sectionId!))); })
      }
    }
  }

  private archiveRow(row: InboxListRow): void {
    if (row.bot !== null) void this.perform(this.actions.archive('bot', row.bot.id, row.spaceId));
    else if (row.group !== null) void this.perform(this.actions.archive('group', row.group.id, row.spaceId));
  }

  private readRow(row: InboxListRow): void {
    const unread = !(row.bot?.unread ?? row.group?.unread);
    void this.perform(this.actions.read(row.bot ? 'bot' : 'group', row.bot?.id ?? row.group!.id, row.spaceId, unread));
  }

  private pinRow(row: InboxListRow): void {
    const pinned = !(row.bot?.pinned ?? row.group?.pinned);
    void this.perform(this.actions.update(row.bot ? 'bot' : 'group', row.bot?.id ?? row.group!.id, row.spaceId, 'pinned', pinned));
  }

  @Builder readSwipe(row: InboxListRow) {
    Row() {
      Text(t((row.bot?.unread ?? row.group?.unread) ? 'Mark as read' : 'Mark as unread'))
        .fontSize(typeScale.secondary.fontSize).fontColor(appearance.tokens().foreground)
    }.width(112).height('100%').justifyContent(FlexAlign.Center).backgroundColor(appearance.tokens().accent)
      .onClick((): void => { this.readRow(row); })
  }

  @Builder endSwipe(row: InboxListRow) {
    Row() {
      Text(t((row.bot?.pinned ?? row.group?.pinned) ? 'Unpin' : 'Pin'))
        .fontSize(typeScale.secondary.fontSize).fontColor(appearance.tokens().foreground)
        .textAlign(TextAlign.Center).width(72).height('100%').backgroundColor(appearance.tokens().muted)
        .onClick((): void => { this.pinRow(row); })
      Text(t('Archive')).fontSize(typeScale.secondary.fontSize).fontColor(appearance.tokens().destructive)
        .textAlign(TextAlign.Center).width(80).height('100%').backgroundColor(appearance.tokens().muted)
        .onClick((): void => { this.archiveRow(row); })
    }.height('100%')
  }

  @Builder chatRow(row: InboxListRow) {
    Row({ space: 12 }) {
      ChatAvatar({ kind: row.bot ? 'bot' : 'group', name: row.title, color: row.bot?.color ?? '', working: row.bot?.status === 'running', diameter: 48 })
      Column({ space: 3 }) {
        Row({ space: 6 }) {
          Text(row.title).fontSize(typeScale.body.fontSize).fontWeight(row.bot?.unread || row.group?.unread ? FontWeight.Bold : FontWeight.Medium)
            .fontColor(appearance.tokens().foreground).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          if (row.bot?.unread || row.group?.unread) UnreadDot({ diameter: 8 })
          Text(formatRowTime(row.bot?.updatedAt ?? row.group?.updatedAt ?? '', Date.now(), t('Yesterday')))
            .fontSize(typeScale.caption.fontSize).fontColor(appearance.tokens().mutedForeground)
        }.width('100%')
        Text(previewSnippet(row.bot?.preview ?? row.group?.preview ?? '', 40) || t('No messages yet'))
          .fontSize(typeScale.secondary.fontSize).fontColor(appearance.tokens().mutedForeground)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }
    .width('100%').padding({ left: 16, right: 16, top: 10, bottom: 10 })
      .accessibilityText(row.title).bindContextMenu(this.chatMenu(row), ResponseType.LongPress)
      .onClick((): void => { void this.openChat(row); })
  }

  @Builder heading(row: InboxListRow) {
    Row({ space: 8 }) {
      Text(inboxRowTitle(row)).fontSize(typeScale.secondary.fontSize).fontColor(appearance.tokens().mutedForeground)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      if (row.collapsed && row.count > 0) Text(String(row.count)).fontSize(typeScale.caption.fontSize).fontColor(appearance.tokens().mutedForeground)
      SymbolGlyph(row.collapsed ? $r('sys.symbol.chevron_right') : $r('sys.symbol.chevron_down'))
        .fontSize('14vp').fontColor([appearance.tokens().mutedForeground])
    }
    .width('100%').constraintSize({ minHeight: 44 }).padding({ left: 16, right: 16, top: 8, bottom: 4 })
      .bindContextMenu(row.kind === 'section' && row.editable ? this.sectionMenu(row) : this.emptyMenu(), ResponseType.LongPress)
      .onClick((): void => { this.headingTapped(row); })
  }

  @Builder emptyMenu() { Menu() {} }

  @Builder createMenu() {
    Menu() {
      MenuItem({ content: t('New bot') }).onClick((): void => { this.openNewBot(); })
      MenuItem({ content: t('New group chat') }).onClick((): void => { this.stack.pushPathByName('newGroup', null); })
      MenuItem({ content: t('New section') }).onClick((): void => { this.openNewSection(); })
      MenuItem({ content: t('New private space') }).onClick((): void => { this.stack.pushPathByName('newSpace', null); })
      MenuItem({ content: GET_A_BOT }).onClick((): void => { this.stack.pushPathByName('market', null); })
    }
  }

  @Builder spaceMenu() {
    Menu() { ForEach(spaceStore.spaces, (space: SpaceSummaryView): void => {
      MenuItem({ content: space.name }).selected(space.id === selectedSpaceId()).selectIcon(true)
        .onClick((): void => { void this.switchToSpace(space.id); })
    }, (space: SpaceSummaryView): string => space.id) }
  }

  @Builder organizationMenu() {
    Menu() { ForEach(this.organizations, (choice: OrganizationChoice): void => {
      MenuItem({ content: choice.label }).selected((this.filter === null ? 'all' : `organization:${this.filter}`) === choice.id).selectIcon(true)
        .onClick((): void => { this.filter = organizationFilter(choice.id); this.reload(); })
    }, (choice: OrganizationChoice): string => choice.id) }
  }

  private openNewBot(): void {
    const route: ThreadRoute = { botId: '', groupId: '', title: '', spaceId: selectedSpaceId() || undefined };
    this.stack.pushPathByName('newBot', route);
  }

  private openNewSection(): void {
    const route: ThreadRoute = { botId: '', groupId: '', title: '', spaceId: selectedSpaceId() || undefined };
    this.stack.pushPathByName('newSection', route);
  }

  private openArchived(): void {
    const route: ThreadRoute = { botId: '', groupId: '', title: '' };
    route.organizationId = this.filter ?? undefined;
    this.stack.pushPathByName('archived', route);
  }

  private async switchToSpace(id: string): Promise<void> {
    if (await this.switcher.switchTo(id)) {
      this.stack.clear();
      this.loadCached();
      await this.loadSpaces();
    }
  }

  private async retrySwitch(): Promise<void> {
    if (await this.switcher.retry()) {
      this.stack.clear();
      this.loadCached();
      await this.loadSpaces();
    }
  }

  private activityBody(filter: string): Record<string, Object> {
    const body: Record<string, Object> = {};
    body['filter'] = filter;
    return body;
  }

  private async loadActivity(): Promise<void> {
    const request = ++this.activityRequest;
    this.activityLoading = true; this.activityError = '';
    try {
      const values = await Promise.all([rpc('runs/list', this.activityBody('active')), rpc('runs/list', this.activityBody('recent'))]);
      if (request !== this.activityRequest) return;
      const active = decodeActivityRuns(values[0]); const recent = decodeActivityRuns(values[1]);
      if (active === null || recent === null) throw new Error(t('Could not load activity'));
      this.activeActivity = active;
      this.recentActivity = recent;
      this.reload();
    } catch (err) { if (request === this.activityRequest) this.activityError = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not load activity')); }
    finally { if (request === this.activityRequest) this.activityLoading = false; }
  }

  @Builder activityRow(run: ActivityRunView) {
    Row({ space: 12 }) {
      ChatAvatar({ kind: run.groupId ? 'group' : 'bot', name: run.groupName ?? run.botName, diameter: 40 })
      Column({ space: 4 }) {
        Text(run.groupName ?? run.botName).fontSize(typeScale.body.fontSize).fontColor(appearance.tokens().foreground)
        Text(run.promptSnippet || t('Activity')).fontSize(typeScale.secondary.fontSize).fontColor(appearance.tokens().mutedForeground)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.width('100%').constraintSize({ minHeight: 60 }).padding({ left: 16, right: 16, top: 8, bottom: 8 })
      .onClick((): void => {
        const route: ThreadRoute = { botId: run.groupId ? '' : run.botId, groupId: run.groupId ?? '', title: run.groupName ?? run.botName, spaceId: selectedSpaceId() || undefined };
        if (run.waitingMessageId) route.messageId = run.waitingMessageId;
        this.stack.pushPathByName('chat', route);
      })
  }

  @Builder
  switchFailure() {
    Row({ space: 8 }) {
      ErrorText({ message: this.switcher.error })
        .layoutWeight(1)
      if (this.switcher.state.reason === 'unreachable') {
        Text(t('Try again.'))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().link)
          .padding(4)
          .onClick((): void => {
            void this.retrySwitch();
          })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 8 })
  }

  @Builder
  workspaceMenu() {
    Menu() {
      MenuItem({ content: t('Tasks') })
        .contentFontColor(appearance.tokens().foreground)
        .onClick((): void => { this.stack.pushPathByName('board', null); })
      MenuItem({ content: t('Lists') })
        .contentFontColor(appearance.tokens().foreground)
        .onClick((): void => { this.stack.pushPathByName('collections', null); })
    }
  }

  @Builder activityHeading(row: ActivityListRow) {
    Row({ space: 8 }) {
      Text(t(row.title)).fontSize(typeScale.secondary.fontSize).fontColor(appearance.tokens().mutedForeground).layoutWeight(1)
      if (row.collapsed) Text(String(row.count)).fontSize(typeScale.caption.fontSize).fontColor(appearance.tokens().mutedForeground)
      SymbolGlyph(row.collapsed ? $r('sys.symbol.chevron_right') : $r('sys.symbol.chevron_down'))
        .fontSize('14vp').fontColor([appearance.tokens().mutedForeground])
    }.width('100%').constraintSize({ minHeight: 44 }).padding({ left: 16, right: 16 })
      .onClick((): void => { this.collapsed = toggleCollapsed(this.collapsed, row.key); this.reload(); })
  }

  build() {
    Column() {
      Row({ space: 4 }) {
        if (this.switchable) {
          Row({ space: 4 }) {
            Text(this.spaceTitle).fontSize(typeScale.title.fontSize).fontWeight(FontWeight.Bold).fontColor(appearance.tokens().foreground)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            SymbolGlyph($r('sys.symbol.chevron_down')).fontSize('16vp').fontColor([appearance.tokens().mutedForeground])
          }.constraintSize({ minHeight: 44 }).layoutWeight(1).bindMenu(this.spaceMenu)
        } else {
          // Takes the spare width so the five header actions keep theirs beside a long Space name.
          Text(this.spaceTitle).fontSize(typeScale.title.fontSize).fontWeight(FontWeight.Bold).fontColor(appearance.tokens().foreground)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        }
        Column({ space: 3 }) {
          ForEach([0, 1], () => {
            Row({ space: 3 }) {
              Rect().width(8).height(8).radius(2).fill(appearance.tokens().foreground)
              Rect().width(8).height(8).radius(2).fill(appearance.tokens().foreground)
            }
          })
        }
        .width(44).height(44).justifyContent(FlexAlign.Center)
        .id('workspace-apps')
        .accessibilityText(t('Apps'))
        .bindMenu(this.workspaceMenu)
        SymbolGlyph($r('sys.symbol.bell')).fontSize('20vp').fontColor([this.activityMode ? appearance.tokens().link : appearance.tokens().foreground])
          .id('inbox-activity').accessibilityText(t('Activity')).constraintSize({ minWidth: 44, minHeight: 44 })
          .onClick((): void => { this.activityMode = !this.activityMode; if (this.activityMode) void this.loadActivity(); })
        SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize('20vp').fontColor([appearance.tokens().foreground])
          .id('inbox-search').accessibilityText(t('Search')).constraintSize({ minWidth: 44, minHeight: 44 })
          .onClick((): void => { this.stack.pushPathByName('search', null); })
        Text('+').fontSize(24).fontColor(appearance.tokens().foreground).padding({ left: 8, right: 8 })
          .accessibilityText(t('Add')).constraintSize({ minWidth: 44, minHeight: 44 }).bindMenu(this.createMenu)
        Stack() {
          Circle().width(32).height(32).fill(appearance.tokens().muted)
          Text((app.me?.name || app.me?.email || '?').trim().charAt(0).toUpperCase()).fontSize(14).fontColor(appearance.tokens().mutedForeground)
        }.width(44).height(44).id('inbox-settings').accessibilityText(t('Settings')).onClick((): void => { this.stack.pushPathByName('settings', null); })
      }.width('100%').padding({ left: 16, right: 16, top: 12, bottom: 8 })
      if (this.organizations.length > 1 && !this.activityMode) {
        Row({ space: 4 }) {
          Text(this.organizations.find((choice): boolean => choice.id === (this.filter === null ? 'all' : `organization:${this.filter}`))?.label ?? t('All organizations'))
            .fontSize(typeScale.secondary.fontSize).fontColor(appearance.tokens().foreground)
          SymbolGlyph($r('sys.symbol.chevron_down')).fontSize('14vp').fontColor([appearance.tokens().mutedForeground])
        }.padding({ left: 16, right: 16, bottom: 8 }).constraintSize({ minHeight: 44 })
          .accessibilityText(t('Filter by organization')).bindMenu(this.organizationMenu)
      }
      if (app.updateRequired) {
        Text(t('Update required')).fontSize(typeScale.caption.fontSize).fontColor(appearance.tokens().warning).padding({ left: 16, bottom: 4 })
      }
      if (this.actionError || (this.store.error && !this.store.offline) || this.store.archive.error) {
        ErrorText({ message: this.actionError || this.store.error || this.store.archive.error }).padding({ left: 16, right: 16 })
      }
      if (app.me === null && app.meError && this.spaces.length === 0) {
        Column({ space: 16 }) {
          ErrorText({ message: app.meError })
          ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void app.loadMe(); } })
        }.padding(20)
      } else {
      if (this.switcher.error) {
        this.switchFailure()
      } else if (this.store.offline) {
        Row() {
          Text(t('Could not reach the server')).fontColor(appearance.tokens().warning).layoutWeight(1)
          Text(t('Retry')).fontColor(appearance.tokens().link).constraintSize({ minHeight: 44, minWidth: 44 }).onClick((): void => { void app.loadMe(); void this.loadSpaces(); })
        }.padding(16)
      }
      if (this.activityMode) {
          if (this.activityError) {
            Column({ space: 12 }) { ErrorText({ message: this.activityError }); ActionButton({ label: t('Try again'), kind: 'secondary', onTap: (): void => { void this.loadActivity(); } }) }.padding(16)
          }
          List() {
            ForEach(this.activityRows, (row: ActivityListRow): void => {
              if (row.kind === 'heading') {
                ListItem() { this.activityHeading(row) }
              } else if (row.kind === 'run' && row.run !== null) {
                ListItem() { this.activityRow(row.run!) }
              } else if (row.chat !== null) {
                ListItem() { this.chatRow(row.chat!) }
              }
            }, (row: ActivityListRow): string => JSON.stringify(row))
          }.layoutWeight(1).width('100%')
          if (!this.activityLoading && !this.activityRows.length && !this.activityError) Text(t('No runs yet')).padding(24).fontColor(appearance.tokens().mutedForeground)
        } else {
          PinnedPagesStrip({ stack: this.stack })
          List() {
            ForEach(this.rows, (row: InboxListRow): void => {
              if (row.kind === 'bot' || row.kind === 'group') {
                ListItem() { this.chatRow(row) }.swipeAction({
                  start: { builder: (): void => { this.readSwipe(row); }, onAction: (): void => { this.readRow(row); } },
                  end: { builder: (): void => { this.endSwipe(row); }, onAction: (): void => { this.archiveRow(row); } },
                })
              } else {
                ListItem() { this.heading(row) }
              }
            }, (row: InboxListRow): string => inboxRowRenderKey(row))
          }.layoutWeight(1).width('100%').scrollBar(BarState.Off).edgeEffect(EdgeEffect.Spring)
          if (!this.rows.length) Text(t('No bots')).padding(24).fontColor(appearance.tokens().mutedForeground)
          Row() { Text(t('Archived')).fontSize(typeScale.secondary.fontSize).fontColor(appearance.tokens().link) }
            .constraintSize({ minHeight: 44 }).padding({ left: 16, right: 16, top: 10, bottom: 10 }).onClick((): void => { this.openArchived(); })
        }
      }
    }.width('100%').height('100%').backgroundColor(appearance.tokens().background)
  }
}
