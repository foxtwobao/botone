// Small native settings primitives shared by the model pages. Colours and type come from Harmony tokens.
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { t } from '../../../i18n/i18n';
import { ModelMarkIcon } from './ModelMarkIcon';

export interface ModelMenuChoice {
  key: string;
  label: string;
  disabled?: boolean;
  destructive?: boolean;
}

export function thinkingLevelLabel(level: string): string {
  if (level === 'off') return t('Off');
  if (level === 'xhigh') return t('Extra high');
  if (level === 'low') return t('Low');
  if (level === 'medium') return t('Medium');
  if (level === 'high') return t('High');
  if (level === 'minimal') return t('Minimal');
  return t('Max');
}

@ComponentV2
export struct ModelPageHeader {
  @Param title: string = '';
  @Param actionLabel: string = '';
  @Param actionBusy: boolean = false;
  @Param actionEnabled: boolean = true;
  @Param actionDestructive: boolean = false;
  @Event onBack: () => void = (): void => {};
  @Event onAction: () => void = (): void => {};

  build() {
    Row({ space: 12 }) {
      SymbolGlyph($r('sys.symbol.chevron_left'))
        .fontSize('24vp')
        .fontColor([appearance.tokens().foreground])
        .padding({ left: 8, right: 8 })
        .accessibilityText(t('Back'))
        .onClick((): void => { this.onBack(); })
      Text(this.title)
        .fontSize(typeScale.title.fontSize)
        .fontWeight(FontWeight.Bold)
        .fontColor(appearance.tokens().foreground)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (this.actionLabel) {
        if (this.actionBusy) {
          LoadingProgress().width(22).height(22).color(appearance.tokens().foreground)
        } else {
          Row() {
            Text(this.actionLabel)
              .fontSize(typeScale.body.fontSize)
              .fontColor(this.actionDestructive ? appearance.tokens().destructive : appearance.tokens().link)
              .opacity(this.actionEnabled ? 1 : 0.5)
              .accessibilityText(this.actionLabel)
          }
          .constraintSize({ minHeight: 44 })
          .padding({ left: 12, right: 4 })
          .onClick((): void => { if (this.actionEnabled) this.onAction(); })
        }
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 44 })
  }
}

@ComponentV2
export struct ModelSectionLabel {
  @Param label: string = '';
  build() {
    Text(this.label)
      .fontSize(typeScale.secondary.fontSize)
      .fontColor(appearance.tokens().mutedForeground)
      .width('100%')
      .padding({ left: 4, bottom: 7 })
  }
}

@ComponentV2
export struct ModelSettingsRow {
  @Param title: string = '';
  @Param detail: string = '';
  @Param value: string = '';
  @Param number: number = 0;
  @Param markProvider: string = '';
  @Param chevron: boolean = false;
  @Param selected: boolean = false;
  @Param tinted: boolean = false;
  @Param destructive: boolean = false;
  @Param disabled: boolean = false;
  @Param interactive: boolean = true;
  @Event onTap: () => void = (): void => {};

  build() {
    Row({ space: 10 }) {
      if (this.markProvider) {
        ModelMarkIcon({ provider: this.markProvider })
      }
      if (this.number > 0) {
        Text(String(this.number))
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .width(20)
      }
      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(typeScale.body.fontSize)
          .fontColor(this.destructive ? appearance.tokens().destructive
            : this.tinted ? appearance.tokens().link : appearance.tokens().foreground)
          .maxLines(2)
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
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '42%' })
      }
      if (this.selected) {
        SymbolGlyph($r('sys.symbol.checkmark')).fontSize('18vp')
          .fontColor([appearance.tokens().foreground])
      }
      if (this.chevron) {
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize('16vp')
          .fontColor([appearance.tokens().mutedForeground])
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 16, right: 12, top: 10, bottom: 10 })
    .backgroundColor(appearance.tokens().card)
    .opacity(this.disabled ? 0.5 : 1)
    .accessibilityText(this.detail ? `${this.title}, ${this.detail}` : this.title)
    .onClick(this.interactive ? ((): void => { if (!this.disabled) this.onTap(); }) : undefined)
  }
}

@ComponentV2
export struct ModelMenuRow {
  @Param label: string = '';
  @Param value: string = '';
  @Param detail: string = '';
  @Param choices: ModelMenuChoice[] = [];
  @Param selected: string = '';
  @Param disabled: boolean = false;
  @Event onSelect: (key: string) => void = (_key: string): void => {};

  @Builder
  menu() {
    Menu() {
      ForEach(this.choices, (choice: ModelMenuChoice): void => {
        MenuItem({ content: choice.label })
          .selected(this.selected === choice.key)
          .selectIcon(true)
          .contentFontColor(choice.destructive === true ? appearance.tokens().destructive : appearance.tokens().foreground)
          .enabled(!this.disabled && !choice.disabled)
          .onClick((): void => { if (!this.disabled && !choice.disabled) this.onSelect(choice.key); })
      }, (choice: ModelMenuChoice): string => choice.key)
    }
  }

  build() {
    ModelSettingsRow({ title: this.label, value: this.value, detail: this.detail, chevron: true, disabled: this.disabled, interactive: false })
      .bindMenu(this.menu)
  }
}

@ComponentV2
export struct ModelToggleRow {
  @Param label: string = '';
  @Param detail: string = '';
  @Param value: boolean = false;
  @Param disabled: boolean = false;
  @Event onChange: (value: boolean) => void = (_value: boolean): void => {};

  build() {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text(this.label)
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().foreground)
          .width('100%')
        if (this.detail) {
          Text(this.detail)
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Toggle({ type: ToggleType.Switch, isOn: this.value })
        .selectedColor(appearance.tokens().primary)
        .enabled(!this.disabled)
        .accessibilityText(this.label)
        .onChange((value: boolean): void => { this.onChange(value); })
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 16, right: 16, top: 10, bottom: 10 })
    .backgroundColor(appearance.tokens().card)
    .opacity(this.disabled ? 0.5 : 1)
  }
}

@ComponentV2
export struct ModelSearchField {
  @Param value: string = '';
  @Param placeholder: string = '';
  @Event onChange: (value: string) => void = (_value: string): void => {};
  build() {
    TextInput({ text: this.value, placeholder: this.placeholder || t('Search') })
      .width('100%')
      .height(44)
      .fontSize(typeScale.body.fontSize)
      .fontColor(appearance.tokens().foreground)
      .placeholderColor(appearance.tokens().faintForeground)
      .backgroundColor(appearance.tokens().card)
      .borderRadius(12)
      .padding({ left: 14, right: 14 })
      .accessibilityText(this.placeholder || t('Search'))
      .onChange((value: string): void => { this.onChange(value); })
  }
}

@ComponentV2
export struct ModelSecondaryText {
  @Param text: string = '';
  @Param warning: boolean = false;
  build() {
    if (this.text) {
      Text(this.text)
        .fontSize(typeScale.secondary.fontSize)
        .fontColor(this.warning ? appearance.tokens().warning : appearance.tokens().mutedForeground)
        .width('100%')
    }
  }
}
