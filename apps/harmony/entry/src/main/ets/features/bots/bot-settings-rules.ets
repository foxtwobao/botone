// Form and list rules for bot settings. Every write keeps the server's optimistic-concurrency
// baseline and omits untouched fields; immediate toggles use the same bots/update procedure.
import type {
  BotAccessMemberView,
  BotDetailsView,
  MemoryDocumentView,
  ScratchpadItemView,
} from '../../contract/decode-bots';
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
  modelProvider: string | null;
  modelId: string | null;
  modelCredentialId: string | null;
  thinkingLevel: string | null;
}

export interface BotDraftUpdate {
  botId: string;
  description?: string;
  instructions?: string;
  expectedInstructions?: string;
  color?: string;
  avatarSet?: string;
  autoSpeak?: boolean;
  modelProvider?: string | null;
  modelId?: string | null;
  modelCredentialId?: string | null;
  thinkingLevel?: string | null;
}

export interface BotAccessMemberInput {
  userId: string;
  role: string;
}

export function botSettingsDraft(bot: BotDetailsView): BotSettingsDraft {
  return {
    description: bot.description, instructions: bot.instructions, color: bot.color,
    avatarSet: resolveAvatarSet(bot.avatarSet), autoSpeak: bot.autoSpeak,
    modelProvider: bot.modelProvider ?? null, modelId: bot.modelId ?? null,
    modelCredentialId: bot.modelCredentialId ?? null, thinkingLevel: bot.thinkingLevel ?? null,
  };
}

function modelChanged(bot: BotDetailsView, draft: BotSettingsDraft): boolean {
  return draft.modelProvider !== (bot.modelProvider ?? null)
    || draft.modelId !== (bot.modelId ?? null)
    || draft.modelCredentialId !== (bot.modelCredentialId ?? null);
}

function thinkingChanged(bot: BotDetailsView, draft: BotSettingsDraft): boolean {
  return draft.thinkingLevel !== (bot.thinkingLevel ?? null);
}

export function botSettingsDirty(bot: BotDetailsView, draft: BotSettingsDraft): boolean {
  return draft.description.trim() !== bot.description.trim()
    || draft.instructions !== bot.instructions
    || draft.color !== bot.color
    || resolveAvatarSet(draft.avatarSet) !== resolveAvatarSet(bot.avatarSet)
    || draft.autoSpeak !== bot.autoSpeak || modelChanged(bot, draft) || thinkingChanged(bot, draft);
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
  if (modelChanged(bot, draft)) {
    update.modelProvider = draft.modelProvider;
    update.modelId = draft.modelId;
    update.modelCredentialId = draft.modelCredentialId;
  }
  if (modelChanged(bot, draft) || thinkingChanged(bot, draft)) update.thinkingLevel = draft.thinkingLevel;
  return update;
}

export function copyBotSettingsDraft(draft: BotSettingsDraft): BotSettingsDraft {
  return {
    description: draft.description, instructions: draft.instructions, color: draft.color,
    avatarSet: draft.avatarSet, autoSpeak: draft.autoSpeak, modelProvider: draft.modelProvider,
    modelId: draft.modelId, modelCredentialId: draft.modelCredentialId, thinkingLevel: draft.thinkingLevel,
  };
}

export function withBotAppearance(draft: BotSettingsDraft, color: string, avatarSet: string): BotSettingsDraft {
  const next = copyBotSettingsDraft(draft);
  next.color = color;
  next.avatarSet = avatarSet;
  return next;
}

export function withBotThinking(draft: BotSettingsDraft, level: string | null): BotSettingsDraft {
  const next = copyBotSettingsDraft(draft);
  next.thinkingLevel = level;
  return next;
}

export function applyModelToDraft(draft: BotSettingsDraft, provider: string | null, modelId: string | null,
  credentialId: string | null): BotSettingsDraft {
  const next = copyBotSettingsDraft(draft);
  next.modelProvider = provider;
  next.modelId = modelId;
  next.modelCredentialId = credentialId;
  next.thinkingLevel = null;
  return next;
}

function nullableValue(key: string, value: string | null): Object {
  if (value !== null) return value;
  const values: Record<string, Object> = JSON.parse(`{"${key}":null}`) as Record<string, Object>;
  return values[key];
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
  if (update.modelProvider !== undefined) body['modelProvider'] = nullableValue('modelProvider', update.modelProvider);
  if (update.modelId !== undefined) body['modelId'] = nullableValue('modelId', update.modelId);
  if (update.modelCredentialId !== undefined) {
    body['modelCredentialId'] = nullableValue('modelCredentialId', update.modelCredentialId);
  }
  if (update.thinkingLevel !== undefined) body['thinkingLevel'] = nullableValue('thinkingLevel', update.thinkingLevel);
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

/** Member memory keeps its empty index so the first private note can be written. */
export function visibleMemoryDocuments(documents: MemoryDocumentView[], member: boolean): MemoryDocumentView[] {
  return member ? documents : documents.filter((document: MemoryDocumentView): boolean =>
    !isEmptyBotMemory(document.path, document.content));
}

export function memoryConflictStatus(refreshOk: boolean, latest: MemoryDocumentView | undefined): string {
  if (!refreshOk) return 'failed';
  return latest === undefined ? 'gone' : 'changed';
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

/** Ordered like the profile menu; sharing is visible only for an owner's reviewable server. */
export function botProfileActionIds(canManageAccess: boolean, canClear: boolean,
  shareable: boolean = false): string[] {
  const actions: string[] = ['duplicate', 'export'];
  if (shareable) actions.push('share-template');
  if (canManageAccess) actions.push('archive');
  if (canClear) actions.push('clear');
  if (canManageAccess) actions.push('delete');
  return actions;
}
