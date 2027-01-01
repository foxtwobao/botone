// The colors your own bubbles wear in a bot's chat, ported from core's
// avatars/bot-avatar-colors.ts (chatUserBubbleColors): the bot's color under white text, deepened
// only as far as 3:1 contrast so the bubble still matches the avatar. The color darkens in OKLCH
// so it keeps its hue and saturation instead of turning muddy. Photo avatars get a chromatic hue;
// white avatars keep the neutral bubble.
import { AVATAR_HATS, AVATAR_PROPS, BIRD_OUTFITS, BOT_COLOR_LIST } from '../uikit/tokens.generated';
import type { BotColorDef } from '../uikit/tokens.generated';

export interface BubbleColors {
  background: string;
  foreground: string;
}

const HEX_COLOR = /^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6})$/;
const AVATAR_FILE_URL = /^\/api\/v1\/bot-avatars\/[\w-]+\/[\w-]+\/[a-f0-9]{32}$/;
const LIGHT_TEXT = '#FFFFFF';
/** Enough for white text while keeping the bubble close to the avatar's color. */
const BUBBLE_TEXT_CONTRAST = 3;

interface ParsedAvatar {
  /** 'image' | 'shape' | 'color' | 'other'. */
  kind: string;
  color: string;
}

function botPaletteColor(key: string): BotColorDef | null {
  const clean = key.toLowerCase();
  for (const item of BOT_COLOR_LIST) {
    if (item.id === clean || item.name.toLowerCase() === clean) {
      return item;
    }
  }
  return null;
}

/** The color a dressed value carries (`#color::wear_prop.hat.outfit`); '' when it is not one. */
function dressedColor(raw: string): string {
  if (!raw.startsWith('#') || !raw.includes('::wear_')) {
    return '';
  }
  const parts = raw.split('::wear_');
  const color = parts[0];
  const suffix = parts[1];
  if (!color || !suffix || parts.length > 2 || !HEX_COLOR.test(color)) {
    return '';
  }
  const worn = suffix.split('.');
  if (worn.length !== 3 || !AVATAR_PROPS.includes(worn[0]) || !AVATAR_HATS.includes(worn[1])
    || !BIRD_OUTFITS.includes(worn[2])) {
    return '';
  }
  return color;
}

/** A bot's avatar value as what it is (contracts parseBotAvatarValue). */
function parseBotAvatarValue(raw: string): ParsedAvatar {
  if (raw.startsWith('data:image/') || AVATAR_FILE_URL.test(raw)) {
    const image: ParsedAvatar = { kind: 'image', color: '' };
    return image;
  }
  if (raw.includes('::shape_')) {
    const parts = raw.split('::shape_');
    const shape: ParsedAvatar = { kind: 'shape', color: parts[0] || '#F97316' };
    return shape;
  }
  const dressed = dressedColor(raw);
  if (dressed !== '') {
    const color: ParsedAvatar = { kind: 'color', color: dressed };
    return color;
  }
  if (HEX_COLOR.test(raw)) {
    const color: ParsedAvatar = { kind: 'color', color: raw };
    return color;
  }
  const palette = botPaletteColor(raw);
  if (palette !== null) {
    const color: ParsedAvatar = { kind: 'color', color: palette.hex };
    return color;
  }
  const other: ParsedAvatar = { kind: 'other', color: '' };
  return other;
}

function shippedHash(value: string): number {
  let hash = 2166136261;
  for (let index = 0; index < value.length; index += 1) {
    hash = Math.imul(hash ^ value.charCodeAt(index), 16777619);
  }
  return hash >>> 0;
}

/** The generator the shipped palette pick uses (core shippedRandom); one number per call. */
class ShippedRandom {
  private value: number;

  constructor(seed: number) {
    this.value = seed >>> 0;
  }

  next(): number {
    this.value = (this.value + 1831565813) | 0;
    let next = Math.imul(this.value ^ (this.value >>> 15), 1 | this.value);
    next = (next + Math.imul(next ^ (next >>> 7), 61 | next)) ^ next;
    return ((next ^ (next >>> 14)) >>> 0) / 4294967296;
  }
}

/** A bot's color def: the one its value names, else the one its identity hashes to. */
function resolvePersonaColorDef(identity: string, explicitColor: string): BotColorDef {
  let color = explicitColor;
  if (color !== '') {
    if (color.includes('::')) {
      const parsed = parseBotAvatarValue(color);
      if (parsed.kind === 'shape' || parsed.kind === 'color') {
        color = parsed.color;
      }
    }
    const clean = color.toLowerCase();
    const foundById = botPaletteColor(color);
    if (foundById !== null) {
      return foundById;
    }
    for (const candidate of BOT_COLOR_LIST) {
      if (candidate.hex.toLowerCase() === clean
        || (candidate.previousHex !== undefined && candidate.previousHex.toLowerCase() === clean)) {
        return candidate;
      }
    }
    if (/^#(?:[0-9a-f]{3}|[0-9a-f]{6})$/i.test(color)) {
      const custom: BotColorDef = { id: 'custom', name: 'Custom', hex: color };
      return custom;
    }
  }
  return fallbackPaletteColor(identity, BOT_COLOR_LIST);
}

