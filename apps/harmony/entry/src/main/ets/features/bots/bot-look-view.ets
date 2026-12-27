// Native bot look preview and picker: palette, organic/studio shapes and illustrated wardrobes.
import { appearance } from '../../uikit/theme';
import { avatarInitialColor, resolveBotColor } from '../../uikit/avatar';
import { typeScale } from '../../uikit/tokens.generated';
import { t } from '../../i18n/i18n';
import { ModelMenuRow, ModelSectionLabel } from '../models/ui/model-controls';
import type { ModelMenuChoice } from '../models/ui/model-controls';
import {
  botLookState,
  botLookWithColor,
  botLookWithShape,
  BOT_COLORS,
  organicAvatarFamily,
  parseWardrobe,
  wardrobeChoices,
} from './bot-look-rules';
import type { WardrobeChoice, WardrobeChoiceGroup } from './bot-look-rules';
import { image } from '@kit.ImageKit';
import { loadServerBotAvatar } from './bot-avatar-image';

const SHAPE_GLYPHS: string[] = ['●', '◆', '▲', '■', '✦', '⬢', '◐', '✿'];
const PACK_KEYS: string[] = ['organic', 'graphic', 'matte', 'birds', 'rakazo'];

export function avatarSetLabel(set: string): string {
  if (set === 'graphic') return t('Graphic');
  if (set === 'matte') return t('Matte');
  if (set === 'birds') return t('Birds');
  if (set === 'rakazo') return t('Minimal');
  return t('Original');
}

export function wardrobeItemLabel(item: string, group: string): string {
  if (item === 'none') return group === 'hat' ? t('No headwear') : group === 'prop' ? t('No accessory') : t('None');
  const labels: Record<string, string> = {};
  labels['mail'] = t('Envelope');
  labels['search'] = t('Magnifying glass');
  labels['code'] = t('Laptop');
  labels['coffee'] = t('Coffee');
  labels['camera'] = t('Camera');
  labels['calendar'] = t('Calendar');
  labels['book'] = t('Book');
  labels['rocket'] = t('Rocket');
  labels['record'] = t('Record');
  labels['chart'] = t('Chart');
  labels['gift'] = t('Gift');
  labels['globe'] = t('Globe');
  labels['headphones'] = t('Headphones');
  labels['sprout'] = t('Sprout');
  labels['wizard'] = t('Wizard hat');
  labels['flower'] = t('Flower');
  labels['rain'] = t('Rain hat');
  labels['beanie'] = t('Beanie');
  labels['pilot'] = t('Pilot');
  labels['gardener'] = t('Gardener');
  labels['dj'] = t('DJ');
  labels['artist'] = t('Artist');
  labels['sailor'] = t('Sailor');
  labels['ranger'] = t('Ranger');
  return labels[item] ?? t('Avatar');
}

function glyphForProp(prop: string): string {
  if (prop === 'mail') return '✉';
  if (prop === 'search') return '⌕';
  if (prop === 'code') return '‹›';
  if (prop === 'coffee') return '☕';
  if (prop === 'camera') return '◉';
  if (prop === 'calendar') return '▣';
  if (prop === 'book') return '▤';
  if (prop === 'rocket') return '↗';
  if (prop === 'record') return '●';
  if (prop === 'chart') return '▥';
  if (prop === 'gift') return '◇';
  if (prop === 'globe') return '◎';
  return '';
}

function glyphForHat(hat: string): string {
  if (hat === 'headphones') return '♫';
  if (hat === 'sprout' || hat === 'flower') return '✿';
  if (hat === 'wizard') return '▲';
  if (hat === 'rain' || hat === 'beanie') return '⌒';
  return '';
}

function glyphForOutfit(outfit: string): string {
  if (outfit === 'pilot') return '✈';
  if (outfit === 'gardener') return '✿';
  if (outfit === 'dj') return '♫';
  if (outfit === 'artist') return '✎';
  if (outfit === 'sailor') return '⚓';
  return '▲';
}

@ComponentV2
export struct BotLookAvatar {
  @Param color: string = '';
  @Param identity: string = '';
  @Param avatarSet: string = 'organic';
  @Param diameter: number = 64;
  @Param working: boolean = false;
  @Local serverImage: image.PixelMap | null = null;
  private imageGeneration: number = 0;

  aboutToAppear(): void {
    void this.loadServerImage();
  }

  aboutToDisappear(): void {
    this.imageGeneration += 1;
    this.clearServerImage();
  }

  @Monitor('color')
  onColorChange(): void {
    void this.loadServerImage();
  }

