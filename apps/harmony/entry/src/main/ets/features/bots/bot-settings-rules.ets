// Form and list rules for bot settings. Every write keeps the server's optimistic-concurrency
// baseline and omits untouched fields; immediate toggles use the same bots/update procedure.
import type { BotAccessMemberView, BotDetailsView, ScratchpadItemView } from '../../contract/decode-bots';
import { resolveAvatarSet } from './bot-look-rules';

export const BOT_NAME_MAX_LENGTH = 80;
export const BOT_DESCRIPTION_MAX_LENGTH = 4000;
export const BOT_INSTRUCTIONS_MAX_LENGTH = 20000;
export const MEMORY_SUGGESTION_MAX_LENGTH = 1000;
export const OPEN_WORK_PREVIEW_COUNT = 5;
export const MEMORY_INDEX_PATH = 'MEMORY.md';

export interface BotSettingsDraft {
  description: string;
  instructions: string;
  color: string;
  avatarSet: string;
  autoSpeak: boolean;
}

export interface BotDraftUpdate {
  botId: string;
  description?: string;
  instructions?: string;
  expectedInstructions?: string;
  color?: string;
  avatarSet?: string;
  autoSpeak?: boolean;
}

export interface BotAccessMemberInput {
  userId: string;
  role: string;
}

export function botSettingsDraft(bot: BotDetailsView): BotSettingsDraft {
  return {
    description: bot.description, instructions: bot.instructions, color: bot.color,
    avatarSet: resolveAvatarSet(bot.avatarSet), autoSpeak: bot.autoSpeak,
  };
}

export function botSettingsDirty(bot: BotDetailsView, draft: BotSettingsDraft): boolean {
  return draft.description.trim() !== bot.description.trim()
    || draft.instructions !== bot.instructions
    || draft.color !== bot.color
    || resolveAvatarSet(draft.avatarSet) !== resolveAvatarSet(bot.avatarSet)
    || draft.autoSpeak !== bot.autoSpeak;
}

export function botSettingsUpdate(bot: BotDetailsView, draft: BotSettingsDraft): BotDraftUpdate {
  const update: BotDraftUpdate = { botId: bot.id };
  if (draft.description.trim() !== bot.description.trim()) update.description = draft.description.trim();
  if (draft.instructions !== bot.instructions) {
    update.instructions = draft.instructions;
    update.expectedInstructions = bot.instructions;
  }
  if (draft.color !== bot.color) update.color = draft.color;
  if (resolveAvatarSet(draft.avatarSet) !== resolveAvatarSet(bot.avatarSet)) {
    update.avatarSet = resolveAvatarSet(draft.avatarSet);
  }
  if (draft.autoSpeak !== bot.autoSpeak) update.autoSpeak = draft.autoSpeak;
  return update;
}

export function draftUpdateBody(update: BotDraftUpdate): Record<string, Object> {
  const body: Record<string, Object> = {};
  body['botId'] = update.botId;
  if (update.description !== undefined) body['description'] = update.description;
  if (update.instructions !== undefined) body['instructions'] = update.instructions;
  if (update.expectedInstructions !== undefined) body['expectedInstructions'] = update.expectedInstructions;
  if (update.color !== undefined) body['color'] = update.color;
  if (update.avatarSet !== undefined) body['avatarSet'] = update.avatarSet;
  if (update.autoSpeak !== undefined) body['autoSpeak'] = update.autoSpeak;
  return body;
}

export function shownOpenWork(items: ScratchpadItemView[], all: boolean): ScratchpadItemView[] {
  const open = items.filter((item: ScratchpadItemView): boolean => item.status !== 'parked');
  return all ? [...open, ...items.filter((item: ScratchpadItemView): boolean => item.status === 'parked')]
    : open.slice(0, OPEN_WORK_PREVIEW_COUNT);
}

export function initialBotMemory(name: string): string {
  return `# ${name}\n\n`;
}

export function isEmptyBotMemory(path: string, content: string): boolean {
  if (!content.trim()) return true;
  if (path !== MEMORY_INDEX_PATH) return false;
  const heading = content.split('\n')[0] ?? '';
  return heading.startsWith('# ') && content === initialBotMemory(heading.slice(2));
}

export function isDeletableMemoryDocument(path: string): boolean {
  return path !== MEMORY_INDEX_PATH;
}

export function accessMemberInputs(members: BotAccessMemberView[]): BotAccessMemberInput[] {
  const seen = new Set<string>();
  const result: BotAccessMemberInput[] = [];
  for (const member of members) {
    if (seen.has(member.userId)) continue;
    seen.add(member.userId);
    result.push({ userId: member.userId, role: member.role });
  }
  return result;
}

export function changeAccessMember(members: BotAccessMemberView[], userId: string,
  role: string): BotAccessMemberInput[] {
  const current = accessMemberInputs(members);
  if (role === 'remove') return current.filter((member: BotAccessMemberInput): boolean => member.userId !== userId);
  return current.map((member: BotAccessMemberInput): BotAccessMemberInput => member.userId === userId
    ? { userId: member.userId, role: role } : member);
}

export function addAccessMember(members: BotAccessMemberView[], userId: string): BotAccessMemberInput[] {
  const current = accessMemberInputs(members);
  if (current.some((member: BotAccessMemberInput): boolean => member.userId === userId)) return current;
  return [...current, { userId: userId, role: 'user' }];
}

/** Ordered like the profile menu. B06b inserts share-template after export when its page exists. */
export function botProfileActionIds(canManageAccess: boolean, canClear: boolean): string[] {
  const actions: string[] = ['duplicate', 'export'];
  if (canManageAccess) actions.push('archive');
  if (canClear) actions.push('clear');
  if (canManageAccess) actions.push('delete');
  return actions;
}
