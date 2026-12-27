// The chat's title bar (ThreadPage's head): back, the bot's or group's avatar and name, and who
// is working. The page decides what a tap on it does.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { t } from '../../i18n/i18n';
import { ChatAvatar } from '../../uikit/avatar';

@ComponentV2
export struct ThreadHeader {
  @Param title: string = '';
  @Param groupId: string = '';
  /** The bot whose run is working, by name; empty when no run is working. */
  @Param workingName: string = '';
  @Param botColor: string = '';
  @Event onBack: () => void = (): void => {};
  @Event onOpenProfile: () => void = (): void => {};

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
    }
    .width('100%')
    .padding({ left: 4, right: 16, top: 8, bottom: 8 })
  }
}