  private clearServerImage(): void {
    const current = this.serverImage;
    this.serverImage = null;
    if (current !== null) void current.release();
  }

  private async loadServerImage(): Promise<void> {
    const generation = ++this.imageGeneration;
    const path = this.color;
    this.clearServerImage();
    if (!path.startsWith('/api/v1/bot-avatars/')) return;
    try {
      const loaded = await loadServerBotAvatar(path);
      if (generation !== this.imageGeneration || path !== this.color) {
        void loaded.release();
        return;
      }
      this.serverImage = loaded;
    } catch (err) {
      if (generation === this.imageGeneration) this.clearServerImage();
    }
  }

  private glyph(): string {
    const state = botLookState(this.color);
    if (state.shapeIndex !== null) return SHAPE_GLYPHS[state.shapeIndex % SHAPE_GLYPHS.length];
    if (this.avatarSet === 'rakazo') return 'R';
    const dressed = parseWardrobe(this.color)?.wardrobe;
    if (this.avatarSet === 'birds') return glyphForOutfit(dressed?.outfit ?? 'ranger');
    const prop = glyphForProp(dressed?.prop ?? 'none');
    if (prop) return prop;
    const hat = glyphForHat(dressed?.hat ?? 'none');
    if (hat) return hat;
    return SHAPE_GLYPHS[organicAvatarFamily(this.identity) % SHAPE_GLYPHS.length];
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      if (botLookState(this.color).photo && this.color.startsWith('data:image/')) {
        Image(this.color)
          .width(this.diameter)
          .height(this.diameter)
          .objectFit(ImageFit.Cover)
          .borderRadius(this.diameter / 2)
          .accessibilityText(t('Avatar'))
      } else if (this.color.startsWith('/api/v1/bot-avatars/') && this.serverImage !== null) {
        Image(this.serverImage!)
          .width(this.diameter)
          .height(this.diameter)
          .objectFit(ImageFit.Cover)
          .borderRadius(this.diameter / 2)
          .accessibilityText(t('Avatar'))
          .onError((): void => { this.clearServerImage(); })
      } else {
        Stack({ alignContent: Alignment.Center }) {
          Circle()
            .width(this.diameter)
            .height(this.diameter)
            .fill(resolveBotColor(botLookState(this.color).color))
          Text(this.glyph())
            .fontSize(this.diameter * 0.42)
            .fontWeight(FontWeight.Medium)
            .fontColor(avatarInitialColor(resolveBotColor(botLookState(this.color).color)))
            .textAlign(TextAlign.Center)
        }
        .width(this.diameter)
        .height(this.diameter)
      }
      if (this.working) {
        Circle()
          .width(this.diameter * 0.22)
          .height(this.diameter * 0.22)
          .fill(appearance.tokens().workingDot)
          .stroke(appearance.tokens().background)
          .strokeWidth(2)
      }
    }
    .width(this.diameter)
    .height(this.diameter)
    .accessibilityText(t('Avatar'))
  }
}

@ComponentV2
export struct BotLookPicker {
  @Param value: string = '';
  @Param identity: string = '';
  @Param avatarSet: string = 'organic';
  @Param organicIdentities: string[] = [];
  @Param showIconSet: boolean = false;
  @Param disabled: boolean = false;
  @Event onChange: (value: string, identity: string) => void = (_value: string, _identity: string): void => {};
  @Event onSetChange: (set: string) => void = (_set: string): void => {};

  private packChoices(): ModelMenuChoice[] {
    return PACK_KEYS.map((key: string): ModelMenuChoice => ({ key: key, label: avatarSetLabel(key) }));
  }

  private groups(): WardrobeChoiceGroup[] {
    return wardrobeChoices(this.avatarSet, this.value, this.identity);
  }

