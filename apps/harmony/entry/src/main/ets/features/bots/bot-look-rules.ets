// Bot look rules ported from contracts/bot-avatar and core/bots/bot-look. The stored string is
// the RPC value: palette color, optional studio shape, or an illustrated set's wardrobe.
export const DEFAULT_BOT_AVATAR_COLOR = '#A97EFE';
export const BOT_COLORS: string[] = [
  '#FFFFFF', '#A97EFE', '#00C972', '#FF781C', '#1CC3B0', '#2A92FE',
  '#FFAF38', '#A27952', '#FF3E51', '#FF5EB1', '#94A3B8',
];
export const AVATAR_PROPS: string[] = [
  'mail', 'search', 'code', 'coffee', 'camera', 'calendar', 'book', 'rocket', 'record', 'chart',
  'gift', 'globe', 'none',
];
export const AVATAR_HATS: string[] = ['none', 'headphones', 'sprout', 'wizard', 'flower', 'rain', 'beanie'];
export const BIRD_OUTFITS: string[] = ['pilot', 'gardener', 'dj', 'artist', 'sailor', 'ranger'];
export const ORGANIC_AVATAR_HEART_FAMILY = 6;
export const ORGANIC_AVATAR_LOOKS: number[] = [0, 1, 2, 3, 4, 5, 7, 9];

const HEX_COLOR = /^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6})$/;
const DATA_IMAGE = /^data:image\/(?:png|jpeg|webp|gif);base64,[A-Za-z0-9+/]+={0,2}$/;
const AVATAR_FILE = /^\/api\/v1\/bot-avatars\/[\w-]+\/[\w-]+\/[a-f0-9]{32}$/;
const PREVIOUS_COLORS: Record<string, string> = {};
PREVIOUS_COLORS['#8b5cf6'] = '#A97EFE';
PREVIOUS_COLORS['#10b981'] = '#00C972';
PREVIOUS_COLORS['#f97316'] = '#FF781C';
PREVIOUS_COLORS['#06b6d4'] = '#1CC3B0';
PREVIOUS_COLORS['#3b82f6'] = '#2A92FE';
PREVIOUS_COLORS['#eab308'] = '#FFAF38';
PREVIOUS_COLORS['#8d6e63'] = '#A27952';
PREVIOUS_COLORS['#ef4444'] = '#FF3E51';
PREVIOUS_COLORS['#ec4899'] = '#FF5EB1';
PREVIOUS_COLORS['#64748b'] = '#94A3B8';

export interface BotLookState {
  photo: boolean;
  shapeIndex: number | null;
  color: string;
  defaultLook: boolean;
}

export interface AvatarWardrobeValue {
  prop: string;
  hat: string;
  outfit: string;
}

export interface ParsedWardrobe {
  color: string;
  wardrobe: AvatarWardrobeValue;
}

export interface NewBotLook {
  id: string;
  color: string;
  identity: string;
}

export interface ExistingBotLook {
  id?: string;
  color?: string;
  avatarSet?: string;
}

export interface NewBotLookInput {
  color: string;
  id?: string;
  avatarFamily?: number;
}

export interface WardrobeChoice {
  item: string;
  value: string;
  selected: boolean;
}

export interface WardrobeChoiceGroup {
  key: string;
  items: WardrobeChoice[];
}

export function resolveAvatarSet(value?: string): string {
  return value === 'graphic' || value === 'matte' || value === 'birds' || value === 'rakazo'
    ? value : 'organic';
}

export function resolveAvatarColor(value: string): string {
  return PREVIOUS_COLORS[value.toLowerCase()] ?? value;
}

export function avatarIdentitySeed(identity: string): number {
  let hash = 0;
  for (let index = 0; index < identity.length; index += 1) {
    hash = (hash << 5) - hash + identity.charCodeAt(index);
    hash |= 0;
  }
  return Math.abs(hash);
}

