// B13 rows of the Members screen: a row that carries its actions in a menu behind a "⋯" control
// (a member the viewer may manage, a pending invitation, an allowed domain — mobile keeps these in
// the row's long-press menu; here the control makes them visible), and a row whose detail runs over
// several lines (a member's month, an audit event).
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ModelSettingsRow } from '../models/ui/model-controls';

@ComponentV2
export struct OrganizationActionRow {
  @Require @Param title: string;
  @Param detail: string = '';
  @Param value: string = '';
  /** What the "⋯" control is announced as, naming the thing it acts on. */
  @Require @Param moreLabel: string;
  @Param disabled: boolean = false;
  /** The menu's first action; empty hides the control. */
  @Param firstLabel: string = '';
  @Param firstDestructive: boolean = false;
  /** The menu's second action, when there is one. */
  @Param secondLabel: string = '';
  @Param secondDestructive: boolean = false;
  @Event onFirst: () => void = (): void => {};
  @Event onSecond: () => void = (): void => {};

  @Builder
  actionsMenu() {
    Menu() {
      MenuItem({ content: this.firstLabel })
        .contentFontColor(this.firstDestructive ? appearance.tokens().destructive : appearance.tokens().foreground)
        .enabled(!this.disabled)
        .onClick((): void => { this.onFirst(); })
      if (this.secondLabel) {
        MenuItem({ content: this.secondLabel })
          .contentFontColor(this.secondDestructive ? appearance.tokens().destructive : appearance.tokens().foreground)
          .enabled(!this.disabled)
          .onClick((): void => { this.onSecond(); })
      }
    }
  }

  build() {
    Row() {
      ModelSettingsRow({
        title: this.title,
        detail: this.detail,
        value: this.value,
        disabled: this.disabled,
        interactive: false,
      })
        .layoutWeight(1)
      if (this.firstLabel) {
        Text('⋯')
          .fontSize(24)
          .fontColor(appearance.tokens().mutedForeground)
          .width(44)
          .height(44)
          .margin({ right: 4 })
          .textAlign(TextAlign.Center)
          .accessibilityText(this.moreLabel)
          .bindMenu(this.actionsMenu)
      }
    }
    .width('100%')
    .backgroundColor(appearance.tokens().card)
  }
}

/** A title over a multi-line detail, with a value at the end and optionally the way into more. */
@ComponentV2
export struct OrganizationDetailRow {
  @Require @Param title: string;
  @Param detail: string = '';
  /** A quiet fact at the end of the row. */
  @Param value: string = '';
  /** The action at the end; empty makes the row read-only. */
  @Param actionLabel: string = '';
  @Param disabled: boolean = false;
  @Event onTap: () => void = (): void => {};

  build() {
    Row({ space: 10 }) {
      Column({ space: 6 }) {
        Text(this.title)
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().foreground)
        Text(this.detail)
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (this.value) {
        Text(this.value)
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .maxLines(1)
          .constraintSize({ maxWidth: '34%' })
      }
      if (this.actionLabel) {
        Text(this.actionLabel)
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().link)
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 16, right: 12, top: 10, bottom: 10 })
    .backgroundColor(appearance.tokens().card)
    .opacity(this.disabled ? 0.5 : 1)
    .accessibilityText([this.title, this.detail, this.value, this.actionLabel].filter((text: string): boolean =>
      text.length > 0).join(', '))
    .onClick(this.actionLabel && !this.disabled ? ((): void => { this.onTap(); }) : undefined)
  }
}
