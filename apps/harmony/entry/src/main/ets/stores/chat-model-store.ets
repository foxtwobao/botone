// Chat model override and the composer's model/thinking chip. Each pick saves immediately.
import { rpc, captureContext } from '../net/rpc';
import { RpcError, errorText } from '../net/errors';
import { decodeBot, decodeMe, decodeModelCatalog } from '../contract/decode';
import type { BotView, MeView, ModelCatalogEntryView } from '../contract/decode';
import { decodeModelCredentials, decodeSpaceModelLock } from '../contract/decode-models';
import type { ModelCredentialView } from '../contract/decode-models';
import { botModelPick, botModelState, composerModelPickerEnabled,
  filterChatModelChoices } from '../features/models/chat/chat-model-rules';
import type { ChatModelChoice } from '../features/models/chat/chat-model-rules';
import { queryCache } from '../query/query-cache';
import { composerModelPickerPreference } from './composer-model-picker-preference';
import { t } from '../i18n/i18n';

@ObservedV2
export class ChatModelStore {
  @Trace botId: string = '';
  @Trace spaceId: string = '';
  @Trace bot: BotView | null = null;
  @Trace me: MeView | null = null;
  @Trace catalog: ModelCatalogEntryView[] = [];
  @Trace credentials: ModelCredentialView[] = [];
  @Trace modelLocked: boolean = false;
  @Trace policyReady: boolean = false;
  @Trace loading: boolean = false;
  @Trace loaded: boolean = false;
  @Trace pending: boolean = false;
  @Trace error: string = '';
  @Trace query: string = '';
  private generation: number = 0;
  private mutation: number = 0;

  async load(botId: string, spaceId: string = ''): Promise<void> {
    if (!botId) return;
    this.mutation += 1;
    this.pending = false;
    if (this.botId !== botId || this.spaceId !== spaceId) {
      this.botId = botId;
      this.spaceId = spaceId;
      this.bot = null;
      this.loaded = false;
      this.policyReady = false;
      this.error = '';
    }
    const generation = ++this.generation;
    await this.read(botId, generation);
  }