const PHOTO_FALLBACK_COLORS = BOT_COLOR_LIST.filter((color: BotColorDef): boolean =>
  color.id !== 'white' && color.id !== 'gray');

function fallbackPaletteColor(identity: string, palette: BotColorDef[]): BotColorDef {
  const seed = (shippedHash(identity) ^ Math.imul(1, 2654435769)) >>> 0;
  const index = Math.floor(new ShippedRandom((seed ^ 2654435769) >>> 0).next() * palette.length);
  return palette[index % palette.length] ?? palette[0];
}

function expandHex(hex: string): string {
  const value = hex.replace('#', '');
  if (value.length === 3) {
    return value.charAt(0) + value.charAt(0) + value.charAt(1) + value.charAt(1)
      + value.charAt(2) + value.charAt(2);
  }
  return value;
}

function channel(hex: string, offset: number, threshold: number): number {
  const value = (parseInt(hex.substring(offset, offset + 2), 16) || 0) / 255;
  return value <= threshold ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4);
}

function relativeLuminance(hex: string): number {
  const value = expandHex(hex);
  return 0.2126 * channel(value, 0, 0.03928) + 0.7152 * channel(value, 2, 0.03928)
    + 0.0722 * channel(value, 4, 0.03928);
}

/** WCAG contrast ratio between two hex colors. */
export function contrastRatio(a: string, b: string): number {
  const first = relativeLuminance(a);
  const second = relativeLuminance(b);
  const high = Math.max(first, second);
  const low = Math.min(first, second);
  return (high + 0.05) / (low + 0.05);
}

/** A hex as OKLCH: [lightness, chroma, hue]. */
function hexToOklch(hex: string): number[] {
  const value = expandHex(hex);
  const r = channel(value, 0, 0.04045);
  const g = channel(value, 2, 0.04045);
  const b = channel(value, 4, 0.04045);
  const l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
  const m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
  const s = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
  const lightness = 0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s;
  const a = 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s;
  const bb = 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s;
  return [lightness, Math.hypot(a, bb), Math.atan2(bb, a)];
}

function oklchToHex(lightness: number, chroma: number, hue: number): string {
  const a = chroma * Math.cos(hue);
  const b = chroma * Math.sin(hue);
  const l = Math.pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3);
  const m = Math.pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3);
  const s = Math.pow(lightness - 0.0894841775 * a - 1.291485548 * b, 3);
  const linear = [
    4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
    -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s,
  ];
  let hex = '#';
  for (const value of linear) {
    const clamped = Math.min(1, Math.max(0, value));
    const srgb = clamped <= 0.0031308 ? clamped * 12.92
      : 1.055 * Math.pow(clamped, 1 / 2.4) - 0.055;
    const part = Math.round(srgb * 255).toString(16);
    hex += part.length < 2 ? `0${part}` : part;
  }
  return hex.toUpperCase();
}

/** The color itself when it contrasts enough with the surface, else the same hue moved away. */
function contrastingTint(hex: string, surface: string, ratio: number, fallback: string): string {
  if (contrastRatio(hex, surface) >= ratio) {
    return hex;
  }
  const oklch = hexToOklch(hex);
  const step = relativeLuminance(surface) > relativeLuminance(fallback) ? -0.01 : 0.01;
  for (let l = oklch[0] + step; l > 0 && l < 1; l += step) {
    const tint = oklchToHex(l, oklch[1], oklch[2]);
    if (contrastRatio(tint, surface) >= ratio) {
      return tint;
    }
  }
  return fallback;
}

/**
 * Your messages in a bot's chat wear that bot's color under white text; null keeps the neutral
 * bubble for white avatars.
 */
export function chatUserBubbleColors(avatarValue: string, identity: string): BubbleColors | null {
  const parsed = parseBotAvatarValue(avatarValue);
  const def = parsed.kind === 'image' || parsed.kind === 'other'
    ? fallbackPaletteColor(identity, PHOTO_FALLBACK_COLORS)
    : resolvePersonaColorDef(identity, parsed.color);
  if (def.id === 'white' || expandHex(def.hex).toUpperCase() === 'FFFFFF') {
    return null;
  }
  const colors: BubbleColors = {
    background: contrastingTint(`#${expandHex(def.hex)}`.toUpperCase(), LIGHT_TEXT,
      BUBBLE_TEXT_CONTRAST, '#000000'),
    foreground: LIGHT_TEXT,
  };
  return colors;
}