export function shippedHash(value: string): number {
  let hash = 2166136261;
  for (let index = 0; index < value.length; index += 1) {
    hash = Math.imul(hash ^ value.charCodeAt(index), 16777619);
  }
  return hash >>> 0;
}

export function organicAvatarFamily(identity: string): number {
  return avatarIdentitySeed(identity) % 10;
}

export function organicAvatarSampleIdentity(family: number): string {
  for (let index = 0; index < 1000; index += 1) {
    const identity = `look-${family}-${index}`;
    if (organicAvatarFamily(identity) === family) return identity;
  }
  return `look-${family}-0`;
}

export function organicPreviewIdentities(): string[] {
  return ORGANIC_AVATAR_LOOKS.map((family: number): string => organicAvatarSampleIdentity(family));
}

export function botAvatarImageUrl(value: string, apiBase: string): string {
  if (DATA_IMAGE.test(value)) return value;
  const base = apiBase.replace(/\/+$/, '');
  if (value.startsWith(`${base}/api/v1/bot-avatars/`)) return value;
  if (!AVATAR_FILE.test(value)) return '';
  return `${base}${value}`;
}

export function botLookState(value: string): BotLookState {
  const photo = DATA_IMAGE.test(value) || AVATAR_FILE.test(value);
  const dressed = parseWardrobe(value);
  const marker = value.indexOf('::shape_');
  const rawColor = dressed?.color ?? (marker >= 0 ? value.slice(0, marker) : value);
  const suffix = marker >= 0 ? value.slice(marker + 8) : '';
  const parsedShape = !photo && marker >= 0 && /^\d+$/.test(suffix) ? Number(suffix) : null;
  const shapeIndex = parsedShape === null ? null : parsedShape % 8;
  const color = HEX_COLOR.test(rawColor) ? resolveAvatarColor(rawColor) : DEFAULT_BOT_AVATAR_COLOR;
  return {
    photo: photo, shapeIndex: shapeIndex, color: color,
    defaultLook: !photo && shapeIndex === null,
  };
}

export function botLookWithShape(color: string, shapeIndex: number): string {
  return `${color}::shape_${shapeIndex}`;
}

export function parseWardrobe(value: string): ParsedWardrobe | undefined {
  if (!value.startsWith('#') || !value.includes('::wear_')) return undefined;
  const parts = value.split('::wear_');
  if (parts.length !== 2 || !HEX_COLOR.test(parts[0])) return undefined;
  const wardrobe = parts[1].split('.');
  if (wardrobe.length !== 3) return undefined;
  const prop = AVATAR_PROPS.find((item: string): boolean => item === wardrobe[0]);
  const hat = AVATAR_HATS.find((item: string): boolean => item === wardrobe[1]);
  const outfit = BIRD_OUTFITS.find((item: string): boolean => item === wardrobe[2]);
  if (!prop || !hat || !outfit) return undefined;
  return { color: parts[0], wardrobe: { prop: prop, hat: hat, outfit: outfit } };
}

export function wardrobeValue(color: string, wardrobe: AvatarWardrobeValue): string {
  return `${color}::wear_${wardrobe.prop}.${wardrobe.hat}.${wardrobe.outfit}`;
}

export function botLookWithColor(value: string, color: string): string {
  const dressed = parseWardrobe(value);
  if (dressed) return wardrobeValue(color, dressed.wardrobe);
  const shape = botLookState(value).shapeIndex;
  return shape === null ? color : botLookWithShape(color, shape);
}

function wardrobeFor(identity: string, value: string): AvatarWardrobeValue {
  const saved = parseWardrobe(value);
  if (saved) return saved.wardrobe;
  return {
    prop: 'none', hat: 'none',
    outfit: BIRD_OUTFITS[shippedHash(identity) % BIRD_OUTFITS.length],
  };
}