  private async read(botId: string, generation: number): Promise<void> {
    this.loading = true;
    this.error = '';
    const botBody: Record<string, Object> = {};
    botBody['botId'] = botId;
    try {
      const context = await captureContext(this.spaceId || null);
      const values = await Promise.all([
        rpc('bots/get', botBody, { context: context }), rpc('me', {}, { context: context }),
        rpc('models/list', {}, { context: context }), rpc('models/credentials', {}, { context: context }),
        rpc('spacePolicy/get', {}, { context: context }),
      ]);
      const bot = decodeBot(values[0]);
      const me = decodeMe(values[1]);
      const catalog = decodeModelCatalog(values[2]);
      const credentials = decodeModelCredentials(values[3]);
      const locked = decodeSpaceModelLock(values[4]);
      if (bot === null || me === null || catalog === null || credentials === null || locked === null) {
        throw new RpcError('Unexpected response from the server');
      }
      if (generation !== this.generation) return;
      this.bot = bot;
      this.me = me;
      this.catalog = catalog;
      this.credentials = credentials;
      this.modelLocked = locked;
      this.policyReady = true;
      this.loaded = true;
    } catch (err) {
      if (generation === this.generation) {
        this.error = errorText(err instanceof RpcError ? err : null, t('Could not load model settings'));
      }
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  private currentMutation(botId: string, generation: number, mutation: number): boolean {
    return this.botId === botId && this.generation === generation && this.mutation === mutation;
  }

  get state() {
    return this.bot !== null && this.loaded
      ? botModelState(this.credentials, this.catalog, this.me, this.bot) : null;
  }

  get choices(): ChatModelChoice[] {
    return filterChatModelChoices(this.state?.choices ?? [], this.query);
  }

  get connectChoices(): ChatModelChoice[] {
    return (this.state?.connectableCliProviders ?? []).map((provider): ChatModelChoice => ({
      key: `connect:${provider.provider}`, label: provider.label, provider: provider.provider,
      connect: true,
    }));
  }

  get selectedKey(): string {
    return this.state?.shownKey ?? '';
  }

  get thinking(): string {
    return this.bot?.thinkingLevel ?? this.state?.defaultThinkingLevel ?? '';
  }

  get chipVisible(): boolean {
    return !!this.botId && this.loaded && this.policyReady && !this.modelLocked
      && composerModelPickerEnabled(this.me?.chatPreferences?.composerModelPicker,
        composerModelPickerPreference.value);
  }

  get chipLabel(): string {
    return this.state?.selectedName ?? t('Choose a model');
  }

  get chipThinking(): string {
    return (this.state?.thinkingLevels.length ?? 0) > 0 ? this.thinking : '';
  }

  async selectModel(choice: ChatModelChoice): Promise<boolean> {
    const state = this.state;
    const bot = this.bot;
    if (state === null || bot === null || this.pending || choice.connect === true) return false;
    const key = state.pickedModelKey(choice.key);
    if (key === undefined) return true;
    const botId = this.botId;
    const generation = this.generation;
    const mutation = ++this.mutation;
    const previous = copyBot(bot);
    const patch = botModelPick(key);
    this.bot = applyModel(bot, patch.modelProvider, patch.modelId, patch.modelCredentialId);
    this.pending = true;
    this.error = '';
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    body['modelProvider'] = nullable('modelProvider', patch.modelProvider);
    body['modelId'] = nullable('modelId', patch.modelId);
    body['modelCredentialId'] = nullable('modelCredentialId', patch.modelCredentialId);
    body['thinkingLevel'] = nullable('thinkingLevel', null);
    try {
      const context = await captureContext(this.spaceId || null);
      await rpc('bots/update', body, { context: context });
      queryCache.invalidate('bots/get');
      queryCache.invalidate('bots/list');
      if (!this.currentMutation(botId, generation, mutation)) return false;
      await this.read(botId, generation);
      return this.currentMutation(botId, generation, mutation);
    } catch (err) {
      if (!this.currentMutation(botId, generation, mutation)) return false;
      this.bot = previous;
      this.error = errorText(err instanceof RpcError ? err : null, t('Could not change the model'));
      return false;
    } finally {
      if (this.currentMutation(botId, generation, mutation)) this.pending = false;
    }
  }

  async setThinking(level: string): Promise<boolean> {
    const state = this.state;
    const bot = this.bot;
    if (state === null || bot === null || this.pending) return false;
    const botId = this.botId;
    const generation = this.generation;
    const mutation = ++this.mutation;
    const previous = copyBot(bot);
    const saved = state.savedThinkingLevel(level);
    this.bot = copyBot(bot);
    this.bot.thinkingLevel = saved;
    this.pending = true;
    this.error = '';
    const body: Record<string, Object> = {};
    body['botId'] = botId;
    body['thinkingLevel'] = nullable('thinkingLevel', saved);
    try {
      const context = await captureContext(this.spaceId || null);
      await rpc('bots/update', body, { context: context });
      queryCache.invalidate('bots/get');
      if (!this.currentMutation(botId, generation, mutation)) return false;
      await this.read(botId, generation);
      return this.currentMutation(botId, generation, mutation);
    } catch (err) {
      if (!this.currentMutation(botId, generation, mutation)) return false;
      this.bot = previous;
      this.error = errorText(err instanceof RpcError ? err : null, t('Could not change the model'));
      return false;
    } finally {
      if (this.currentMutation(botId, generation, mutation)) this.pending = false;
    }
  }
}

function nullable(key: string, value: string | null): Object {
  if (value !== null) return value;
  const values: Record<string, Object> = JSON.parse(`{"${key}":null}`) as Record<string, Object>;
  return values[key];
}

function copyBot(bot: BotView): BotView {
  const copy: BotView = {
    id: bot.id, name: bot.name, color: bot.color, pinned: bot.pinned, unread: bot.unread,
    preview: bot.preview, status: bot.status, updatedAt: bot.updatedAt,
    snoozedUntil: bot.snoozedUntil, autoSpeak: bot.autoSpeak,
  };
  copy.modelProvider = bot.modelProvider;
  copy.avatarSet = bot.avatarSet;
  copy.modelId = bot.modelId;
  copy.modelCredentialId = bot.modelCredentialId;
  copy.thinkingLevel = bot.thinkingLevel;
  return copy;
}

function applyModel(bot: BotView, provider: string | null, modelId: string | null,
  credentialId: string | null): BotView {
  const copy = copyBot(bot);
  copy.modelProvider = provider;
  copy.modelId = modelId;
  copy.modelCredentialId = credentialId;
  copy.thinkingLevel = null;
  return copy;
}

export const chatModelStore: ChatModelStore = new ChatModelStore();
