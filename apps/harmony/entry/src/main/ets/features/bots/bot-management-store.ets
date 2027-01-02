// Space-pinned bot management reads and writes. Pages render @Trace state; every mutation replaces
// the affected value and invalidates the shared roster/chat reads, including when it settles off-screen.
import { forgetRemovedBot, forgetSavedThread } from '../inbox/saved-chats';
import { currentSessionGeneration } from '../../net/session';
import { decodeBotList, decodeMe } from '../../contract/decode';
import type { BotView } from '../../contract/decode';
import {
  decodeBotAccess,
  decodeBotDetails,
  decodeBotEmailAddress,
  decodeChatExport,
  decodeClaimedAddress,
  decodeEmailRecipients,
  decodeMemoryDocument,
  decodeMemoryList,
  decodeMemorySuggestions,
  decodeRemovedGroupIds,
  decodeRemovedGroups,
  decodeScratchpadItem,
  decodeScratchpadList,
  decodeSpacePolicy,
} from '../../contract/decode-bots';
import type {
  BotAccessView,
  BotDetailsView,
  BotEmailAddressView,
  ChatExportView,
  MemoryDocumentView,
  MemorySuggestionView,
  RemovedGroupView,
  ScratchpadItemView,
  SpacePolicyView,
} from '../../contract/decode-bots';
import { RpcError, errorText } from '../../net/errors';
import { queryCache } from '../../query/query-cache';
import { t } from '../../i18n/i18n';
import { integrationSender } from '../integrations/catalog/integration-transport';
import type { IntegrationSend } from '../integrations/catalog/integration-transport';
import { allowFocusPrompt, scheduleFocusPrompt } from '../../thread/focus-prompt';
import { beginBotDeletion, isBotDeletionPending } from '../../stores/bot-deletion-registry';
import { COMPUTER_LIFECYCLE_TIMEOUT_MS, computerModeBody } from '../computers/computer-rules';

export interface FirstBotGate {
  bots: BotView[];
  firstBot: boolean;
  needsModel: boolean;
  modelSpaceId: string;
  botsLocked: boolean;
  avatarSet: string;
}

export interface MemorySaveResult {
  kind: string;
  document?: MemoryDocumentView;
}

export interface MemoryLoadResult {
  ok: boolean;
}

function failure(error: Object, fallback: string): string {
  return errorText(error instanceof RpcError ? error as RpcError : null, fallback);
}

function invalidateBotReads(): void {
  queryCache.invalidate('bots/get');
  queryCache.invalidate('bots/list');
  queryCache.invalidate('spaces/list');
}

@ObservedV2
export class BotManagementStore {
  @Trace bot: BotDetailsView | null = null;
  @Trace loading: boolean = false;
  @Trace loaded: boolean = false;
  @Trace error: string = '';
  @Trace actionError: string = '';
  @Trace pending: string = '';
  @Trace activeRoutines: number = 0;
  @Trace routinesLoaded: boolean = false;
  @Trace email: BotEmailAddressView | null = null;
  @Trace emailLoaded: boolean = false;
  @Trace policy: SpacePolicyView | null = null;
  @Trace access: BotAccessView | null = null;
  @Trace accessLoaded: boolean = false;
  @Trace work: ScratchpadItemView[] = [];
  @Trace memories: MemoryDocumentView[] = [];
  @Trace memberMemories: MemoryDocumentView[] = [];
  @Trace suggestions: MemorySuggestionView[] = [];
  @Trace canReviewSuggestions: boolean = false;
  private send: IntegrationSend;
  readonly spaceId: string;
  private generation: number = 0;
  private mutationVersion: number = 0;
  private contextGeneration: number = 0;

  constructor(spaceId: string) {
    this.spaceId = spaceId;
    this.send = integrationSender(spaceId);
  }