export function wardrobeChoices(set: string, value: string, identity: string): WardrobeChoiceGroup[] {
  const base = parseWardrobe(value)?.color ?? value;
  if (!HEX_COLOR.test(base)) return [];
  const current = wardrobeFor(identity, value);
  const color = resolveAvatarColor(base);
  const groups: WardrobeChoiceGroup[] = [];
  const make = (key: string, items: string[]): WardrobeChoiceGroup => {
    const choices: WardrobeChoice[] = items.map((item: string): WardrobeChoice => {
      const next: AvatarWardrobeValue = { prop: current.prop, hat: current.hat, outfit: current.outfit };
      if (key === 'prop') next.prop = item;
      if (key === 'hat') next.hat = item;
      if (key === 'outfit') next.outfit = item;
      const selected = key === 'prop' ? current.prop === item
        : key === 'hat' ? current.hat === item : current.outfit === item;
      return { item: item, value: wardrobeValue(color, next), selected: selected };
    });
    return { key: key, items: choices };
  };
  if (set === 'birds') {
    groups.push(make('outfit', BIRD_OUTFITS));
  } else if (set === 'graphic' || set === 'matte') {
    groups.push(make('hat', AVATAR_HATS));
    groups.push(make('prop', ['none', ...AVATAR_PROPS.filter((item: string): boolean => item !== 'none')]));
  }
  return groups;
}

function pickLeastUsedString(options: string[], used: string[], random: () => number, avoid: string[]): string {
  let fewest = Number.MAX_SAFE_INTEGER;
  for (const option of options) {
    const count = used.filter((value: string): boolean => value === option).length;
    fewest = Math.min(fewest, count);
  }
  const least = options.filter((option: string): boolean =>
    used.filter((value: string): boolean => value === option).length === fewest);
  const preferred = least.filter((option: string): boolean => !avoid.includes(option));
  const candidates = preferred.length > 0 ? preferred : least;
  return candidates[Math.floor(random() * candidates.length)] ?? options[0];
}

function pickLeastUsedNumber(options: number[], used: number[], random: () => number): number {
  let fewest = Number.MAX_SAFE_INTEGER;
  for (const option of options) {
    const count = used.filter((value: number): boolean => value === option).length;
    fewest = Math.min(fewest, count);
  }
  const least = options.filter((option: number): boolean =>
    used.filter((value: number): boolean => value === option).length === fewest);
  return least[Math.floor(random() * least.length)] ?? options[0];
}

export function newBotLook(existing: ExistingBotLook[], random: () => number, reservedId: string): NewBotLook {
  const usedLooks: number[] = [];
  const usedColors: string[] = [];
  const colorsByLook: Record<string, string[]> = {};
  for (const bot of existing) {
    const state = botLookState(bot.color ?? DEFAULT_BOT_AVATAR_COLOR);
    const organic = (!bot.avatarSet || bot.avatarSet === 'organic') && state.defaultLook && !state.photo;
    if (bot.id && organic) {
      const family = organicAvatarFamily(bot.id);
      const look = family === 8 ? 2 : family;
      usedLooks.push(look);
      const key = String(look);
      if (!colorsByLook[key]) colorsByLook[key] = [];
      colorsByLook[key].push(state.color.toUpperCase());
    }
    if (!state.photo) usedColors.push(state.color.toUpperCase());
  }
  const look = pickLeastUsedNumber(ORGANIC_AVATAR_LOOKS, usedLooks, random);
  const chosenLook = organicAvatarSampleIdentity(look);
  const color = pickLeastUsedString(BOT_COLORS, usedColors, random, colorsByLook[String(look)] ?? []);
  return { id: reservedId, color: color, identity: chosenLook };
}

export function reseedBotLook(current: NewBotLook, existing: ExistingBotLook[], random: () => number): NewBotLook {
  const next = newBotLook(existing, random, current.id);
  return next;
}

export function newBotLookInput(avatarSet: string, look: NewBotLook): NewBotLookInput {
  if (avatarSet !== 'organic') {
    return { color: parseWardrobe(look.color) ? look.color : botLookState(look.color).color, id: look.id };
  }
  if (botLookState(look.color).shapeIndex !== null) return { color: look.color };
  return { color: look.color, avatarFamily: organicAvatarFamily(look.identity) };
}
