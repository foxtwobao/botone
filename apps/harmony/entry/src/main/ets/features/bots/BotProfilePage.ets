// Bot profile: identity, existing resource pages, email ownership and the real lifecycle menu.
// Future resource rows intentionally stay out until their destinations exist (see ROADMAP B06a).
import { app } from '../../app/app-state';
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText, Field } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { currentScope } from '../../query/query-cache';
import { rosterStore } from '../../stores/roster-store';
import { putClipboard } from '../chat/bubble-clipboard';
import type { common } from '@kit.AbilityKit';
import type { ThreadRoute } from '../chat/thread-route';
import {
  ModelSectionLabel,
  ModelSettingsRow,
  ModelToggleRow,
} from '../models/ui/model-controls';
import { BotManagementStore } from './bot-management-store';
import type { RemovedGroupView } from '../../contract/decode-bots';
import { BotLookAvatar } from './bot-look-view';
import { botProfileActionIds } from './bot-settings-rules';
import { exportTextFile } from './export-text-file';
import { parseBotEmailName, suggestedEmailName } from '../routines/routine-email-rules';
import { rpc } from '../../net/rpc';
import { computerProfileState, decodeComputerStatus } from '../computers/computer-rules';
import type { ComputerStatusView } from '../computers/computer-rules';

