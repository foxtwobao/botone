// The chat's title bar (ThreadPage's head): back, the bot's or group's avatar and name, and who
// is working. The page decides what a tap on it does.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { t } from '../../i18n/i18n';
import { referral } from '../settings/usage/referral';
import { PinnedPagesStrip } from '../pages/PinnedPagesStrip';
import { ChatAvatar } from '../../uikit/avatar';

@ComponentV2
export struct ThreadHeader {
  @Param title: string = '';
  @Param stack: NavPathStack = new NavPathStack();
  @Param botId: string = '';
  @Param spaceId: string = '';
  @Param groupId: string = '';
  /** The bot whose run is working, by name; empty when no run is working. */
  @Param workingName: string = '';
  @Param botColor: string = '';
  @Param readOnly: boolean = false;
  @Param restoring: boolean = false;
  @Event onExport: () => void = (): void => {};
  @Event onClear: () => void = (): void => {};
  @Event onRestore: () => void = (): void => {};
  @Event onBack: () => void = (): void => {};
  @Event onOpenProfile: () => void = (): void => {};

  // Built here, where its callbacks live: a builder passed to another component loses `this`.
  @Builder chatMenu() {
    Menu() {
      MenuItem({ content: this.groupId ? t('Group settings') : t('View profile') })
        .onClick((): void => { this.onOpenProfile(); })
      // Only where the deployment offers the gift; the menu reads the remembered link when it opens.
      if (referral.current() !== null) {
        MenuItem({ content: t('Invite a friend') })
          .onClick((): void => { this.stack.pushPathByName('invite', null); })
      }
      MenuItem({ content: t('Export chat') }).onClick((): void => { this.onExport(); })
      if (!this.groupId) MenuItem({ content: t('Clear conversation') })
        .contentFontColor(appearance.tokens().destructive).onClick((): void => { this.onClear(); })
    }.backgroundColor(appearance.tokens().popover)
  }

  build() {
    Row({ space: 4 }) {
      Row() {
        SymbolGlyph($r('sys.symbol.chevron_left'))
          .fontSize('24vp')
          .fontColor([appearance.tokens().foreground])
      }
      .width(44)
      .height(44)
      .justifyContent(FlexAlign.Center)
      .accessibilityText(t('Back'))
      .onClick((): void => {
        this.onBack();
      })
      Row({ space: 8 }) {
        ChatAvatar({
          kind: this.groupId ? 'group' : 'bot', name: this.title,
          color: this.botColor, diameter: 32,
        })
        Column({ space: 1 }) {
          Text(this.title)
            .fontSize(typeScale.cardTitle.fontSize)
            .fontWeight(FontWeight.Medium)
            .fontColor(appearance.tokens().foreground)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.workingName !== '') {
            Text(t('{name} is working', { 'name': this.workingName }))
              .fontSize(typeScale.caption.fontSize)
              .fontColor(appearance.tokens().mutedForeground)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        if (this.groupId) {
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize('16vp')
            .fontColor([appearance.tokens().mutedForeground])
        }
      }
      .layoutWeight(1)
      .accessibilityText(this.groupId ? `${this.title}, ${t('Group settings')}` : `${this.title}, ${t('View profile')}`)
      .onClick((): void => {
        this.onOpenProfile();
      })
      if (!this.readOnly && (this.botId || this.groupId)) {
        PinnedPagesStrip({ stack: this.stack, botId: this.botId, groupId: this.groupId, spaceId: this.spaceId })
      }
      if (this.readOnly) {
        Text(t('Restore')).fontSize(typeScale.secondary.fontSize).fontColor(appearance.tokens().link)
          .constraintSize({ minHeight: 44 }).padding({ left: 8, right: 8 })
          .enabled(!this.restoring).accessibilityText(t('Restore')).onClick((): void => { this.onRestore(); })
      } else {
        Text('⋯').fontSize(22).fontColor(appearance.tokens().foreground)
          .id('thread-actions').accessibilityText(t('Chat actions')).constraintSize({ minWidth: 44, minHeight: 44 })
          .bindMenu(this.chatMenu)
      }
    }
    .width('100%')
    .padding({ left: 4, right: 16, top: 8, bottom: 8 })
  }
}
