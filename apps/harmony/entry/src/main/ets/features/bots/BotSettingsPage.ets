// Chat settings: read first, immediate switches, and one Save for the form fields Expo saves together.
// B08b adds execution profiles and the Own computer/maintenance/home-version group in Advanced.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText, Field } from '../../uikit/controls';
import { currentLocale, t } from '../../i18n/i18n';
import { currentScope } from '../../query/query-cache';
import { chatModelStore } from '../../stores/chat-model-store';
import type { common } from '@kit.AbilityKit';
import type { ThreadRoute } from '../chat/thread-route';
import type { BotModelState } from '../models/chat/chat-model-rules';
import {
  botModelValue,
  botSettingsModelState,
  botThinkingChoices,
  botThinkingValue,
  lockedBotModelLabel,
  openBotModel,
} from './bot-settings-model';
import {
  ModelMenuRow,
  ModelPageHeader,
  ModelSectionLabel,
  ModelSettingsRow,
  ModelToggleRow,
} from '../models/ui/model-controls';
import type { ModelMenuChoice } from '../models/ui/model-controls';
import { BotManagementStore } from './bot-management-store';
import type {
  BotDetailsView,
  InstructionVersionView,
  MemoryDocumentView,
  MemorySuggestionView,
  ScratchpadItemView,
} from '../../contract/decode-bots';
import { BotLookAvatar, BotLookPicker } from './bot-look-view';
import {
  botSettingsDirty,
  botSettingsDraft,
  botSettingsUpdate,
  copyBotSettingsDraft,
  withBotAppearance,
  withBotThinking,
  applyModelToDraft,
  BOT_DESCRIPTION_MAX_LENGTH,
  BOT_INSTRUCTIONS_MAX_LENGTH,
  BOT_NAME_MAX_LENGTH,
  draftUpdateBody,
  isDeletableMemoryDocument,
  memoryConflictStatus,
  MEMORY_SUGGESTION_MAX_LENGTH,
  shownOpenWork,
  visibleMemoryDocuments,
} from './bot-settings-rules';
import type { BotSettingsDraft } from './bot-settings-rules';
import { botLookState, parseWardrobe, resolveAvatarSet } from './bot-look-rules';
import { BotSharingSection } from './BotSharingSection';
import { exportTextFile } from './export-text-file';
import { loadDeviceVoiceEnabled } from '../../voice/device-voice';
import { availableBotVoices, setVoiceForBot, voiceForBot } from '../../voice/bot-voices-store';
import { voiceLabel } from '../../voice/bot-voices';
import type { ListedVoice } from '../../voice/bot-voices';
import { speakQueue, stopVoicePlayback } from '../../voice/speech';
import type { SpeechQueueItem } from '../../voice/speech';
import { BotAdvancedSettings } from '../computers/BotAdvancedSettings';

function emptyDraft(): BotSettingsDraft {
  return {
    description: '', instructions: '', color: '#A97EFE', avatarSet: 'organic', autoSpeak: false,
    modelProvider: null, modelId: null, modelCredentialId: null, thinkingLevel: null,
  };
}