  async loadBot(botId: string): Promise<boolean> {
    if (!botId) return false;
    const generation = ++this.generation;
    const mutation = this.mutationVersion;
    this.loading = true;
    this.error = '';
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    try {
      const bot = decodeBotDetails(await this.send('bots/get', body));
      if (bot === null) throw new RpcError('Unexpected response from the server');
      if (generation !== this.generation || mutation !== this.mutationVersion) return false;
      this.bot = bot;
      this.loaded = true;
      return true;
    } catch (err) {
      if (generation === this.generation && mutation === this.mutationVersion) {
        this.error = failure(err as Object, t('Could not load bot'));
      }
      return false;
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  async loadProfile(botId: string): Promise<void> {
    await Promise.all([this.loadBot(botId), this.loadRoutines(botId), this.loadEmail(botId), this.loadPolicy()]);
  }

  async loadSettings(botId: string, privateChats: boolean): Promise<void> {
    await Promise.all([
      this.loadBot(botId), this.loadPolicy(), this.loadWork(botId), this.loadSuggestions(botId),
      this.loadMemories(botId, privateChats), this.loadAccess(botId),
    ]);
  }

  async loadRoutines(botId: string): Promise<void> {
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    try {
      const value = await this.send('routines/list', body);
      if (!Array.isArray(value)) throw new RpcError('Unexpected response from the server');
      let count = 0;
      for (const item of value as Object[]) {
        if (typeof item === 'object' && (item as Record<string, Object>)['active'] === true) count += 1;
      }
      this.activeRoutines = count;
      this.routinesLoaded = true;
    } catch (err) {
      this.activeRoutines = 0;
      this.routinesLoaded = false;
    }
  }

  async loadEmail(botId: string): Promise<void> {
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    try {
      this.email = decodeBotEmailAddress(await this.send('bots/emailAddress', body));
    } catch (err) {
      this.email = null;
    } finally {
      this.emailLoaded = true;
    }
  }

  async loadPolicy(): Promise<void> {
    try {
      this.policy = decodeSpacePolicy(await this.send('spacePolicy/get', {}));
    } catch (err) {
      this.policy = null;
    }
  }

  async loadAccess(botId: string): Promise<void> {
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    try {
      this.access = decodeBotAccess(await this.send('bots/getAccess', body));
    } catch (err) {
      this.access = null;
    } finally {
      this.accessLoaded = true;
    }
  }

  async saveBot(botId: string, body: Record<string, Object>, pending: string): Promise<boolean> {
    if (this.pending) return false;
    this.pending = pending;
    this.actionError = '';
    this.mutationVersion += 1;
    body['botId'] = botId;
    try {
      const bot = decodeBotDetails(await this.send('bots/update', body));
      if (bot === null) throw new RpcError('Unexpected response from the server');
      // Reads started while this write was in flight can still carry the pre-save value.
      this.mutationVersion += 1;
      this.bot = bot;
      invalidateBotReads();
      return true;
    } catch (err) {
      this.actionError = failure(err as Object, t('Could not save bot'));
      // A failed write did not change the server; replace any baseline invalidated above.
      this.mutationVersion += 1;
      await this.loadBot(botId);
      return false;
    } finally {
      this.pending = '';
    }
  }

  async setComputer(botId: string, mode: string): Promise<boolean> {
    if (this.pending || (mode !== 'team' && mode !== 'dedicated')) return false;
    this.pending = 'save';
    this.actionError = '';
    this.mutationVersion += 1;
    try {
      await this.send('bots/setComputer', computerModeBody(botId, mode), COMPUTER_LIFECYCLE_TIMEOUT_MS);
      // The procedure returns BotSchema, not the richer settings view; patch the one field it changed.
      if (this.bot !== null && this.bot.id === botId) this.bot.computerMode = mode;
      invalidateBotReads();
      return true;
    } catch (err) {
      this.actionError = failure(err as Object, t('Could not save bot'));
      this.mutationVersion += 1;
      await this.loadBot(botId);
      return false;
    } finally {
      this.pending = '';
    }
  }

  async restoreInstructions(botId: string, versionId: string, expectedInstructions: string): Promise<boolean> {
    if (this.pending) return false;
    this.pending = 'restore';
    this.actionError = '';
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    body['versionId'] = versionId;
    body['expectedInstructions'] = expectedInstructions;
    try {
      const bot = decodeBotDetails(await this.send('bots/restoreInstructions', body));
      if (bot === null) throw new RpcError('Unexpected response from the server');
      this.bot = bot;
      invalidateBotReads();
      return true;
    } catch (err) {
      this.actionError = failure(err as Object, t('Could not save bot'));
      return false;
    } finally {
      this.pending = '';
    }
  }

  async claimEmail(botId: string, name: string): Promise<boolean> {
    if (this.pending) return false;
    this.pending = 'email';
    this.actionError = '';
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    body['name'] = name;
    try {
      const address = decodeClaimedAddress(await this.send('bots/claimEmailAddress', body));
      if (!address) throw new RpcError('Unexpected response from the server');
      const current = this.email;
      if (current !== null) {
        this.email = {
          domain: current.domain, address: address, allowedRecipients: current.allowedRecipients,
        };
      }
      queryCache.invalidate('mail/mailboxes');
      return true;
    } catch (err) {
      this.actionError = failure(err as Object, t("That address isn't available"));
      return false;
    } finally {
      this.pending = '';
    }
  }

  async setEmailRecipient(botId: string, address: string, allow: boolean): Promise<boolean> {
    if (this.pending) return false;
    this.pending = 'recipient';
    this.actionError = '';
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    body['address'] = address;
    body['allow'] = allow;
    try {
      const recipients = decodeEmailRecipients(await this.send('bots/setEmailRecipient', body));
      const current = this.email;
      if (recipients === null || current === null) throw new RpcError('Unexpected response from the server');
      this.email = { domain: current.domain, address: current.address, allowedRecipients: recipients };
      return true;
    } catch (err) {
      this.actionError = failure(err as Object, t('Could not update email recipients'));
      return false;
    } finally {
      this.pending = '';
    }
  }

  async saveAccess(botId: string, body: Record<string, Object>): Promise<boolean> {
    if (this.pending) return false;
    this.pending = 'access';
    this.actionError = '';
    body['botId'] = botId;
    try {
      this.access = decodeBotAccess(await this.send('bots/setAccess', body));
      if (this.access === null) throw new RpcError('Unexpected response from the server');
      invalidateBotReads();
      return true;
    } catch (err) {
      this.actionError = failure(err as Object, t('Could not save bot'));
      await this.loadAccess(botId);
      return false;
    } finally {
      this.pending = '';
    }
  }

  async distributeBot(botId: string, userId: string, expectedUpdatedAt: string): Promise<boolean> {
    if (this.pending) return false;
    this.pending = 'access';
    this.actionError = '';
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    body['userId'] = userId;
    body['expectedUpdatedAt'] = expectedUpdatedAt;
    try {
      this.access = decodeBotAccess(await this.send('bots/distribute', body));
      if (this.access === null) throw new RpcError('Unexpected response from the server');
      return true;
    } catch (err) {
      this.actionError = failure(err as Object, t('Could not save bot'));
      return false;
    } finally {
      this.pending = '';
    }
  }

  async loadWork(botId: string): Promise<void> {
    const generation = ++this.contextGeneration;
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    try {
      const work = decodeScratchpadList(await this.send('scratchpad/list', body));
      if (work === null) throw new RpcError('Unexpected response from the server');
      if (generation === this.contextGeneration) this.work = work;
    } catch (err) {
      if (generation === this.contextGeneration) this.work = [];
    }
  }

  async createWorkItem(botId: string, title: string, conversationMode: string): Promise<boolean> {
    if (this.pending || !title.trim()) return false;
    this.pending = 'work';
    this.actionError = '';
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    body['title'] = title.trim();
    body['conversationMode'] = conversationMode;
    try {
      const item = decodeScratchpadItem(await this.send('scratchpad/create', body));
      if (item === null) throw new RpcError('Unexpected response from the server');
      this.work = [item, ...this.work];
      return true;
    } catch (err) {
      this.actionError = failure(err as Object, t('Could not save bot'));
      return false;
    } finally {
      this.pending = '';
    }
  }

  async setWorkStatus(itemId: string, status: string): Promise<boolean> {
    if (this.pending) return false;
    this.pending = 'work';
    this.actionError = '';
    const body: Record<string, Object> = {};
    body['itemId'] = itemId;
    body['status'] = status;
    try {
      const item = decodeScratchpadItem(await this.send('scratchpad/update', body));
      if (item === null) throw new RpcError('Unexpected response from the server');
      this.work = status === 'done'
        ? this.work.filter((entry: ScratchpadItemView): boolean => entry.id !== itemId)
        : [item, ...this.work.filter((entry: ScratchpadItemView): boolean => entry.id !== itemId)];
      return true;
    } catch (err) {
      this.actionError = failure(err as Object, t('Could not save bot'));
      return false;
    } finally {
      this.pending = '';
    }
  }

  async loadSuggestions(botId: string): Promise<void> {
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    try {
      const value = decodeMemorySuggestions(await this.send('memory/suggestions', body));
      if (value === null) throw new RpcError('Unexpected response from the server');
      this.suggestions = value.suggestions;
      this.canReviewSuggestions = value.canReview;
    } catch (err) {
      this.suggestions = [];
      this.canReviewSuggestions = false;
    }
  }

  async reviewSuggestion(botId: string, suggestionId: string, decision: string, content?: string): Promise<boolean> {
    if (this.pending) return false;
    this.pending = 'suggestion';
    this.actionError = '';
    const body: Record<string, Object> = {};
    body['suggestionId'] = suggestionId;
    body['decision'] = decision;
    if (content !== undefined) body['content'] = content;
    try {
      await this.send('memory/reviewSuggestion', body);
      this.suggestions = this.suggestions.filter((item: MemorySuggestionView): boolean => item.id !== suggestionId);
      if (decision === 'approve') await this.loadMemories(botId, this.memberMemories.length > 0);
      return true;
    } catch (err) {
      this.actionError = failure(err as Object, t('Could not save bot'));
      return false;
    } finally {
      this.pending = '';
    }
  }

  async loadMemories(botId: string, privateChats: boolean): Promise<MemoryLoadResult> {
    const botBody: Record<string, Object> = {};
    botBody['botId'] = botId;
    botBody['scope'] = 'bot';
    const memberBody: Record<string, Object> = {};
    memberBody['botId'] = botId;
    memberBody['scope'] = 'member';
    try {
      const docs = decodeMemoryList(await this.send('memory/list', botBody));
      if (docs === null) throw new RpcError('Unexpected response from the server');
      let memberDocs: MemoryDocumentView[] = [];
      if (privateChats) {
        const decoded = decodeMemoryList(await this.send('memory/list', memberBody));
        if (decoded === null) throw new RpcError('Unexpected response from the server');
        memberDocs = decoded;
      }
      this.memories = docs;
      this.memberMemories = memberDocs;
      return { ok: true };
    } catch (err) {
      // A conflict refresh must not turn a transport or decode failure into an empty document list.
      return { ok: false };
    }
  }

  async saveMemory(document: MemoryDocumentView, content: string,
    expectedRevision?: number): Promise<MemorySaveResult> {
    if (this.pending) return { kind: 'failed' };
    this.pending = 'memory';
    this.actionError = '';
    const body: Record<string, Object> = {};
    body['documentId'] = document.id;
    body['content'] = content;
    if (expectedRevision !== undefined) body['expectedRevision'] = expectedRevision;
    try {
      const saved = decodeMemoryDocument(await this.send('memory/update', body));
      if (saved === null) throw new RpcError('Unexpected response from the server');
      const replace = (items: MemoryDocumentView[]): MemoryDocumentView[] => items.map(
        (item: MemoryDocumentView): MemoryDocumentView => item.id === saved.id ? saved : item);
      this.memories = replace(this.memories);
      this.memberMemories = replace(this.memberMemories);
      return { kind: 'saved', document: saved };
    } catch (err) {
      const error = err instanceof RpcError ? err as RpcError : null;
      if (error?.code === 'CONFLICT') return { kind: 'conflict' };
      if (error?.code === 'NOT_FOUND') return { kind: 'gone' };
      this.actionError = failure(err as Object, t('Could not save'));
      return { kind: 'failed' };
    } finally {
      this.pending = '';
    }
  }

  async removeMemory(documentId: string): Promise<boolean> {
    if (this.pending) return false;
    this.pending = 'memory';
    this.actionError = '';
    const body: Record<string, Object> = {};
    body['documentId'] = documentId;
    try {
      await this.send('memory/remove', body);
      this.memories = this.memories.filter((item: MemoryDocumentView): boolean => item.id !== documentId);
      this.memberMemories = this.memberMemories.filter((item: MemoryDocumentView): boolean => item.id !== documentId);
      return true;
    } catch (err) {
      this.actionError = failure(err as Object, t('Could not delete note'));
      return false;
    } finally {
      this.pending = '';
    }
  }

  async duplicateBot(botId: string): Promise<BotDetailsView | null> {
    if (this.pending) return null;
    this.pending = 'duplicate';
    this.actionError = '';
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    try {
      const copy = decodeBotDetails(await this.send('bots/duplicate', body));
      if (copy === null) throw new RpcError('Unexpected response from the server');
      invalidateBotReads();
      return copy;
    } catch (err) {
      this.actionError = failure(err as Object, t('Could not duplicate bot'));
      return null;
    } finally {
      this.pending = '';
    }
  }

  async archiveBot(botId: string): Promise<boolean> {
    if (this.pending) return false;
    this.pending = 'archive';
    this.actionError = '';
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    try {
      await this.send('bots/archive', body);
      invalidateBotReads();
      return true;
    } catch (err) {
      this.actionError = failure(err as Object, t('Could not archive bot'));
      return false;
    } finally {
      this.pending = '';
    }
  }

  async removalPreview(botId: string): Promise<RemovedGroupView[] | null> {
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    try {
      return decodeRemovedGroups(await this.send('bots/removePreview', body));
    } catch (err) {
      return null;
    }
  }

  async removeBot(botId: string, deleteMemories: boolean): Promise<string[] | null> {
    if (this.pending || isBotDeletionPending(botId)) return null;
    const session = currentSessionGeneration();
    this.pending = 'delete';
    this.actionError = '';
    const finishDeletion = beginBotDeletion(botId, this.spaceId);
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    body['deleteMemories'] = deleteMemories;
    try {
      const removed = decodeRemovedGroupIds(await this.send('bots/remove', body, 120000));
      if (removed === null) throw new RpcError('Unexpected response from the server');
      if (session !== currentSessionGeneration()) return null;
      forgetRemovedBot(this.spaceId, botId, removed);
      invalidateBotReads();
      return removed;
    } catch (err) {
      if (session === currentSessionGeneration()) this.actionError = failure(err as Object, t('Could not delete bot'));
      return null;
    } finally {
      finishDeletion();
      this.pending = '';
    }
  }

  async clearConversation(botId: string): Promise<boolean> {
    if (this.pending) return false;
    this.pending = 'clear';
    this.actionError = '';
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    try {
      await this.send('threads/clear', body);
      forgetSavedThread(botId, '');
      queryCache.invalidate('threads/get');
      queryCache.invalidate('threads/messages');
      return true;
    } catch (err) {
      this.actionError = failure(err as Object, t('Could not clear conversation'));
      return false;
    } finally {
      this.pending = '';
    }
  }

  async exportChat(targetId: string, group: boolean): Promise<ChatExportView | null> {
    if (this.pending) return null;
    this.pending = 'export';
    this.actionError = '';
    const body: Record<string, Object> = {};
    body[group ? 'groupId' : 'botId'] = targetId;
    try {
      const exported = decodeChatExport(await this.send('threads/exportMarkdown', body));
      if (exported === null) throw new RpcError('Unexpected response from the server');
      return exported;
    } catch (err) {
      this.actionError = failure(err as Object, t('Could not export chat'));
      return null;
    } finally {
      this.pending = '';
    }
  }

  async exportManifest(botId: string): Promise<Object | null> {
    if (this.pending) return null;
    this.pending = 'export';
    this.actionError = '';
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    try {
      return await this.send('export/bot', body);
    } catch (err) {
      this.actionError = failure(err as Object, t('Could not export chat'));
      return null;
    } finally {
      this.pending = '';
    }
  }

  async firstBotGate(spaceId: string): Promise<FirstBotGate> {
    let bots: BotView[] = [];
    let first = false;
    try {
      const listed = decodeBotList(await this.send('bots/list', {}));
      if (listed !== null) {
        bots = listed;
        first = listed.length === 0;
      }
    } catch (err) {
      // An unknown roster takes the delayed gate on Create rather than assuming this is the first bot.
    }
    let needsModel = false;
    let avatarSet = 'organic';
    try {
      const me = decodeMe(await this.send('me', {}));
      needsModel = first && me?.needsModel === true;
      avatarSet = me?.botAvatarSet ?? 'organic';
    } catch (err) {
      needsModel = false;
    }
    let modelSpaceId = '';
    if (needsModel && spaceId) {
      try {
        const overrides = await this.send('spaceSettings/overrides', {});
        modelSpaceId = Array.isArray(overrides) && (overrides as Object[]).includes('models') ? spaceId : '';
      } catch (err) {
        modelSpaceId = '';
      }
    }
    let botsLocked = false;
    try {
      const policy = decodeSpacePolicy(await this.send('spacePolicy/get', {}));
      botsLocked = policy !== null && !policy.canEdit && !policy.membersCreateBots;
    } catch (err) {
      botsLocked = false;
    }
    return { bots: bots, firstBot: first, needsModel: needsModel, modelSpaceId: modelSpaceId,
      botsLocked: botsLocked, avatarSet: avatarSet };
  }

  async createBot(input: Record<string, Object>, firstBot: boolean = false): Promise<BotDetailsView | null> {
    if (this.pending) return null;
    this.pending = 'create';
    this.actionError = '';
    try {
      const bot = decodeBotDetails(await this.send('bots/create', input));
      if (bot === null) throw new RpcError('Unexpected response from the server');
      invalidateBotReads();
      allowFocusPrompt(bot.id);
      const onboarding: Record<string, Object> = {};
      onboarding['botId'] = bot.id;
      void this.send('onboarding/start', onboarding).then((): void => {
        scheduleFocusPrompt(bot.id, firstBot, this.send);
      }, (): void => undefined);
      return bot;
    } catch (err) {
      this.actionError = failure(err as Object, t('Could not create bot'));
      return null;
    } finally {
      this.pending = '';
    }
  }
}
