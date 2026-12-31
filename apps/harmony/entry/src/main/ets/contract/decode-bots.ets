// Bot-management wire decoders. Device code never trusts a fixture or server shape blindly:
// required fields fail their row and optional fields take the contract's defaults.
import { asRecord, decodeBot, decodeRows, readBoolean, readNumber, readOptionalText, readString } from './decode';
import type { BotView } from './decode';

export interface InstructionVersionView {
  id: string;
  instructions: string;
  reason: string;
  createdAt: string;
}

export interface BotDetailsView extends BotView {
  spaceId: string;
  ownerId: string;
  description: string;
  instructions: string;
  instructionHistory: InstructionVersionView[];
  avatarSet: string;
  notifyOnFinish: boolean;
  computerMode: string;
  voiceId: string | null;
  meetingVoiceAvailable: boolean;
  speakInInternalMeetings: boolean;
  speakInExternalMeetings: boolean;
  crossSpaceCommunication: boolean;
  dailyCheckIns: boolean;
  fleetManagement: boolean;
  replyMode: string;
  conversationMode: string;
  access: string;
  canChangeConversationMode: boolean;
  canEdit: boolean;
  canManageAccess: boolean;
}

export interface BotAccessPersonView {
  userId: string;
  name: string;
  email: string;
}

export interface BotAccessMemberView extends BotAccessPersonView {
  role: string;
}

export interface OrganizationSharingView {
  spaceName: string;
  people: BotAccessPersonView[];
}

export interface BotAccessView {
  access: string;
  spaceRole: string;
  members: BotAccessMemberView[];
  spaceMembers: BotAccessPersonView[];
  organizationSharing: OrganizationSharingView | null;
  canRestrictReason: string;
  updatedAt: string;
}

export interface BotEmailAddressView {
  domain: string;
  address: string | null;
  allowedRecipients: string[] | null;
}

export interface ScratchpadItemView {
  id: string;
  title: string;
  status: string;
  notes: string;
}

export interface MemoryDocumentView {
  id: string;
  scope: string;
  botId: string | null;
  path: string;
  content: string;
  revision: number;
  updatedAt: string;
}

export interface MemorySuggestionView {
  id: string;
  content: string;
  mine: boolean;
  createdAt: string;
}

export interface MemorySuggestionListView {
  canReview: boolean;
  suggestions: MemorySuggestionView[];
}

export interface SpacePolicyView {
  provider: string;
  modelId: string;
  canEdit: boolean;
  membersCreateBots: boolean;
}

export interface ChatExportView {
  fileName: string;
  markdown: string;
}

export interface RemovedGroupView {
  id: string;
  name: string;
}

function optionalBoolean(record: Record<string, Object>, key: string, fallback: boolean): boolean | undefined {
  const value = record[key];
  if (value === undefined) return fallback;
  return typeof value === 'boolean' ? value as boolean : undefined;
}

function optionalString(record: Record<string, Object>, key: string, fallback: string): string | undefined {
  const value = record[key];
  if (value === undefined) return fallback;
  return typeof value === 'string' ? value as string : undefined;
}

function strings(value: Object | undefined): string[] | null {
  if (value === undefined) return null;
  if (!Array.isArray(value)) return null;
  const result: string[] = [];
  for (const item of value as Object[]) {
    if (typeof item !== 'string') return null;
    result.push(item as string);
  }
  return result;
}

function instructionVersion(value: Object | null): InstructionVersionView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const id = readString(record, 'id');
  const instructions = readString(record, 'instructions');
  const reason = readString(record, 'reason');
  const createdAt = readString(record, 'createdAt');
  if (!id || instructions === null || reason === null || createdAt === null) return null;
  return { id: id, instructions: instructions, reason: reason, createdAt: createdAt };
}

function instructionHistory(record: Record<string, Object>): InstructionVersionView[] | null {
  const raw = record['instructionHistory'];
  if (raw === undefined) return [];
  if (!Array.isArray(raw)) return null;
  const result: InstructionVersionView[] = [];
  for (const item of raw as Object[]) {
    const version = instructionVersion(item);
    if (version !== null) result.push(version);
  }
  return result;
}