@ComponentV2
export struct BotProfilePage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param botId: string = '';
  @Param name: string = '';
  @Param spaceId: string = '';
  @Local store: BotManagementStore = new BotManagementStore(this.spaceId);
  @Local claiming: boolean = false;
  @Local emailName: string = '';
  @Local emailEdited: boolean = false;
  @Local emailError: string = '';
  @Local recipient: string = '';
  @Local computer: ComputerStatusView | null = null;
  @Local computerLoaded: boolean = false;
  private computerGeneration: number = 0;
  private active: boolean = false;
  private shownOnce: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    void this.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.computerGeneration += 1;
  }

  private async loadComputer(): Promise<void> {
    const generation = ++this.computerGeneration;
    this.computerLoaded = false;
    const body: Record<string, Object> = {};
    body['botId'] = this.botId;
    try {
      const status = decodeComputerStatus(await rpc('computer/status', body));
      if (!this.active || generation !== this.computerGeneration) return;
      this.computer = status;
      this.computerLoaded = status !== null;
    } catch (err) {
      if (this.active && generation === this.computerGeneration) {
        this.computer = null;
        this.computerLoaded = false;
      }
    }
  }

  private async load(): Promise<void> {
    void this.loadComputer();
    await this.store.loadProfile(this.botId);
    if (this.active && !this.emailEdited) this.emailName = suggestedEmailName(this.store.bot?.name ?? this.name);
  }

  private onShown(): void {
    if (this.shownOnce && this.active) void this.load();
    this.shownOnce = true;
  }

  private title(): string {
    return this.store.bot?.name ?? (this.name || t('Bot'));
  }

  private computerValue(): string {
    const state = computerProfileState(this.computer);
    return this.computerLoaded && state ? t(state) : '';
  }

  private host(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private toast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (err) {
      // System feedback is best-effort after the action has completed.
    }
  }

  private actionLabel(id: string): string {
    if (id === 'duplicate') return this.store.pending === 'duplicate' ? t('Duplicating…') : t('Duplicate');
    if (id === 'export') return this.store.pending === 'export' ? t('Exporting chat…') : t('Export chat');
    if (id === 'share-template') return t('Share as template');
    if (id === 'archive') return t('Archive');
    if (id === 'clear') return t('Clear conversation');
    return t('Delete');
  }

  private openChat(botId: string, name: string): void {
    const route: ThreadRoute = {
      botId: botId, groupId: '', title: name, name: name, spaceId: this.spaceId || undefined,
    };
    this.stack.clear();
    this.stack.pushPathByName('chat', route);
  }

  private async exportChat(): Promise<void> {
    const scope = currentScope();
    const exported = await this.store.exportChat(this.botId, false);
    if (exported === null || !this.active) return;
    try {
      if (await exportTextFile(this.host(), exported.fileName, exported.markdown, 'text/markdown', scope)) {
        this.toast(t('Saved'));
      }
    } catch (err) {
      this.store.actionError = t('Could not export chat');
    }
  }

  private confirmClear(): void {
    this.getUIContext().showAlertDialog({
      title: t('Clear conversation?'),
      message: t('This removes every message and stops current work. The bot, computer, memory, and routines are kept.'),
      autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Clear'), fontColor: appearance.tokens().destructive, action: (): void => {
          void this.store.clearConversation(this.botId).then((cleared: boolean): void => {
            if (cleared) this.toast(t('Conversation cleared'));
          });
        } },
      ],
    });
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

  private async confirmDelete(): Promise<void> {
    const groups = await this.store.removalPreview(this.botId);
    if (!this.active) return;
    const warning = this.groupWarning(groups);
    const detail = t('Its conversation, files, and routines will be permanently deleted. What should happen to its memories?');
    this.getUIContext().showAlertDialog({
      title: t('Delete {name}?', { 'name': this.title() }),
      message: warning ? `${warning}\n\n${detail}` : detail,
      autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Keep memories'), fontColor: appearance.tokens().destructive, action: (): void => {
          void this.removeBot(false);
        } },
        { value: t('Delete memories too'), fontColor: appearance.tokens().destructive, action: (): void => {
          void this.removeBot(true);
        } },
      ],
    });
  }

  private async removeBot(deleteMemories: boolean): Promise<void> {
    if (await this.store.removeBot(this.botId, deleteMemories)) {
      await rosterStore.load();
      if (this.active) this.stack.clear();
    }
  }

  private runAction(id: string): void {
    if (this.store.pending) return;
    if (id === 'duplicate') {
      void this.store.duplicateBot(this.botId).then(async (copy): Promise<void> => {
        if (copy === null) return;
        await rosterStore.load();
        if (this.active) this.openChat(copy.id, copy.name);
      });
    } else if (id === 'export') {
      void this.exportChat();
    } else if (id === 'share-template') {
      const route: ThreadRoute = {
        botId: this.botId, groupId: '', title: this.title(), name: this.title(),
        spaceId: this.spaceId || undefined,
      };
      this.stack.pushPathByName('botTemplateShare', route);
    } else if (id === 'archive') {
      void this.store.archiveBot(this.botId).then(async (archived: boolean): Promise<void> => {
        if (!archived) return;
        await rosterStore.load();
        if (this.active) this.stack.clear();
      });
    } else if (id === 'clear') {
      this.confirmClear();
    } else if (id === 'delete') {
      void this.confirmDelete();
    }
  }

  @Builder
  actionsMenu() {
    Menu() {
      ForEach(botProfileActionIds(this.store.bot?.canManageAccess ?? true,
        this.store.bot?.conversationMode === 'private' || (this.store.bot?.canEdit ?? true),
        app.me?.templateSharingEnabled === true && this.store.bot?.ownerId === app.me?.userId),
      (id: string): void => {
        MenuItem({ content: this.actionLabel(id) })
          .contentFontColor(id === 'clear' || id === 'delete'
            ? appearance.tokens().destructive : appearance.tokens().foreground)
          .enabled(this.store.pending === '')
          .onClick((): void => { this.runAction(id); })
      }, (id: string): string => id)
    }
  }

  @Builder
  header() {
    Row({ space: 12 }) {
      SymbolGlyph($r('sys.symbol.chevron_left'))
        .fontSize('24vp')
        .fontColor([appearance.tokens().foreground])
        .padding({ left: 8, right: 8 })
        .accessibilityText(t('Back'))
        .onClick((): void => { this.stack.pop(); })
      Text(this.title())
        .fontSize(typeScale.title.fontSize)
        .fontWeight(FontWeight.Bold)
        .fontColor(appearance.tokens().foreground)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      Text('⋯')
        .fontSize(24)
        .fontColor(appearance.tokens().foreground)
        .width(44)
        .height(44)
        .textAlign(TextAlign.Center)
        .accessibilityText(t('Bot actions'))
        .bindMenu(this.actionsMenu)
    }
    .width('100%')
    .constraintSize({ minHeight: 44 })
  }

  private claimAddress(): void {
    const email = this.store.email;
    if (email === null || this.store.pending) return;
    const parsed = parseBotEmailName(this.emailName);
    if (parsed.problem === 'length') {
      this.emailError = t('Use 2 to 64 characters');
      return;
    }
    if (parsed.problem === 'characters') {
      this.emailError = t('Use letters, numbers, dots, dashes or underscores');
      return;
    }
    if (parsed.problem === 'taken') {
      this.emailError = t("That address isn't available");
      return;
    }
    this.emailError = '';
    void this.store.claimEmail(this.botId, parsed.name).then((claimed: boolean): void => {
      if (claimed) this.claiming = false;
    });
  }

  private confirmRemoveRecipient(address: string): void {
    this.getUIContext().showAlertDialog({
      title: t('Remove recipient?'), message: address, autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Remove'), fontColor: appearance.tokens().destructive, action: (): void => {
          void this.store.setEmailRecipient(this.botId, address, false);
        } },
      ],
    });
  }

  @Builder
  emailGroup() {
    if (this.store.emailLoaded && this.store.email !== null) {
      ModelSectionLabel({ label: t('Email') })
      Column() {
        if (this.store.email!.address || this.claiming) {
          if (this.store.email!.address) {
            ModelSettingsRow({
              title: this.store.email!.address ?? '', value: t('Copy'), interactive: true,
              onTap: (): void => {
                void putClipboard(this.store.email!.address ?? '').then((copied: boolean): void => {
                  if (copied) this.toast(t('Copied'));
                });
              },
            })
            ForEach(this.store.email!.allowedRecipients ?? [], (address: string): void => {
              ModelSettingsRow({ title: address, detail: t('Allowed recipient'),
                disabled: this.store.pending === 'recipient',
                onTap: (): void => { this.confirmRemoveRecipient(address); } })
            }, (address: string): string => address)
            if (this.store.email!.allowedRecipients !== null) {
              TextInput({ text: this.recipient, placeholder: t('Recipient email') })
                .type(InputType.Email)
                .width('100%')
                .height(52)
                .padding({ left: 16, right: 12 })
                .fontSize(typeScale.body.fontSize)
                .fontColor(appearance.tokens().foreground)
                .placeholderColor(appearance.tokens().faintForeground)
                .placeholderFont({ size: typeScale.body.fontSize })
                .caretColor(appearance.tokens().primary)
                .backgroundColor(Color.Transparent)
                .borderRadius(0)
                .accessibilityText(t('Recipient email'))
                .enabled(this.store.pending === '')
                .onChange((value: string): void => { this.recipient = value; })
              ModelSettingsRow({
                title: t('Allow recipient'), tinted: true,
                disabled: !this.recipient.trim() || this.store.pending !== '',
                onTap: (): void => {
                  const address = this.recipient.trim();
                  if (!address) return;
                  void this.store.setEmailRecipient(this.botId, address, true).then((saved: boolean): void => {
                    if (saved) this.recipient = '';
                  });
                },
              })
            }
          } else {
            Field({
              label: t('Email address'), value: this.emailName, email: true,
              disabled: this.store.pending !== '',
              onChange: (value: string): void => {
                this.emailName = value;
                this.emailEdited = true;
                this.emailError = '';
              },
              onSubmit: (): void => { this.claimAddress(); },
            })
            .padding(12)
            ModelSettingsRow({
              title: t('Claim {address}', {
                'address': `${this.emailName.trim().toLowerCase()}@${this.store.email!.domain}`,
              }),
              tinted: true, disabled: !this.emailName || this.store.pending !== '',
              onTap: (): void => { this.claimAddress(); },
            })
          }
        } else {
          ModelSettingsRow({ title: t('Get an email address'), chevron: true,
            onTap: (): void => { this.claiming = true; } })
        }
      }
      .width('100%')
      .clip(true)
      .borderRadius(12)
      .backgroundColor(appearance.tokens().card)
      if (this.emailError) ErrorText({ message: this.emailError })
    }
  }

  @Builder
  resourceRows() {
    Column() {
      ModelSettingsRow({
        title: t('Computer'), value: this.computerValue(),
        chevron: true,
        onTap: (): void => {
          const route: ThreadRoute = {
            botId: this.botId, groupId: '', title: this.title(), name: this.title(),
            spaceId: this.spaceId || undefined,
          };
          this.stack.pushPathByName('computer', route);
        },
      })
      ModelSettingsRow({
        title: t('Routines'),
        value: this.store.routinesLoaded ? t('{count} on', { 'count': this.store.activeRoutines }) : '',
        chevron: true,
        onTap: (): void => {
          const route: ThreadRoute = {
            botId: this.botId, groupId: '', title: this.title(), name: this.title(),
            spaceId: this.spaceId || undefined,
          };
          this.stack.pushPathByName('routines', route);
        },
      })
      // B14 inserts Pages here with { botId, spaceId }.
      ModelSettingsRow({ title: t('Artifacts'), chevron: true,
        onTap: (): void => {
          const route: ThreadRoute = {
            botId: this.botId, groupId: '', title: this.title(), spaceId: this.spaceId || undefined,
          };
          this.stack.pushPathByName('artifacts', route);
        } })
      // B19 inserts Meetings here with { botId, spaceId } once the bot read has loaded.
    }
    .width('100%')
    .clip(true)
    .borderRadius(12)
  }

  build() {
    NavDestination() {
      Column({ space: 20 }) {
        this.header()
        ErrorText({ message: this.store.error || this.store.actionError })
        if (this.store.loading && !this.store.loaded) {
          Row() {
            LoadingProgress().width(28).height(28).color(appearance.tokens().foreground)
          }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else {
          Scroll() {
            Column({ space: 20 }) {
              Column({ space: 8 }) {
                BotLookAvatar({
                  color: this.store.bot?.color ?? '', identity: this.botId,
                  avatarSet: this.store.bot?.avatarSet ?? 'organic', diameter: 96,
                  working: this.store.bot?.status === 'running',
                })
                Text(this.title())
                  .fontSize(22)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(appearance.tokens().foreground)
                  .textAlign(TextAlign.Center)
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                ActionButton({
                  label: t('Edit'), kind: 'secondary',
                  onTap: (): void => {
                    const route: ThreadRoute = {
                      botId: this.botId, groupId: '', title: this.title(), name: this.title(),
                      spaceId: this.spaceId || undefined,
                    };
                    this.stack.pushPathByName('botSettings', route);
                  },
                })
                .width(160)
              }
              .width('100%')
              .alignItems(HorizontalAlign.Center)
              this.resourceRows()
              this.emailGroup()
              if (this.store.bot !== null) {
                Column({ space: 6 }) {
                  ModelToggleRow({
                    label: t('Notifications'), value: this.store.bot!.notifyOnFinish,
                    disabled: this.store.pending !== '',
                    onChange: (value: boolean): void => {
                      const body: Record<string, Object> = {};
                      body['notifyOnFinish'] = value;
                      void this.store.saveBot(this.botId, body, 'notifications');
                    },
                  })
                  .clip(true)
                  .borderRadius(12)
                  Text(t('Get notified when this Bot finishes or needs input'))
                    .fontSize(typeScale.secondary.fontSize)
                    .fontColor(appearance.tokens().mutedForeground)
                    .padding({ left: 4, right: 4 })
                    .width('100%')
                }
                .width('100%')
              }
            }
            .width('100%')
            .padding({ bottom: 32 })
          }
          .layoutWeight(1)
          .width('100%')
          .scrollBar(BarState.Off)
          .align(Alignment.Top)
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: 16, right: 16, top: 12 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
    .onShown((): void => { this.onShown(); })
  }
}
