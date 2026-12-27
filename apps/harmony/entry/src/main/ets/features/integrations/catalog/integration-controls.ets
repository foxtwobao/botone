// Integration-specific native rows. Icons fall back to a monochrome initial; only HTTPS images
// are fetched, and a failed image never replaces the accessible app name.
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import type { ConnectionCatalogItemView } from '../../../contract/decode-integrations';
import { t } from '../../../i18n/i18n';

@ComponentV2
export struct ConnectorIcon {
  @Param logo: string = '';
  @Param name: string = '';
  @Param dimension: number = 40;
  @Local failed: boolean = false;

  private initial(): string {
    const trimmed = this.name.trim();
    return trimmed ? trimmed.slice(0, 1).toUpperCase() : '?';
  }

  build() {
    if (this.logo.startsWith('https://') && !this.failed) {
      Image(this.logo)
        .width(this.dimension)
        .height(this.dimension)
        .borderRadius(10)
        .accessibilityText(this.name)
        .onError((): void => { this.failed = true; })
    } else {
      Row() {
        Text(this.initial())
          .fontSize(typeScale.headline.fontSize)
          .fontWeight(FontWeight.Medium)
          .fontColor(appearance.tokens().foreground)
      }
      .width(this.dimension)
      .height(this.dimension)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(appearance.tokens().secondary)
      .borderRadius(10)
      .accessibilityText(this.name)
    }
  }
}

@ComponentV2
export struct SkillIcon {
  @Param name: string = '';
  @Param dimension: number = 36;

  build() {
    Row() {
      SymbolGlyph($r('sys.symbol.doc'))
        .fontSize('18vp')
        .fontColor([appearance.tokens().foreground])
    }
    .width(this.dimension)
    .height(this.dimension)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(appearance.tokens().secondary)
    .borderRadius(10)
    .accessibilityText(this.name)
  }
}

@ComponentV2
export struct IntegrationCompactButton {
  @Param label: string = '';
  @Param busy: boolean = false;
  @Param disabled: boolean = false;
  @Param destructive: boolean = false;
  @Event onTap: () => void = (): void => {};

  build() {
    Button({ type: ButtonType.Capsule, stateEffect: true }) {
      if (this.busy) {
        LoadingProgress().width(18).height(18).color(appearance.tokens().foreground)
      } else {
        Text(this.label)
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(this.destructive ? appearance.tokens().destructive : appearance.tokens().foreground)
      }
    }
    .constraintSize({ minWidth: 76, minHeight: 44 })
    .padding({ left: 12, right: 12 })
    .backgroundColor(appearance.tokens().muted)
    .enabled(!this.disabled && !this.busy)
    .opacity(this.disabled && !this.busy ? 0.5 : 1)
    .accessibilityText(this.label)
    .onClick((): void => { this.onTap(); })
  }
}

@ComponentV2
export struct IntegrationCatalogTile {
  @Param item: ConnectionCatalogItemView = {
    connectorId: '', slug: '', name: '', description: '', logo: null, connected: false, noAuth: false, chatApp: false,
  };
  @Param detail: string = '';
  @Param status: string = '';
  @Param actionLabel: string = '';
  @Param busy: boolean = false;
  @Param disabled: boolean = false;
  @Event onAction: () => void = (): void => {};

  build() {
    Row({ space: 12 }) {
      ConnectorIcon({ logo: this.item.logo ?? '', name: this.item.name })
      Column({ space: 3 }) {
        Text(this.item.name)
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().foreground)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.detail || this.item.description) {
          Text(this.detail || this.item.description)
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (this.status) {
        Text(this.status)
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(this.status === t('Connected') ? appearance.tokens().success : appearance.tokens().warning)
      } else if (this.actionLabel) {
        IntegrationCompactButton({ label: this.actionLabel, busy: this.busy, disabled: this.disabled, onTap: this.onAction })
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 64 })
    .padding(12)
    .backgroundColor(appearance.tokens().card)
    .accessibilityText(this.item.name)
  }
}

@ComponentV2
export struct IntegrationNavigationRow {
  @Param title: string = '';
  @Param detail: string = '';
  @Param value: string = '';
  @Param logo: string = '';
  @Param skill: boolean = false;
  @Param chevron: boolean = true;
  @Param clickable: boolean = true;
  @Param disabled: boolean = false;
  @Event onTap: () => void = (): void => {};

  build() {
    Row({ space: 12 }) {
      if (this.title && this.skill) SkillIcon({ name: this.title })
      else if (this.title) ConnectorIcon({ logo: this.logo, name: this.title, dimension: 36 })
      Column({ space: 3 }) {
        Text(this.title)
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().foreground)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.detail) {
          Text(this.detail)
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (this.value) {
        Text(this.value)
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .maxLines(1)
          .constraintSize({ maxWidth: '38%' })
      }
      if (this.chevron) {
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize('16vp')
          .fontColor([appearance.tokens().mutedForeground])
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 60 })
    .padding(12)
    .backgroundColor(appearance.tokens().card)
    .opacity(this.disabled ? 0.5 : 1)
    .accessibilityText(this.detail ? `${this.title}, ${this.detail}` : this.title)
    .onClick((): void => { if (!this.disabled && this.clickable) this.onTap(); })
  }
}