@ComponentV2
export struct BotSettingsPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param botId: string = '';
  @Param spaceId: string = '';
  @Local store: BotManagementStore = new BotManagementStore(this.spaceId);
  @Local draft: BotSettingsDraft = emptyDraft();
  @Local advancedOpen: boolean = false;
  @Local computerMode: string = 'team';
  @Local sheet: string = '';
  @Local nameDraft: string = '';
  @Local workDraft: string = '';
  @Local memoryDraft: string = '';
  @Local suggestionDraft: string = '';
  @Local editingMemory: MemoryDocumentView | null = null;
  @Local editingMemberMemory: boolean = false;
  @Local suggestionId: string = '';
  @Local expandedWork: string = '';
  @Local allWork: boolean = false;
  @Local allMemories: boolean = false;
  @Local allMemberMemories: boolean = false;
  @Local voices: ListedVoice[] = [];
  @Local voiceId: string = '';
  @Local deviceVoiceEnabled: boolean = false;
  @Local voiceError: string = '';
  private baseline: BotDetailsView | null = null;
  private active: boolean = false;
  private shownOnce: boolean = false;
  private changedReadAloud: boolean = false;
  private changedDaily: boolean = false;
  private changedCrossSpace: boolean = false;
  private savedVoiceId: string = '';
  private voiceChoice: number = 0;

  aboutToAppear(): void {
    this.active = true;
    void this.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.voiceChoice += 1;
    stopVoicePlayback();
  }

  private onShown(): void {
    if (this.shownOnce && this.active) void this.load();
    this.shownOnce = true;
  }

  private async load(): Promise<void> {
    const bot = await this.store.loadBot(this.botId);
    if (bot) this.applyBot(this.store.bot);
    const privateChats = this.store.bot?.conversationMode === 'private';
    await Promise.all([
      this.store.loadPolicy(), this.store.loadWork(this.botId), this.store.loadSuggestions(this.botId),
      this.store.loadMemories(this.botId, privateChats), this.store.loadAccess(this.botId),
      chatModelStore.load(this.botId, this.spaceId),
    ]);
    if (this.active) this.applyBot(this.store.bot);
    await this.loadVoices();
  }

  private applyBot(bot: BotDetailsView | null): void {
    if (bot === null) return;
    const previous = this.baseline;
    const current = this.draft;
    this.computerMode = previous === null || this.computerMode === previous.computerMode
      ? bot.computerMode : this.computerMode;
    const next = botSettingsDraft(bot);
    const followed: BotSettingsDraft = {
      description: previous === null || current.description.trim() === previous.description.trim()
        ? next.description : current.description,
      instructions: previous === null || current.instructions === previous.instructions
        ? next.instructions : current.instructions,
      color: previous === null || current.color === previous.color ? next.color : current.color,
      avatarSet: previous === null || resolveAvatarSet(current.avatarSet) === resolveAvatarSet(previous.avatarSet)
        ? next.avatarSet : current.avatarSet,
      autoSpeak: previous === null || current.autoSpeak === previous.autoSpeak
        ? next.autoSpeak : current.autoSpeak,
      modelProvider: previous === null || current.modelProvider === (previous.modelProvider ?? null)
        ? next.modelProvider : current.modelProvider,
      modelId: previous === null || current.modelId === (previous.modelId ?? null)
        ? next.modelId : current.modelId,
      modelCredentialId: previous === null
        || current.modelCredentialId === (previous.modelCredentialId ?? null)
        ? next.modelCredentialId : current.modelCredentialId,
      thinkingLevel: previous === null || current.thinkingLevel === (previous.thinkingLevel ?? null)
        ? next.thinkingLevel : current.thinkingLevel,
    };
    if (previous === null) {
      this.changedReadAloud = bot.autoSpeak;
      this.changedDaily = !bot.dailyCheckIns;
      this.changedCrossSpace = !bot.crossSpaceCommunication;
      this.nameDraft = bot.name;
    }
    this.draft = followed;
    this.baseline = bot;
  }

  private dirty(): boolean {
    return this.store.bot !== null && (botSettingsDirty(this.store.bot, this.draft)
      || this.computerMode !== this.store.bot.computerMode);
  }

  private setDescription(value: string): void {
    const next = copyBotSettingsDraft(this.draft); next.description = value.slice(0, BOT_DESCRIPTION_MAX_LENGTH); this.draft = next;
  }
  private setInstructions(value: string): void {
    const next = copyBotSettingsDraft(this.draft); next.instructions = value.slice(0, BOT_INSTRUCTIONS_MAX_LENGTH); this.draft = next;
  }
  private setLook(value: string): void { this.draft = withBotAppearance(this.draft, value, this.draft.avatarSet); }
  private setAvatarSet(set: string): void {
    const color = parseWardrobe(this.draft.color) ? this.draft.color : botLookState(this.draft.color).color;
    this.draft = withBotAppearance(this.draft, color, set);
  }

  private setAutoSpeak(value: boolean): void {
    const next = copyBotSettingsDraft(this.draft); next.autoSpeak = value; this.draft = next;
  }

  private async saveDraft(): Promise<void> {
    const bot = this.store.bot;
    if (bot === null || !this.dirty() || this.store.pending) return;
    if (this.computerMode !== bot.computerMode
      && !await this.store.setComputer(this.botId, this.computerMode)) return;
    const body = draftUpdateBody(botSettingsUpdate(bot, this.draft));
    // bots/setComputer already saved a computer-only change; an empty bots/update is not sent.
    const saved = Object.keys(body).length > 1
      ? await this.store.saveBot(this.botId, body, 'save') : true;
    if (!saved) return;
    this.applyBot(this.store.bot);
    void chatModelStore.load(this.botId, this.spaceId);
    if (this.active) this.stack.pop();
  }

  private async saveImmediate(key: string, value: Object): Promise<boolean> {
    const body: Record<string, Object> = {};
    body[key] = value;
    const saved = await this.store.saveBot(this.botId, body, 'setting');
    if (saved) this.applyBot(this.store.bot);
    return saved;
  }

  private host(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private toast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (err) {
      // System feedback is best-effort after the action has completed.
    }
  }

  private modelState(): BotModelState | null {
    return botSettingsModelState(this.store.bot, this.draft, chatModelStore.credentials,
      chatModelStore.catalog, chatModelStore.me);
  }

  private selectThinking(level: string): void {
    const state = this.modelState();
    if (state !== null) this.draft = withBotThinking(this.draft, state.savedThinkingLevel(level));
  }

  private async openModel(): Promise<void> {
    if (this.store.bot?.canEdit === false || this.store.policy?.provider) return;
    if (chatModelStore.botId !== this.botId || !chatModelStore.loaded) await chatModelStore.load(this.botId, this.spaceId);
    const state = this.modelState();
    if (!this.active || state === null) return;
    openBotModel({
      stack: this.stack, botId: this.botId, spaceId: this.spaceId, botName: this.store.bot?.name ?? '',
      state: state, me: chatModelStore.me, credentialCount: chatModelStore.credentials.length,
      onDraft: (provider: string | null, modelId: string | null, credentialId: string | null): void => {
        this.draft = applyModelToDraft(this.draft, provider, modelId, credentialId);
        this.advancedOpen = true;
      },
    });
  }

  private conversationChoices(): ModelMenuChoice[] {
    return [
      { key: 'shared', label: t('Shared') },
      { key: 'private', label: t('Private per member') },
    ];
  }

  private confirmConversationMode(mode: string): void {
    const bot = this.store.bot;
    if (bot === null || (mode !== 'shared' && mode !== 'private') || mode === bot.conversationMode) return;
    this.getUIContext().showAlertDialog({
      title: mode === 'private' ? t('Make chats private?') : t('Make chats shared?'),
      message: mode === 'private' ? t('Each member gets their own chat and computer.') : t('Private chats stay private.'),
      autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: mode === 'private' ? t('Make private') : t('Make shared'),
          fontColor: appearance.tokens().foreground, action: (): void => {
            void this.saveImmediate('conversationMode', mode).then((): void => {
              void this.store.loadMemories(this.botId, mode === 'private');
            });
          } },
      ],
    });
  }

  private async loadVoices(): Promise<void> {
    try {
      const enabled = await loadDeviceVoiceEnabled();
      if (!this.active) return;
      this.deviceVoiceEnabled = enabled;
      if (!enabled) return;
      const values = await Promise.all([availableBotVoices(), voiceForBot(this.botId)]);
      if (!this.active) return;
      this.voices = values[0];
      this.voiceId = values[1] ?? '';
      this.savedVoiceId = this.voiceId;
      this.voiceError = '';
    } catch (err) {
      if (this.active) this.voiceError = t('Could not load voices');
    }
  }

  private voiceChoices(): ModelMenuChoice[] {
    return this.voices.map((voice: ListedVoice): ModelMenuChoice => ({
      key: voice.identifier, label: voiceLabel(voice),
    }));
  }

  private currentVoiceLabel(): string {
    const voice = this.voices.find((candidate: ListedVoice): boolean => candidate.identifier === this.voiceId);
    return voice ? voiceLabel(voice) : t('Default');
  }

  private async chooseVoice(identifier: string): Promise<void> {
    const voice = this.voices.find((candidate: ListedVoice): boolean => candidate.identifier === identifier);
    if (!voice || this.voiceId === identifier) return;
    stopVoicePlayback();
    const choice = ++this.voiceChoice;
    this.voiceId = identifier;
    try {
      await setVoiceForBot(this.botId, identifier);
      this.savedVoiceId = identifier;
    } catch (err) {
      if (choice === this.voiceChoice) this.voiceId = this.savedVoiceId;
      this.store.actionError = t('Could not save that voice');
      return;
    }
    if (choice !== this.voiceChoice) return;
    const botName = this.store.bot?.name.trim() ?? '';
    const item: SpeechQueueItem = {
      text: botName ? t("Hi, I'm {name}.", { 'name': botName }) : t("Hi, this is how I'll sound."),
      botId: this.botId,
      deviceVoiceId: identifier,
    };
    void speakQueue([item]).then((spoken: boolean): void => {
      if (!spoken && choice === this.voiceChoice) this.toast(t('Could not speak'));
    }, (): void => {
      if (choice === this.voiceChoice) this.toast(t('Could not speak'));
    });
  }

  private shownWork(): ScratchpadItemView[] {
    return shownOpenWork(this.store.work, this.allWork);
  }

  private async addWork(): Promise<void> {
    if (!this.workDraft.trim()) return;
    if (await this.store.createWorkItem(this.botId, this.workDraft,
      this.store.bot?.conversationMode ?? 'shared')) {
      this.workDraft = '';
      this.sheet = '';
    }
  }

  private visibleMemories(docs: MemoryDocumentView[], all: boolean, member: boolean): MemoryDocumentView[] {
    const visible = visibleMemoryDocuments(docs, member);
    return all ? visible : visible.slice(0, 5);
  }

  private memoryCount(docs: MemoryDocumentView[], member: boolean): number {
    return visibleMemoryDocuments(docs, member).length;
  }

  private openMemory(document: MemoryDocumentView, member: boolean = false): void {
    this.editingMemory = document;
    this.editingMemberMemory = member;
    this.memoryDraft = document.content;
    this.sheet = 'memory';
  }

  private memoryReadOnly(): boolean {
    return !this.editingMemberMemory && this.store.bot?.conversationMode === 'private'
      && this.store.bot?.canEdit === false;
  }

  private async saveMemory(): Promise<void> {
    const document = this.editingMemory;
    if (document === null || this.memoryReadOnly()) return;
    const result = await this.store.saveMemory(document, this.memoryDraft, document.revision);
    if (result.kind === 'saved') {
      this.sheet = '';
      return;
    }
    if (result.kind === 'gone') {
      this.sheet = '';
      this.store.actionError = t('This note no longer exists');
      return;
    }
    if (result.kind !== 'conflict') return;
    const refreshed = await this.store.loadMemories(this.botId, this.store.bot?.conversationMode === 'private');
    const latest = refreshed.ok ? [...this.store.memories, ...this.store.memberMemories].find(
      (doc: MemoryDocumentView): boolean => doc.id === document.id) : undefined;
    const status = memoryConflictStatus(refreshed.ok, latest);
    if (status === 'failed') {
      this.store.actionError = t('Could not save');
      return;
    }
    if (status === 'gone') {
      this.sheet = '';
      this.store.actionError = t('This note no longer exists');
      return;
    }
    const changed = latest!;
    this.getUIContext().showAlertDialog({
      title: t('This note changed'), autoCancel: true, message: '',
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Use latest'), fontColor: appearance.tokens().foreground, action: (): void => {
          this.editingMemory = changed;
          this.memoryDraft = changed.content;
        } },
        { value: t('Save mine'), fontColor: appearance.tokens().destructive, action: (): void => {
          this.editingMemory = changed;
          void this.saveMemory();
        } },
      ],
    });
  }

  private confirmRemoveMemory(): void {
    const document = this.editingMemory;
    if (document === null) return;
    this.getUIContext().showAlertDialog({
      title: t('Delete {name}?', { 'name': document.path }), autoCancel: true, message: '',
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Delete'), fontColor: appearance.tokens().destructive, action: (): void => {
          void this.store.removeMemory(document.id).then((removed: boolean): void => {
            if (removed) this.sheet = '';
          });
        } },
      ],
    });
  }

  private reviewSuggestion(suggestion: MemorySuggestionView, decision: string): void {
    void this.store.reviewSuggestion(this.botId, suggestion.id, decision);
  }

  private historyLabel(version: InstructionVersionView): string {
    return `${new Date(version.createdAt).toLocaleString(currentLocale())} (${version.reason})`;
  }

  private confirmRestore(version: InstructionVersionView): void {
    const bot = this.store.bot;
    if (bot === null || this.store.pending || this.draft.instructions !== bot.instructions) return;
    this.getUIContext().showAlertDialog({
      title: t('Restore'), message: version.instructions, autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Restore'), fontColor: appearance.tokens().foreground, action: (): void => {
          void this.store.restoreInstructions(this.botId, version.id, bot.instructions).then(
            (restored: boolean): void => {
              if (restored) this.applyBot(this.store.bot);
            });
        } },
      ],
    });
  }

  private async exportManifest(): Promise<void> {
    const scope = currentScope();
    const manifest = await this.store.exportManifest(this.botId);
    if (manifest === null || !this.active) return;
    try {
      const fileName = `${this.store.bot?.name ?? t('Bot')}.json`;
      if (await exportTextFile(this.host(), fileName, JSON.stringify(manifest, null, 2),
        'application/json', scope)) this.toast(t('Saved'));
    } catch (err) {
      this.store.actionError = t('Could not export chat');
    }
  }

  private confirmClear(): void {
    this.getUIContext().showAlertDialog({
      title: t('Clear conversation'), autoCancel: true, message: '',
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Clear conversation'), fontColor: appearance.tokens().destructive, action: (): void => {
          void this.store.clearConversation(this.botId).then((cleared: boolean): void => {
            if (cleared && this.active) this.stack.pop();
          });
        } },
      ],
    });
  }

  private dismissSheet(action: DismissSheetAction): void {
    if (this.sheet === 'memory' && this.editingMemory !== null
      && this.memoryDraft !== this.editingMemory.content) {
      this.getUIContext().showAlertDialog({
        title: t('Discard changes?'), autoCancel: true, message: '',
        buttons: [
          { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
          { value: t('Discard'), fontColor: appearance.tokens().destructive, action: (): void => {
            this.sheet = '';
            action.dismiss();
          } },
        ],
      });
      return;
    }
    this.sheet = '';
    action.dismiss();
  }

  @Builder
  suggestionMenu(suggestion: MemorySuggestionView) {
    Menu() {
      MenuItem({ content: t('Approve') }).onClick((): void => { this.reviewSuggestion(suggestion, 'approve'); })
      MenuItem({ content: t('Edit') }).onClick((): void => {
        this.suggestionId = suggestion.id;
        this.suggestionDraft = suggestion.content;
        this.sheet = 'suggestion';
      })
      MenuItem({ content: t('Decline') })
        .contentFontColor(appearance.tokens().destructive)
        .onClick((): void => { this.reviewSuggestion(suggestion, 'reject'); })
    }
  }

  @Builder
  suggestions() {
    if (this.store.suggestions.length > 0) {
      ModelSectionLabel({ label: t('Suggestions') })
      Column() {
        ForEach(this.store.suggestions, (suggestion: MemorySuggestionView): void => {
          if (this.store.canReviewSuggestions) {
            ModelSettingsRow({ title: suggestion.content, interactive: false, disabled: this.store.pending !== '' })
              .bindMenu(this.suggestionMenu(suggestion))
          } else {
            ModelSettingsRow({ title: suggestion.content, interactive: false, disabled: true })
          }
        }, (suggestion: MemorySuggestionView): string => suggestion.id)
      }
      .width('100%')
      .clip(true)
      .borderRadius(12)
    }
  }

  @Builder
  openWork() {
    if (this.store.work.length > 0) {
      Row() {
        Text(t('Open work'))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .layoutWeight(1)
        Text('+')
          .fontSize(22)
          .fontColor(appearance.tokens().foreground)
          .width(44)
          .height(44)
          .textAlign(TextAlign.Center)
          .accessibilityText(t('Add open work'))
          .onClick((): void => { this.sheet = 'work'; })
      }
      .width('100%')
      Column() {
        ForEach(this.shownWork(), (item: ScratchpadItemView): void => {
          Row({ space: 10 }) {
            Text('○')
              .fontSize(22)
              .fontColor(appearance.tokens().mutedForeground)
              .width(44)
              .height(44)
              .textAlign(TextAlign.Center)
              .accessibilityText(`${t('Complete')} ${item.title}`)
              .onClick((): void => { void this.store.setWorkStatus(item.id, 'done'); })
            Column({ space: 4 }) {
              Text(item.title)
                .fontSize(typeScale.body.fontSize)
                .fontColor(item.status === 'parked'
                  ? appearance.tokens().mutedForeground : appearance.tokens().foreground)
                .maxLines(item.notes && this.expandedWork !== item.id ? 2 : 100)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              if (item.notes && this.expandedWork === item.id) {
                Text(item.notes)
                  .fontSize(typeScale.secondary.fontSize)
                  .fontColor(appearance.tokens().mutedForeground)
                  .width('100%')
              }
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            .constraintSize({ minHeight: 44 })
            .onClick((): void => {
              if (item.notes) this.expandedWork = this.expandedWork === item.id ? '' : item.id;
            })
            if (item.status === 'parked') {
              Text('↶')
                .fontSize(20)
                .fontColor(appearance.tokens().mutedForeground)
                .width(44)
                .height(44)
                .textAlign(TextAlign.Center)
                .accessibilityText(`${t('Reopen')} ${item.title}`)
                .onClick((): void => { void this.store.setWorkStatus(item.id, 'open'); })
            }
          }
          .width('100%')
          .padding({ left: 4, right: 4 })
          .backgroundColor(appearance.tokens().card)
        }, (item: ScratchpadItemView): string => item.id)
        if (this.store.work.length > this.shownWork().length) {
          ModelSettingsRow({ title: t('Show more'), tinted: true,
            onTap: (): void => { this.allWork = true; } })
        }
      }
      .width('100%')
      .clip(true)
      .borderRadius(12)
    }
  }

  @Builder
  memoryGroup(label: string, docs: MemoryDocumentView[], member: boolean) {
    if (this.memoryCount(docs, member) > 0) {
      ModelSectionLabel({ label: label })
      Column() {
        ForEach(this.visibleMemories(docs, member ? this.allMemberMemories : this.allMemories, member),
        (document: MemoryDocumentView): void => {
          ModelSettingsRow({ title: document.path, chevron: true,
            onTap: (): void => { this.openMemory(document, member); } })
        }, (document: MemoryDocumentView): string => document.id)
        if (this.memoryCount(docs, member) > 5 && !(member ? this.allMemberMemories : this.allMemories)) {
          ModelSettingsRow({ title: t('Show more'), tinted: true,
            onTap: (): void => {
              if (member) this.allMemberMemories = true;
              else this.allMemories = true;
            } })
        }
      }
      .width('100%')
      .clip(true)
      .borderRadius(12)
    }
  }

  @Builder
  modelSection() {
    BotAdvancedSettings({
      botId: this.botId, spaceId: this.spaceId, computerMode: this.computerMode,
      canEdit: this.store.bot?.canEdit ?? true, access: this.store.bot?.access ?? '',
      modelState: this.modelState(), modelValue: botModelValue(this.modelState()),
      lockedModel: this.store.policy?.provider ? lockedBotModelLabel(this.store.policy, chatModelStore.catalog) : '',
      thinkingValue: botThinkingValue(this.draft, this.modelState()), thinkingChoices: botThinkingChoices(this.modelState()),
      modelError: chatModelStore.error,
      onOpenModel: (): void => { void this.openModel(); },
      onThinking: (level: string): void => { this.selectThinking(level); },
      onComputerModeChange: (mode: string): void => { this.computerMode = mode; },
    })
  }

  @Builder
  voiceSection() {
    if (this.changedReadAloud || this.deviceVoiceEnabled) {
      ModelSectionLabel({ label: t('Voice') })
      Column() {
        if (this.changedReadAloud) {
          ModelToggleRow({ label: t('Read replies aloud'), value: this.draft.autoSpeak,
            disabled: this.store.bot?.canEdit === false,
            onChange: (value: boolean): void => { this.setAutoSpeak(value); } })
        }
        if (this.deviceVoiceEnabled) {
          if (this.voiceError) {
            ModelSettingsRow({ title: t('Device voice'), detail: this.voiceError,
              onTap: (): void => { void this.loadVoices(); } })
          } else {
            ModelMenuRow({ label: t('Device voice'), value: this.currentVoiceLabel(),
              choices: this.voiceChoices(), selected: this.voiceId,
              onSelect: (identifier: string): void => { void this.chooseVoice(identifier); } })
          }
        }
      }
      .width('100%')
      .clip(true)
      .borderRadius(12)
    }
  }

  @Builder
  historyMenu() {
    Menu() {
      ForEach(this.store.bot?.instructionHistory ?? [], (version: InstructionVersionView): void => {
        MenuItem({ content: this.historyLabel(version) })
          .onClick((): void => { this.confirmRestore(version); })
      }, (version: InstructionVersionView): string => version.id)
    }
  }

  @Builder
  editSheet() {
    if (this.sheet === 'avatar') {
      Scroll() {
        Column({ space: 16 }) {
          ActionButton({ label: t('Done'), onTap: (): void => { this.sheet = ''; } })
          Row() {
            BotLookAvatar({
              color: this.draft.color, identity: this.botId, avatarSet: this.draft.avatarSet, diameter: 92,
            })
          }.width('100%').justifyContent(FlexAlign.Center)
          if (botLookState(this.draft.color).photo) {
            ActionButton({ label: t('Remove photo'), kind: 'secondary',
              onTap: (): void => { this.setLook(botLookState(this.store.bot?.color ?? '').color); } })
          }
          BotLookPicker({
            value: this.draft.color, identity: this.botId, avatarSet: this.draft.avatarSet,
            showIconSet: true,
            onChange: (value: string, _identity: string): void => { this.setLook(value); },
            onSetChange: (set: string): void => { this.setAvatarSet(set); },
          })
        }
        .width('100%')
        .padding(20)
      }
      .width('100%')
      .backgroundColor(appearance.tokens().background)
    } else {
      Column({ space: 16 }) {
        if (this.sheet === 'name') {
          Text(t('Name')).fontSize(typeScale.title.fontSize).fontColor(appearance.tokens().foreground)
          Field({ label: t('Name'), value: this.nameDraft, maxLength: BOT_NAME_MAX_LENGTH,
            onChange: (value: string): void => { this.nameDraft = value; } })
          ActionButton({ label: t('Save'), busy: this.store.pending === 'setting',
            disabled: !this.nameDraft.trim(),
            onTap: (): void => {
              void this.saveImmediate('name', this.nameDraft.trim()).then((saved: boolean): void => {
                if (saved) this.sheet = '';
              });
            } })
        } else if (this.sheet === 'work') {
          Text(t('Add open work')).fontSize(typeScale.title.fontSize).fontColor(appearance.tokens().foreground)
          Field({ label: t('Add open work'), value: this.workDraft, maxLength: 200,
            onChange: (value: string): void => { this.workDraft = value; } })
          ActionButton({ label: t('Save'), busy: this.store.pending === 'work',
            disabled: !this.workDraft.trim(), onTap: (): void => { void this.addWork(); } })
        } else if (this.sheet === 'suggestion') {
          Text(t('Edit suggestion')).fontSize(typeScale.title.fontSize).fontColor(appearance.tokens().foreground)
          TextArea({ text: this.suggestionDraft })
            .width('100%').height(180).padding(14)
            .fontSize(typeScale.body.fontSize).fontColor(appearance.tokens().foreground)
            .backgroundColor(appearance.tokens().card).borderRadius(12)
            .accessibilityText(t('Edit suggestion'))
            .onChange((value: string): void => {
              this.suggestionDraft = value.slice(0, MEMORY_SUGGESTION_MAX_LENGTH);
            })
          ActionButton({ label: t('Approve'), busy: this.store.pending === 'suggestion',
            disabled: !this.suggestionDraft.trim(),
            onTap: (): void => {
              void this.store.reviewSuggestion(this.botId, this.suggestionId, 'approve',
                this.suggestionDraft.trim()).then((saved: boolean): void => {
                  if (saved) this.sheet = '';
                });
            } })
        } else if (this.sheet === 'memory' && this.editingMemory !== null) {
          Text(this.editingMemory!.path)
            .fontSize(typeScale.title.fontSize).fontColor(appearance.tokens().foreground)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          TextArea({ text: this.memoryDraft })
            .width('100%').height(260).padding(14)
            .fontSize(typeScale.body.fontSize).fontColor(appearance.tokens().foreground)
            .backgroundColor(appearance.tokens().card).borderRadius(12)
            .accessibilityText(this.editingMemory!.path)
            .enabled(!this.memoryReadOnly() && this.store.pending !== 'memory')
            .onChange((value: string): void => { this.memoryDraft = value; })
          if (!this.memoryReadOnly()) {
            ActionButton({ label: t('Save'), busy: this.store.pending === 'memory',
              disabled: this.memoryDraft === this.editingMemory!.content,
              onTap: (): void => { void this.saveMemory(); } })
            if (isDeletableMemoryDocument(this.editingMemory!.path)) {
              ActionButton({ label: t('Delete'), kind: 'destructive',
                disabled: this.store.pending === 'memory',
                onTap: (): void => { this.confirmRemoveMemory(); } })
            }
          }
        }
      }
      .width('100%')
      .padding(20)
      .backgroundColor(appearance.tokens().background)
    }
  }

  build() {
    NavDestination() {
      Column({ space: 12 }) {
        ModelPageHeader({
          title: t('Chat settings'), actionLabel: this.dirty() ? t('Save') : '',
          actionBusy: this.store.pending === 'save', actionEnabled: this.store.pending === '',
          onBack: (): void => { this.stack.pop(); }, onAction: (): void => { void this.saveDraft(); },
        })
        ErrorText({ message: this.store.error || this.store.actionError })
        if (this.store.loading && !this.store.loaded) {
          Row() {
            LoadingProgress().width(28).height(28).color(appearance.tokens().foreground)
          }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else {
          Scroll() {
            Column({ space: 20 }) {
              if (this.store.bot !== null) {
                Column({ space: 8 }) {
                  Row() {
                    BotLookAvatar({
                      color: this.draft.color, identity: this.botId, avatarSet: this.draft.avatarSet,
                      diameter: 64, working: this.store.bot!.status === 'running',
                    })
                  }
                  .width(72)
                  .height(72)
                  .justifyContent(FlexAlign.Center)
                  .accessibilityText(t('Edit avatar'))
                  .onClick((): void => {
                    if (this.store.bot!.canEdit) this.sheet = 'avatar';
                  })
                  Text(this.store.bot!.name)
                    .fontSize(22)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(appearance.tokens().foreground)
                    .textAlign(TextAlign.Center)
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .constraintSize({ minHeight: 44 })
                    .accessibilityText(this.store.bot!.canEdit ? t('Edit name') : t('Name'))
                    .onClick((): void => {
                      if (this.store.bot!.canEdit) {
                        this.nameDraft = this.store.bot!.name;
                        this.sheet = 'name';
                      }
                    })
                }
                .width('100%')
                .alignItems(HorizontalAlign.Center)
                ModelSectionLabel({ label: t('Notifications') })
                ModelToggleRow({
                  label: t('When it finishes or needs input'), value: this.store.bot!.notifyOnFinish,
                  disabled: this.store.pending !== '' || !this.store.bot!.canEdit,
                  onChange: (value: boolean): void => { void this.saveImmediate('notifyOnFinish', value); },
                })
                .clip(true)
                .borderRadius(12)
              }
              this.openWork()
              this.suggestions()
              ModelSettingsRow({
                title: t('Advanced'), chevron: true,
                onTap: (): void => { this.advancedOpen = !this.advancedOpen; },
              })
              .clip(true)
              .borderRadius(12)
              if (this.advancedOpen) {
                this.memoryGroup(t('Your private memory'), this.store.memberMemories, true)
                this.memoryGroup(this.store.bot?.conversationMode === 'private' ? t('Bot memory') : t('Memory'),
                  this.store.memories, false)
                this.modelSection()
                if (this.store.bot?.canChangeConversationMode || this.store.bot?.conversationMode === 'private') {
                  ModelMenuRow({
                    label: t('Conversations'),
                    value: this.store.bot!.conversationMode === 'private' ? t('Private per member') : t('Shared'),
                    choices: this.conversationChoices(), selected: this.store.bot!.conversationMode,
                    disabled: !this.store.bot!.canChangeConversationMode || this.store.pending !== '',
                    onSelect: (mode: string): void => { this.confirmConversationMode(mode); },
                  })
                  .clip(true)
                  .borderRadius(12)
                }
                if (this.store.bot?.canManageAccess) {
                  BotSharingSection({
                    botId: this.botId, privateChats: this.store.bot!.conversationMode === 'private', store: this.store,
                  })
                }
                this.voiceSection()
                ModelToggleRow({
                  label: t('Reply in short texts'), value: this.store.bot?.replyMode === 'messages',
                  disabled: this.store.pending !== '' || this.store.bot?.canEdit === false,
                  onChange: (value: boolean): void => {
                    void this.saveImmediate('replyMode', value ? 'messages' : 'chat');
                  },
                })
                .clip(true)
                .borderRadius(12)
                if (this.store.bot?.meetingVoiceAvailable) {
                  ModelSectionLabel({ label: t('Allow this bot to speak') })
                  Column() {
                    ModelToggleRow({ label: t('Internal meetings'), value: this.store.bot!.speakInInternalMeetings,
                      disabled: !this.store.bot!.canEdit || this.store.pending !== '',
                      onChange: (value: boolean): void => {
                        void this.saveImmediate('speakInInternalMeetings', value);
                      } })
                    ModelToggleRow({ label: t('External meetings'), value: this.store.bot!.speakInExternalMeetings,
                      disabled: !this.store.bot!.canEdit || this.store.pending !== '',
                      onChange: (value: boolean): void => {
                        void this.saveImmediate('speakInExternalMeetings', value);
                      } })
                  }
                  .width('100%').clip(true).borderRadius(12)
                  Text(t('Enable speech before the bot joins. Internal meetings invite only members of your organization. Pasted links count as external.'))
                    .fontSize(typeScale.secondary.fontSize)
                    .fontColor(appearance.tokens().mutedForeground)
                    .width('100%')
                }
                if (this.store.bot !== null) {
                  ModelSectionLabel({ label: t('Permissions') })
                  Column() {
                    if (this.changedDaily) {
                      ModelToggleRow({ label: t('Daily check-ins on unfinished work'), value: this.store.bot!.dailyCheckIns,
                        disabled: this.store.pending !== '' || !this.store.bot!.canEdit,
                        onChange: (value: boolean): void => { void this.saveImmediate('dailyCheckIns', value); } })
                    }
                    if (this.changedCrossSpace) {
                      ModelToggleRow({ label: t('Allow cross-space bot communication'),
                        value: this.store.bot!.crossSpaceCommunication,
                        disabled: this.store.pending !== '' || !this.store.bot!.canEdit,
                        onChange: (value: boolean): void => {
                          void this.saveImmediate('crossSpaceCommunication', value);
                        } })
                    }
                    ModelToggleRow({ label: t('Manage other bots'), value: this.store.bot!.fleetManagement,
                      disabled: this.store.pending !== '' || !this.store.bot!.canEdit,
                      onChange: (value: boolean): void => { void this.saveImmediate('fleetManagement', value); } })
                  }
                  .width('100%').clip(true).borderRadius(12)
                  Row() {
                    ModelSectionLabel({ label: t('Instructions') }).layoutWeight(1)
                    if (this.store.bot!.instructionHistory.length > 0
                      && this.draft.instructions === this.store.bot!.instructions) {
                      Text('↺')
                        .fontSize(20)
                        .fontColor(appearance.tokens().mutedForeground)
                        .width(44)
                        .height(44)
                        .textAlign(TextAlign.Center)
                        .accessibilityText(t('Instruction history'))
                        .bindMenu(this.historyMenu)
                    }
                  }
                  .width('100%')
                  TextArea({ text: this.draft.instructions, placeholder: t('Instructions') })
                    .width('100%')
                    .height(150)
                    .padding(14)
                    .fontSize(typeScale.body.fontSize)
                    .fontColor(appearance.tokens().foreground)
                    .placeholderColor(appearance.tokens().faintForeground)
                    .backgroundColor(appearance.tokens().card)
                    .borderRadius(12)
                    .accessibilityText(t('Instructions'))
                    .enabled(this.store.bot!.canEdit && this.store.pending !== 'save')
                    .onChange((value: string): void => { this.setInstructions(value); })
                  ModelSectionLabel({ label: t('How other bots see it') })
                  TextArea({ text: this.draft.description, placeholder: t('What this bot is for') })
                    .width('100%')
                    .height(110)
                    .padding(14)
                    .fontSize(typeScale.body.fontSize)
                    .fontColor(appearance.tokens().foreground)
                    .placeholderColor(appearance.tokens().faintForeground)
                    .backgroundColor(appearance.tokens().card)
                    .borderRadius(12)
                    .accessibilityText(t('How other bots see it'))
                    .enabled(this.store.bot!.canEdit && this.store.pending !== 'save')
                    .onChange((value: string): void => { this.setDescription(value); })
                  Column() {
                    ModelSettingsRow({ title: t('Export'), chevron: true,
                      disabled: this.store.pending !== '', onTap: (): void => { void this.exportManifest(); } })
                    ModelSettingsRow({ title: t('Clear conversation'), destructive: true,
                      disabled: this.store.pending !== '', onTap: (): void => { this.confirmClear(); } })
                  }
                  .width('100%')
                  .clip(true)
                  .borderRadius(12)
                }
              }
            }
            .width('100%')
            .padding({ bottom: 32 })
          }
          .layoutWeight(1)
          .width('100%')
          .scrollBar(BarState.Off)
          .align(Alignment.Top)
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20, top: 12 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
    .onShown((): void => { this.onShown(); })
    .bindSheet(this.sheet !== '', this.editSheet(), {
      height: SheetSize.MEDIUM, showClose: true,
      onWillDismiss: (action: DismissSheetAction): void => { this.dismissSheet(action); },
    })
  }
}