  @Builder
  palette() {
    ModelSectionLabel({ label: t('Color') })
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(BOT_COLORS, (color: string, index: number): void => {
        Stack({ alignContent: Alignment.Center }) {
          Circle()
            .width(34)
            .height(34)
            .fill(color)
            .stroke(appearance.tokens().border)
            .strokeWidth(1)
          if (!botLookState(this.value).photo
            && botLookState(this.value).color.toLowerCase() === color.toLowerCase()) {
            SymbolGlyph($r('sys.symbol.checkmark'))
              .fontSize('17vp')
              .fontColor([avatarInitialColor(color)])
          }
        }
        .width(44)
        .height(44)
        .borderRadius(22)
        .borderWidth(botLookState(this.value).color.toLowerCase() === color.toLowerCase() ? 2 : 0)
        .borderColor(appearance.tokens().foreground)
        .accessibilityText(t('Color {number}', { 'number': index + 1 }))
        .onClick((): void => {
          if (!this.disabled) this.onChange(botLookWithColor(this.value, color), this.identity);
        })
      }, (color: string): string => color)
    }
    .width('100%')
  }

  @Builder
  organicShapes() {
    ModelSectionLabel({ label: t('Shape') })
    Flex({ wrap: FlexWrap.Wrap }) {
      if (this.organicIdentities.length > 0) {
        ForEach(this.organicIdentities, (identity: string, index: number): void => {
          Column() {
            BotLookAvatar({
              color: botLookState(this.value).color, identity: identity, avatarSet: 'organic', diameter: 38,
            })
          }
          .width(48)
          .height(48)
          .justifyContent(FlexAlign.Center)
          .borderRadius(12)
          .borderWidth(this.identity === identity && botLookState(this.value).defaultLook ? 2 : 0)
          .borderColor(appearance.tokens().foreground)
          .accessibilityText(t('Shape {number}', { 'number': index + 1 }))
          .onClick((): void => {
            if (!this.disabled) this.onChange(botLookState(this.value).color, identity);
          })
        }, (identity: string): string => identity)
      } else {
        Column() {
          BotLookAvatar({
            color: botLookState(this.value).color, identity: this.identity, avatarSet: 'organic', diameter: 38,
          })
        }
        .width(48)
        .height(48)
        .justifyContent(FlexAlign.Center)
        .borderRadius(12)
        .borderWidth(botLookState(this.value).defaultLook ? 2 : 0)
        .borderColor(appearance.tokens().foreground)
        .accessibilityText(t('Default'))
        .onClick((): void => {
          if (!this.disabled) this.onChange(botLookState(this.value).color, this.identity);
        })
      }
      ForEach([0, 1, 2, 3, 4, 5, 6, 7], (shape: number, index: number): void => {
        Column() {
          BotLookAvatar({
            color: botLookWithShape(botLookState(this.value).color, shape),
            identity: this.identity, avatarSet: 'organic', diameter: 38,
          })
        }
        .width(48)
        .height(48)
        .justifyContent(FlexAlign.Center)
        .borderRadius(12)
        .borderWidth(botLookState(this.value).shapeIndex === shape ? 2 : 0)
        .borderColor(appearance.tokens().foreground)
        .accessibilityText(t('Shape {number}', { 'number': index + 1 + this.organicIdentities.length }))
        .onClick((): void => {
          if (!this.disabled) this.onChange(botLookWithShape(botLookState(this.value).color, shape), this.identity);
        })
      }, (shape: number): string => String(shape))
    }
    .width('100%')
  }

  @Builder
  wardrobes() {
    ForEach(this.groups(), (group: WardrobeChoiceGroup): void => {
      ModelSectionLabel({ label: group.key === 'hat' ? t('Headwear') : group.key === 'prop' ? t('Accessory') : t('Outfit') })
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(group.items, (choice: WardrobeChoice): void => {
          Text(wardrobeItemLabel(choice.item, group.key))
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(choice.selected ? appearance.tokens().foreground : appearance.tokens().mutedForeground)
            .constraintSize({ minHeight: 44 })
            .padding({ left: 12, right: 12, top: 10, bottom: 10 })
            .backgroundColor(choice.selected ? appearance.tokens().muted : appearance.tokens().card)
            .borderRadius(10)
            .margin({ right: 8, bottom: 8 })
            .accessibilityText(wardrobeItemLabel(choice.item, group.key))
            .onClick((): void => {
              if (!this.disabled && !choice.selected) this.onChange(choice.value, this.identity);
            })
        }, (choice: WardrobeChoice): string => choice.value)
      }
      .width('100%')
    }, (group: WardrobeChoiceGroup): string => group.key)
  }

  build() {
    Column({ space: 12 }) {
      if (this.showIconSet) {
        ModelMenuRow({
          label: t('Icon set'), value: avatarSetLabel(this.avatarSet), choices: this.packChoices(),
          selected: this.avatarSet, disabled: this.disabled,
          onSelect: (set: string): void => { this.onSetChange(set); },
        })
        .clip(true)
        .borderRadius(12)
      }
      if (this.avatarSet === 'organic') this.organicShapes()
      this.palette()
      if (this.avatarSet !== 'organic' && this.avatarSet !== 'rakazo') this.wardrobes()
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
