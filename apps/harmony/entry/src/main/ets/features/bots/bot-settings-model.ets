// Bot-settings model draft projection and picker navigation. Selection never writes RPC; the
// owner applies the returned patch to its form draft and saves with the rest of the settings.
import { t } from '../../i18n/i18n';
import type { BotView, MeView, ModelCatalogEntryView } from '../../contract/decode';
import type { ModelCredentialView } from '../../contract/decode-models';
import type { BotDetailsView, SpacePolicyView } from '../../contract/decode-bots';
import { botModelPick, botModelState } from '../models/chat/chat-model-rules';
import type { BotModelState, ChatModelChoice } from '../models/chat/chat-model-rules';
import { openModelConnection, openModelPicker } from '../models/model-navigation';
import type { ModelPickerSelection } from '../models/model-navigation';
import type { ThreadRoute } from '../chat/thread-route';
import { thinkingLevelLabel } from '../models/ui/model-controls';
import type { ModelMenuChoice } from '../models/ui/model-controls';
import type { BotSettingsDraft } from './bot-settings-rules';

export function botSettingsModelState(bot: BotDetailsView | null, draft: BotSettingsDraft,
  credentials: ModelCredentialView[], catalog: ModelCatalogEntryView[], me: MeView | null): BotModelState | null {
  if (bot === null) return null;
  const copy: BotView = {
    id: bot.id, name: bot.name, color: bot.color, pinned: bot.pinned, unread: bot.unread,
    preview: bot.preview, status: bot.status, updatedAt: bot.updatedAt,
    snoozedUntil: bot.snoozedUntil, autoSpeak: bot.autoSpeak,
    modelProvider: draft.modelProvider, modelId: draft.modelId,
    modelCredentialId: draft.modelCredentialId, thinkingLevel: draft.thinkingLevel,
  };
  return botModelState(credentials, catalog, me, copy);
}

export function botModelValue(state: BotModelState | null): string {
  const selected = state?.choices.find((choice: ChatModelChoice): boolean => choice.key === state.shownKey);
  return selected?.label ?? state?.selectedName ?? t('Choose a model');
}

export function botThinkingValue(draft: BotSettingsDraft, state: BotModelState | null): string {
  return draft.thinkingLevel ?? state?.defaultThinkingLevel ?? '';
}

export function botThinkingChoices(state: BotModelState | null): ModelMenuChoice[] {
  return (state?.thinkingLevels ?? []).map((level: string): ModelMenuChoice => ({
    key: level, label: thinkingLevelLabel(level),
  }));
}

export function lockedBotModelLabel(policy: SpacePolicyView | null, catalog: ModelCatalogEntryView[]): string {
  if (policy === null) return '';
  const entry = catalog.find((candidate: ModelCatalogEntryView): boolean =>
    candidate.provider === policy.provider && candidate.id === policy.modelId);
  return entry?.label ?? policy.modelId;
}

export interface BotModelOpenOptions {
  stack: NavPathStack;
  botId: string;
  spaceId: string;
  botName: string;
  state: BotModelState;
  me: MeView | null;
  credentialCount: number;
  onDraft: (provider: string | null, modelId: string | null, credentialId: string | null) => void;
}

export function openBotModel(options: BotModelOpenOptions): void {
  const state = options.state;
  const select = (choice: ChatModelChoice): ModelPickerSelection => {
    if (choice.connect === true) {
      const provider = choice.provider ?? choice.key.slice('connect:'.length);
      if (!provider) return { close: true };
      const connectionRequestId = openModelConnection({
        provider: provider, credentialId: null,
        makeDefault: (options.me?.needsModel === true || options.me?.starterCredits === true)
          && options.credentialCount === 0,
        scope: 'account', returnOnSaved: true,
      });
      return { close: true, connectionRequestId: connectionRequestId };
    }
    const picked = state.pickedModelKey(choice.key);
    if (picked === undefined) return { close: true };
    const patch = botModelPick(picked);
    options.onDraft(patch.modelProvider, patch.modelId, patch.modelCredentialId);
    return { close: true };
  };
  const connectChoices: ChatModelChoice[] = state.connectableCliProviders.map(
    (provider): ChatModelChoice => ({
      key: `connect:${provider.provider}`, label: provider.label, provider: provider.provider, connect: true,
    }));
  const requestId = openModelPicker({
    title: t('Model'), selectedKey: state.shownKey, choices: state.choices,
    connectChoices: connectChoices, onSelect: select,
  });
  const route: ThreadRoute = {
    botId: options.botId, groupId: '', title: options.botName, spaceId: options.spaceId || undefined,
    requestId: requestId,
  };
  options.stack.pushPathByName('botModel', route);
}
