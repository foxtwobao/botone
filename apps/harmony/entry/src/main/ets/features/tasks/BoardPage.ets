import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText, Field } from '../../uikit/controls';
import { ModelMenuChoice, ModelMenuRow, ModelPageHeader, ModelSettingsRow } from '../models/ui/model-controls';
import { t } from '../../i18n/i18n';
import { boardStore } from './board-store';
import { boardSections, ticketInScope, BOARD_COLUMN_STATUSES } from './board-rules';
import type { BoardSectionView, TicketView } from './board-rules';
import type { ThreadRoute } from '../chat/thread-route';
import { rpc } from '../../net/rpc';
import { asRecord, readString } from '../../contract/decode';

@ComponentV2
export struct BoardPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Local scope: string = 'board';
  @Local showCreate: boolean = false;
  @Local title: string = '';
  @Local description: string = '';
  @Local ownerId: string = '';
  @Local priority: string = 'normal';
  @Local botsLoaded: boolean = false;
  @Local botChoices: ModelMenuChoice[] = [];
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    boardStore.start();
    void boardStore.load(this.scope);
    void this.loadBots();
  }

  aboutToDisappear(): void {
    this.active = false;
    boardStore.stop();
  }

  private async loadBots(): Promise<void> {
    try {
      const rows = await rpc('bots/list', {});
      const source = Array.isArray(rows) ? rows as Object[] : [];
      const choices: ModelMenuChoice[] = [];
      for (const raw of source) {
        const record = asRecord(raw);
        const id = record ? readString(record, 'id') : null;
        const name = record ? readString(record, 'name') : null;
        if (id && name) {
          choices.push({ key: id, label: name });
        }
      }
      if (this.active) {
        this.botChoices = choices;
        this.ownerId = choices[0]?.key ?? '';
        this.botsLoaded = true;
      }
    } catch (_err) {
      if (this.active) {
        this.botsLoaded = true;
      }
    }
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
    if (this.scope === 'open') return t('Open tasks');
    if (this.scope === 'archived') return t('Archived');
    return t('All tasks');
  }

  private scopedTickets(): TicketView[] {
    return boardStore.tickets.filter((ticket: TicketView): boolean => ticketInScope(ticket, this.scope));
  }

  private openAsk(ticket: TicketView): void {
    const route: ThreadRoute = {
      botId: this.ownerId,
      groupId: '',
      title: '',
      share: { text: t('Create a task on the Tasks board for '), files: [] },
    };
    this.stack.pushPathByName('chat', route);
  }

  private scopeChoices(): ModelMenuChoice[] {
    return [
      { key: 'board', label: t('All tasks') },
      { key: 'open', label: t('Open tasks') },
      { key: 'archived', label: t('Archived') },
    ];
  }

  private async setScope(scope: string): Promise<void> {
    this.scope = scope;
    await boardStore.load(scope);
  }

  private async createTask(): Promise<void> {
    if (!this.title.trim() || !this.ownerId) {
      return;
    }
    const input: Record<string, Object> = {};
    input['kind'] = 'create';
    input['title'] = this.title.trim();
    input['assigneeBotId'] = this.ownerId;
    input['priority'] = this.priority;
    if (this.description.trim()) {
      input['description'] = this.description.trim();
    }
    const ok = await boardStore.mutate.run(input);
    if (ok) {
      this.showCreate = false;
      this.title = '';
      this.description = '';
    }
  }

  @Builder
  ticketMenu(ticket: TicketView) {
    Menu() {
      ForEach(BOARD_COLUMN_STATUSES, (status: string): void => {
        if (status !== ticket.status) {
          MenuItem({ content: this.statusLabel(status) })
            .onClick((): void => {
              const input: Record<string, Object> = {};
              input['kind'] = 'move';
              input['id'] = ticket.id;
              input['status'] = status;
              void boardStore.mutate.run(input);
            });
        }
      }, (status: string): string => status)
      MenuItem({ content: ticket.archivedAt ? t('Restore task') : t('Archive task') })
        .onClick((): void => {
          const input: Record<string, Object> = {};
          input['kind'] = 'archive';
          input['id'] = ticket.id;
          input['archived'] = !ticket.archivedAt;
          void boardStore.mutate.run(input);
        })
      if (this.botChoices.length > 0) {
        MenuItem({ content: t('Ask a bot') })
          .onClick((): void => { this.openAsk(ticket); })
      }
    }
  }

  build() {
    NavDestination() {
      Column({ space: 12 }) {
        ModelPageHeader({
          title: t('Tasks'),
          actionLabel: t('New task'),
          actionEnabled: true,
          onBack: (): void => { this.stack.pop(); },
          onAction: (): void => { this.showCreate = true; },
        })
        ModelMenuRow({
          label: t('Filter tasks'),
          value: this.scopeLabel(),
          choices: this.scopeChoices(),
          selected: this.scope,
          onSelect: (key: string): void => { void this.setScope(key); },
        })
        if (boardStore.loading && boardStore.tickets.length === 0) {
          LoadingProgress().width(28).height(28).color(appearance.tokens().foreground)
        } else if (boardStore.error && boardStore.tickets.length === 0) {
          ErrorText({ message: boardStore.error })
          ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void boardStore.load(this.scope); } })
        } else if (this.scopedTickets().length === 0) {
          Text(this.scope === 'board' ? t('No tasks yet.') : t('No matching tasks'))
            .fontSize(typeScale.body.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .width('100%')
            .padding(24)
          ActionButton({
            label: this.scope === 'board' ? t('New task') : t('Show all tasks'),
            onTap: (): void => {
              if (this.scope === 'board') {
                this.showCreate = true;
              } else {
                void this.setScope('board');
              }
            },
          })
          if (this.scope === 'board' && this.botChoices.length > 0) {
            ActionButton({
              label: t('Ask a bot'),
              kind: 'secondary',
              onTap: (): void => {
                const route: ThreadRoute = {
                  botId: this.ownerId,
                  groupId: '',
                  title: '',
                  share: { text: t('Create a task on the Tasks board for '), files: [] },
                };
                this.stack.pushPathByName('chat', route);
              },
            })
          }
        } else {
          Scroll() {
            Column({ space: 16 }) {
              ForEach(boardSections(this.scopedTickets()), (section: BoardSectionView) => {
                Column({ space: 8 }) {
                  Text(this.statusLabel(section.status))
                    .fontSize(typeScale.secondary.fontSize)
                    .fontColor(appearance.tokens().mutedForeground)
                    .width('100%')
                  ForEach(section.tickets, (ticket: TicketView) => {
                    ModelSettingsRow({
                      title: ticket.title,
                      detail: ticket.ref,
                      chevron: true,
                      interactive: false,
                    }).bindMenu(this.ticketMenu(ticket))
                  }, (ticket: TicketView): string => ticket.id)
                }
              }, (section: BoardSectionView): string => section.status)
            }
            .width('100%')
          }
          .layoutWeight(1)
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
        }
        if (this.showCreate) {
          Column({ space: 10 }) {
            Field({ label: t('Title'), value: this.title, onChange: (value: string): void => { this.title = value; } })
            Field({ label: t('Description'), value: this.description, onChange: (value: string): void => { this.description = value; } })
            if (this.botsLoaded && this.botChoices.length > 0) {
              ModelMenuRow({
                label: t('Owner'),
                value: this.botChoices.find((choice) => choice.key === this.ownerId)?.label ?? '',
                choices: this.botChoices,
                selected: this.ownerId,
                onSelect: (key: string): void => { this.ownerId = key; },
              })
            }
            ModelMenuRow({
              label: t('Priority'),
              value: this.priorityLabel(),
              choices: this.priorityChoices(),
              selected: this.priority,
              onSelect: (key: string): void => { this.priority = key; },
            })
            ActionButton({ label: t('Create'), busy: boardStore.mutate.pending, onTap: (): void => { void this.createTask(); } })
            ActionButton({ label: t('Cancel'), kind: 'secondary', onTap: (): void => { this.showCreate = false; } })
          }
          .width('100%')
          .padding(12)
          .backgroundColor(appearance.tokens().card)
          .borderRadius(12)
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20, top: 12, bottom: 20 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