export function decodeBotDetails(json: Object | null): BotDetailsView | null {
  const base = decodeBot(json);
  const record = asRecord(json);
  if (base === null || record === null) return null;
  const spaceId = readString(record, 'spaceId');
  const description = optionalString(record, 'description', '');
  const instructions = optionalString(record, 'instructions', '');
  const avatarSet = optionalString(record, 'avatarSet', 'organic');
  const notifyOnFinish = optionalBoolean(record, 'notifyOnFinish', true);
  const computerMode = optionalString(record, 'computerMode', 'team');
  const meetingVoiceAvailable = optionalBoolean(record, 'meetingVoiceAvailable', false);
  const internal = optionalBoolean(record, 'speakInInternalMeetings', false);
  const external = optionalBoolean(record, 'speakInExternalMeetings', false);
  const crossSpace = optionalBoolean(record, 'crossSpaceCommunication', true);
  const daily = optionalBoolean(record, 'dailyCheckIns', true);
  const fleet = optionalBoolean(record, 'fleetManagement', true);
  const replyMode = optionalString(record, 'replyMode', 'chat');
  const conversationMode = optionalString(record, 'conversationMode', 'shared');
  const access = optionalString(record, 'access', 'space');
  const canChange = optionalBoolean(record, 'canChangeConversationMode', false);
  const canEdit = optionalBoolean(record, 'canEdit', true);
  const canManage = optionalBoolean(record, 'canManageAccess', true);
  const voiceId = readOptionalText(record, 'voiceId');
  const ownerId = readOptionalText(record, 'ownerId');
  const history = instructionHistory(record);
  if (!spaceId || description === undefined || instructions === undefined || avatarSet === undefined
    || notifyOnFinish === undefined || computerMode === undefined || meetingVoiceAvailable === undefined
    || internal === undefined || external === undefined || crossSpace === undefined || daily === undefined
    || fleet === undefined || replyMode === undefined || conversationMode === undefined || access === undefined
    || canChange === undefined || canEdit === undefined || canManage === undefined || voiceId === undefined
    || ownerId === undefined || history === null) return null;
  return {
    id: base.id, name: base.name, color: base.color, pinned: base.pinned, unread: base.unread,
    preview: base.preview, status: base.status, updatedAt: base.updatedAt,
    snoozedUntil: base.snoozedUntil, autoSpeak: base.autoSpeak,
    sectionId: base.sectionId ?? null, threadId: base.threadId ?? null,
    modelProvider: base.modelProvider, modelId: base.modelId,
    modelCredentialId: base.modelCredentialId, thinkingLevel: base.thinkingLevel,
    spaceId: spaceId, ownerId: ownerId ?? '', description: description, instructions: instructions,
    instructionHistory: history, avatarSet: avatarSet, notifyOnFinish: notifyOnFinish,
    computerMode: computerMode, voiceId: voiceId, meetingVoiceAvailable: meetingVoiceAvailable,
    speakInInternalMeetings: internal, speakInExternalMeetings: external,
    crossSpaceCommunication: crossSpace, dailyCheckIns: daily, fleetManagement: fleet,
    replyMode: replyMode, conversationMode: conversationMode, access: access,
    canChangeConversationMode: canChange, canEdit: canEdit, canManageAccess: canManage,
  };
}

function accessPerson(value: Object | null): BotAccessPersonView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const userId = readString(record, 'userId');
  const name = readString(record, 'name');
  const email = readString(record, 'email');
  if (!userId || name === null || email === null) return null;
  return { userId: userId, name: name, email: email };
}

function accessMember(value: Object | null): BotAccessMemberView | null {
  const person = accessPerson(value);
  const record = asRecord(value);
  if (person === null || record === null) return null;
  const role = readString(record, 'role');
  if (role !== 'user' && role !== 'editor') return null;
  return { userId: person.userId, name: person.name, email: person.email, role: role };
}

function accessPeople(value: Object | undefined): BotAccessPersonView[] | null {
  if (!Array.isArray(value)) return null;
  const result: BotAccessPersonView[] = [];
  for (const item of value as Object[]) {
    const person = accessPerson(item);
    if (person !== null) result.push(person);
  }
  return result;
}

export function decodeBotAccess(json: Object | null): BotAccessView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const access = readString(record, 'access');
  const spaceRole = readString(record, 'spaceRole');
  const canRestrictReason = readOptionalText(record, 'canRestrictReason');
  const updatedAt = readString(record, 'updatedAt');
  const spaceMembers = accessPeople(record['spaceMembers']);
  if ((access !== 'space' && access !== 'selected') || (spaceRole !== 'user' && spaceRole !== 'editor')
    || canRestrictReason === undefined || updatedAt === null || spaceMembers === null
    || !Array.isArray(record['members'])) return null;
  const members: BotAccessMemberView[] = [];
  for (const item of record['members'] as Object[]) {
    const member = accessMember(item);
    if (member !== null) members.push(member);
  }
  let sharing: OrganizationSharingView | null = null;
  if (record['organizationSharing'] !== undefined && record['organizationSharing'] !== null) {
    const raw = asRecord(record['organizationSharing']);
    const spaceName = raw === null ? null : readString(raw, 'spaceName');
    const people = raw === null ? null : accessPeople(raw['people']);
    if (spaceName === null || people === null) return null;
    sharing = { spaceName: spaceName, people: people };
  }
  return {
    access: access, spaceRole: spaceRole, members: members, spaceMembers: spaceMembers,
    organizationSharing: sharing, canRestrictReason: canRestrictReason ?? '', updatedAt: updatedAt,
  };
}

