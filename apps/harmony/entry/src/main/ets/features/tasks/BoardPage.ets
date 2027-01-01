import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText, Field } from '../../uikit/controls';
import { ModelMenuChoice, ModelMenuRow, ModelPageHeader, ModelSettingsRow } from '../models/ui/model-controls';
import { t } from '../../i18n/i18n';
import { BoardStore } from './board-store';
import { boardSections, ticketInScope, BOARD_COLUMN_STATUSES } from './board-rules';
import type { BoardSectionView, TicketView } from './board-rules';
import { AskBotSheet } from './workspace-session';
import { ticketPrompt } from './workspace-rules';

@ComponentV2
export struct BoardPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Local store: BoardStore = new BoardStore();
  @Local showCreate: boolean = false;
  @Local title: string = '';
  @Local description: string = '';
  @Local ownerId: string = '';
  @Local priority: string = 'normal';
  @Local refreshing: boolean = false;

  aboutToAppear(): void {
    this.store.session.start(['collections'], (): void => { void this.store.load(); }, (): void => {
      this.resetForm();
      this.store.reset();
    });
  }

  aboutToDisappear(): void {
    this.store.session.stop();
  }

  private resetForm(): void {
    this.showCreate = false;
    this.priority = 'normal';
    this.title = '';
    this.description = '';
    this.ownerId = '';
    this.store.mutate.reset();
  }

  private owner(): ModelMenuChoice | undefined {
    const choices = this.store.session.owners();
    return choices.find((choice: ModelMenuChoice): boolean => choice.key === this.ownerId) ?? choices[0];
  }

  private statusLabel(status: string): string {
    if (status === 'todo') return t('To do');
    if (status === 'doing') return t('In progress');
    if (status === 'review') return t('In review');
    if (status === 'blocked') return t('Blocked');
    if (status === 'done') return t('Done');
    if (status === 'closed') return t("Won't do");
    return status;
  }

  private priorityChoices(): ModelMenuChoice[] {
    return [
      { key: 'low', label: t('Low') },
      { key: 'normal', label: t('Normal') },
      { key: 'high', label: t('High') },
      { key: 'urgent', label: t('Urgent') },
    ];
  }

  private priorityLabel(): string {
    if (this.priority === 'low') return t('Low');
    if (this.priority === 'high') return t('High');
    if (this.priority === 'urgent') return t('Urgent');
    return t('Normal');
  }

  private scopeLabel(): string {
    if (this.store.scope === 'open') return t('Open tasks');
    if (this.store.scope === 'archived') return t('Archived');
    return t('All tasks');
  }

  private scopedTickets(): TicketView[] {
    return this.store.tickets.filter((ticket: TicketView): boolean => ticketInScope(ticket, this.store.scope));
  }

  private openAsk(ticket?: TicketView): void {
    const text = ticket ? ticketPrompt(ticket, t('Task'), this.statusLabel(ticket.status)) :
      t('Create a task on the Tasks board for ');
    this.store.session.ask(this.stack, text, false);
  }

  private scopeChoices(): ModelMenuChoice[] {
    return [
      { key: 'board', label: t('All tasks') },
      { key: 'open', label: t('Open tasks') },
      { key: 'archived', label: t('Archived') },
    ];
  }

  private async createTask(): Promise<void> {
    const owner = this.owner();
    if (!this.title.trim() || !owner || this.store.mutate.pending) return;
    const input: Record<string, Object> = {};
    input['kind'] = 'create';
    input['title'] = this.title.trim();
    input['assignee'] = owner.label;
    input['priority'] = this.priority;
    if (this.description.trim()) input['description'] = this.description.trim();
    if (await this.store.mutate.run(input)) this.resetForm();
  }

  @Builder
  ticketMenu(ticket: TicketView) {
    Menu() {
      if (!ticket.archivedAt) {
        ForEach(BOARD_COLUMN_STATUSES, (status: string): void => {
          if (status !== ticket.status) {
            MenuItem({ content: this.statusLabel(status) })
              .onClick((): void => {
                const input: Record<string, Object> = {};
                input['kind'] = 'move';
                input['id'] = ticket.id;
                input['status'] = status;
                void this.store.mutate.run(input);
              })
          }
        }, (status: string): string => status)
      }
      if (ticket.archivedAt !== undefined) {
        MenuItem({ content: ticket.archivedAt ? t('Restore task') : t('Archive task') })
          .onClick((): void => {
            const input: Record<string, Object> = {};
            input['kind'] = 'archive';
            input['id'] = ticket.id;
            input['archived'] = !ticket.archivedAt;
            void this.store.mutate.run(input);
          })
      }
      if (this.store.session.targets(false).length) {
        MenuItem({ content: t('Ask a bot') }).onClick((): void => { this.openAsk(ticket); })
      }
    }
  }

  @Builder
  botError() {
    ErrorText({ message: this.store.session.botError })
    ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.store.session.loadBots(); } })
  }

  @Builder
  createSheet() {
    Scroll() {
      Column({ space: 12 }) {
        ModelPageHeader({ title: t('New task'), onBack: (): void => {
          if (!this.store.mutate.pending) this.resetForm();
        } })
        Field({ label: t('Title'), value: this.title, maxLength: 200,
          onChange: (value: string): void => { this.title = value; } })
        TextArea({ text: this.description, placeholder: t('Description') })
          .height(112).maxLength(20000).accessibilityText(t('Description'))
          .onChange((value: string): void => { this.description = value; })
        if (this.store.session.botError) {
          this.botError()
        } else if (this.store.session.bots.length) {
          ModelMenuRow({ label: t('Owner'), value: this.owner()?.label ?? '',
            choices: this.store.session.owners(), selected: this.owner()?.key ?? '',
            onSelect: (key: string): void => { this.ownerId = key; } })
        } else if (this.store.session.loadingBots) {
          LoadingProgress().width(44).height(44)
        } else {
          Text(t('Create a bot first to assign tasks.')).fontColor(appearance.tokens().mutedForeground)
        }
        ModelMenuRow({ label: t('Priority'), value: this.priorityLabel(), choices: this.priorityChoices(),
          selected: this.priority, onSelect: (key: string): void => { this.priority = key; } })
        ErrorText({ message: this.store.mutate.error })
        ActionButton({ label: t('Create'), busy: this.store.mutate.pending,
          disabled: !this.title.trim() || !this.owner(), onTap: (): void => { void this.createTask(); } })
        ActionButton({ label: t('Cancel'), kind: 'secondary', disabled: this.store.mutate.pending,
          onTap: (): void => { this.resetForm(); } })
      }.width('100%').padding(20).enabled(!this.store.mutate.pending)
    }.align(Alignment.Top)
  }

  @Builder
  askSheet() {
    AskBotSheet({ session: this.store.session, stack: this.stack })
  }

  @Builder
  taskList() {
    if (!this.store.tickets.length && this.store.loading) {
      LoadingProgress().width(44).height(44)
    } else if (this.store.boardArchived) {
      Text(t('Archived')).fontColor(appearance.tokens().mutedForeground)
      ActionButton({ label: t('Restore'), busy: this.store.mutate.pending, onTap: (): void => {
        const input: Record<string, Object> = {};
        input['kind'] = 'restoreBoard';
        void this.store.mutate.run(input);
      } })
    } else if (!this.scopedTickets().length && !this.store.error) {
      Text(this.store.scope === 'board' ? t('No tasks yet.') : t('No matching tasks'))
        .fontSize(typeScale.body.fontSize).fontColor(appearance.tokens().mutedForeground).padding(24)
      ActionButton({ label: this.store.scope === 'board' ? t('New task') : t('Show all tasks'),
        onTap: (): void => {
          if (this.store.scope === 'board') this.showCreate = true;
          else void this.store.load('board');
        } })
      if (this.store.scope === 'board' && this.store.session.targets(false).length) {
        ActionButton({ label: t('Ask a bot'), kind: 'secondary', onTap: (): void => { this.openAsk(); } })
      }
    } else {
      ForEach(boardSections(this.scopedTickets()), (section: BoardSectionView) => {
        Text(this.statusLabel(section.status)).fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground).width('100%')
        ForEach(section.tickets, (ticket: TicketView) => {
          ModelSettingsRow({ title: ticket.title, detail: ticket.ref, chevron: true, interactive: false })
            .enabled(!this.store.mutate.pending).bindMenu(this.ticketMenu(ticket))
        })
      })
    }
  }

  build() {
    NavDestination() {
      Column({ space: 12 }) {
        ModelPageHeader({ title: t('Tasks'), actionLabel: t('New task'), actionEnabled: !this.store.mutate.pending && !this.store.boardArchived && !this.store.loading && !this.store.error,
          onBack: (): void => { this.stack.pop(); }, onAction: (): void => {
            this.store.mutate.reset();
            this.showCreate = true;
          } })
          .bindSheet(this.showCreate, this.createSheet(), { height: SheetSize.LARGE, showClose: false,
            onWillDismiss: (action: DismissSheetAction): void => {
              if (!this.store.mutate.pending) { this.resetForm(); action.dismiss(); }
            } })
        Row({ space: 8 }) {
          ModelMenuRow({ label: t('Filter tasks'), value: this.scopeLabel(), choices: this.scopeChoices(),
            selected: this.store.scope, disabled: this.store.mutate.pending,
            onSelect: (key: string): void => { void this.store.load(key); } }).layoutWeight(1)
          if (this.store.session.targets(false).length && (this.store.tickets.length || this.store.scope !== 'board')) {
            Button(t('Ask a bot')).height(44).enabled(!this.store.mutate.pending).onClick((): void => { this.openAsk(); })
          }
        }.width('100%')
        if (this.store.error) {
          ErrorText({ message: this.store.error })
          ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.store.load(); } })
        }
        if (this.store.session.botError) {
          this.botError()
        }
        if (!this.showCreate && this.store.mutate.error) {
          ErrorText({ message: this.store.mutate.error })
        }
        Refresh({ refreshing: this.refreshing }) {
          Scroll() {
            Column({ space: 12 }) {
              this.taskList()
            }.width('100%')
          }.align(Alignment.Top).height('100%')
        }.layoutWeight(1).onRefreshing((): void => {
          this.refreshing = true;
          void this.store.load().finally((): void => { this.refreshing = false; });
        })
      }
      .width('100%').height('100%').padding({ left: 20, right: 20, top: 12, bottom: 20 })
      .bindSheet(this.store.session.choosing, this.askSheet(), { height: SheetSize.MEDIUM, showClose: false,
        onWillDismiss: (action: DismissSheetAction): void => { this.store.session.dismiss(); action.dismiss(); } })
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