export function decodeBotEmailAddress(json: Object | null): BotEmailAddressView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const domain = readString(record, 'domain');
  const address = readOptionalText(record, 'address');
  if (domain === null || address === undefined) return null;
  let recipients: string[] | null = null;
  if (record['allowedRecipients'] !== undefined) recipients = strings(record['allowedRecipients']);
  if (recipients === null && record['allowedRecipients'] !== undefined) return null;
  return { domain: domain, address: address, allowedRecipients: recipients };
}

function scratchpadItem(value: Object | null): ScratchpadItemView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const id = readString(record, 'id');
  const title = readString(record, 'title');
  const status = readString(record, 'status');
  const notes = optionalString(record, 'notes', '');
  if (!id || title === null || (status !== 'open' && status !== 'parked' && status !== 'done')
    || notes === undefined) return null;
  return { id: id, title: title, status: status, notes: notes };
}

export function decodeScratchpadItem(json: Object | null): ScratchpadItemView | null {
  return scratchpadItem(json);
}

export function decodeScratchpadList(json: Object | null): ScratchpadItemView[] | null {
  return decodeRows(json, scratchpadItem);
}

function memoryDocument(value: Object | null): MemoryDocumentView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const id = readString(record, 'id');
  const scope = readString(record, 'scope');
  const botId = readOptionalText(record, 'botId');
  const path = readString(record, 'path');
  const content = readString(record, 'content');
  const revision = readNumber(record, 'revision');
  const updatedAt = readString(record, 'updatedAt');
  if (!id || (scope !== 'bot' && scope !== 'user' && scope !== 'member') || botId === undefined
    || path === null || content === null || revision === null || !Number.isInteger(revision)
    || updatedAt === null) return null;
  return {
    id: id, scope: scope, botId: botId, path: path, content: content,
    revision: revision, updatedAt: updatedAt,
  };
}

export function decodeMemoryDocument(json: Object | null): MemoryDocumentView | null {
  return memoryDocument(json);
}

export function decodeMemoryList(json: Object | null): MemoryDocumentView[] | null {
  return decodeRows(json, memoryDocument);
}

function memorySuggestion(value: Object | null): MemorySuggestionView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const id = readString(record, 'id');
  const content = readString(record, 'content');
  const mine = readBoolean(record, 'mine');
  const createdAt = readString(record, 'createdAt');
  if (!id || content === null || mine === null || createdAt === null) return null;
  return { id: id, content: content, mine: mine, createdAt: createdAt };
}

export function decodeMemorySuggestions(json: Object | null): MemorySuggestionListView | null {
  const record = asRecord(json);
  if (record === null || !Array.isArray(record['suggestions'])) return null;
  const canReview = readBoolean(record, 'canReview');
  if (canReview === null) return null;
  const suggestions: MemorySuggestionView[] = [];
  for (const item of record['suggestions'] as Object[]) {
    const suggestion = memorySuggestion(item);
    if (suggestion !== null) suggestions.push(suggestion);
  }
  return { canReview: canReview, suggestions: suggestions };
}

export function decodeSpacePolicy(json: Object | null): SpacePolicyView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const canEdit = optionalBoolean(record, 'canEdit', true);
  const membersCreateBots = optionalBoolean(record, 'membersCreateBots', true);
  if (canEdit === undefined || membersCreateBots === undefined) return null;
  let provider = '';
  let modelId = '';
  if (record['model'] !== undefined && record['model'] !== null) {
    const model = asRecord(record['model']);
    const nextProvider = model === null ? null : readString(model, 'provider');
    const nextModel = model === null ? null : readString(model, 'modelId');
    if (!nextProvider || !nextModel) return null;
    provider = nextProvider;
    modelId = nextModel;
  }
  return { provider: provider, modelId: modelId, canEdit: canEdit, membersCreateBots: membersCreateBots };
}

export function decodeChatExport(json: Object | null): ChatExportView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const fileName = readString(record, 'fileName');
  const markdown = readString(record, 'markdown');
  if (!fileName || markdown === null) return null;
  return { fileName: fileName, markdown: markdown };
}

function removedGroup(value: Object | null): RemovedGroupView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const id = readString(record, 'id');
  const name = readString(record, 'name');
  return !id || name === null ? null : { id: id, name: name };
}

export function decodeRemovedGroups(json: Object | null): RemovedGroupView[] | null {
  const groups = decodeRows(json, removedGroup);
  // A partly decoded preview would silently omit a group from a permanent deletion warning.
  return groups !== null && groups.length === (json as Object[]).length ? groups : null;
}

export function decodeRemovedGroupIds(json: Object | null): string[] | null {
  const result = asRecord(json);
  if (result === null || result['ok'] !== true) return null;
  return result['removedGroupIds'] === undefined ? [] : strings(result['removedGroupIds']);
}

export function decodeClaimedAddress(json: Object | null): string | null {
  const record = asRecord(json);
  return record === null ? null : readString(record, 'address');
}

export function decodeEmailRecipients(json: Object | null): string[] | null {
  return json === null ? null : strings(json);
}
