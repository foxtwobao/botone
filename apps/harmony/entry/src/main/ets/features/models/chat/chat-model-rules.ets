// Chat-level model override and composer-chip rules, ported from core/bots/bot-model.ts. A model
// pick always clears thinkingLevel so the new model's own default applies.
import type { BotView, MeView, ModelCatalogEntryView } from '../../../contract/decode';
import type { ModelCredentialView } from '../../../contract/decode-models';
import { OPENAI_COMPATIBLE_PROVIDER_ID } from '../model-providers';
import { modelDefaultThinkingLevel, modelThinkingLevels } from '../settings/model-settings-form';

export interface ChatModelChoice {
  key: string;
  label: string;
  title?: string;
  provider?: string;
  modelId?: string;
  credentialId?: string;
  providerLabel?: string;
  detail?: string;
  modelLabel?: string;
  images?: boolean;
  connect?: boolean;
  preserveModelOrder?: boolean;
}

export interface CollapsedChatModelChoices {
  visible: ChatModelChoice[];
  collapsedProviders: string[];
}

export interface BotModelPatch {
  modelProvider: string | null;
  modelId: string | null;
  modelCredentialId: string | null;
  thinkingLevel: string | null;
}

export interface BotModelState {
  choices: ChatModelChoice[];
  shownKey: string;
  selectedName?: string;
  thinkingLevels: string[];
  defaultThinkingLevel: string;
  nothingConnected: boolean;
  connectableCliProviders: ProviderChoiceView[];
  pickedModelKey: (key: string) => string | undefined;
  savedThinkingLevel: (level: string) => string | null;
}

export interface ProviderChoiceView {
  provider: string;
  label: string;
  signInCommand?: string;
}

interface StoredChatModel {
  provider: string;
  modelId: string;
  credentialId: string | null | undefined;
}

function canonical(provider: string): string {
  return provider === 'azure-openai-responses' ? 'azure' : provider;
}

export function modelOptionKey(provider: string, modelId: string,
  credentialId?: string | null): string {
  return `${canonical(provider)}${credentialId ? `@${credentialId}` : ''}::${modelId}`;
}

export function parseModelOptionKey(key: string): BotModelPatch | null {
  const separator = key.indexOf('::');
  if (separator <= 0) return null;
  const left = key.slice(0, separator).split('@');
  return {
    modelProvider: canonical(left[0] ?? ''), modelId: key.slice(separator + 2),
    modelCredentialId: left.length > 1 && left[1] ? left[1] : null, thinkingLevel: null,
  };
}

export function botModelKey(bot: BotView): string {
  return bot.modelProvider && bot.modelId
    ? modelOptionKey(bot.modelProvider, bot.modelId, bot.modelCredentialId) : '';
}

/** The exact bots/update model fields. The empty key restores following the Space default. */
export function botModelPick(key: string): BotModelPatch {
  if (!key) return { modelProvider: null, modelId: null, modelCredentialId: null, thinkingLevel: null };
  const parsed = parseModelOptionKey(key);
  return parsed ?? { modelProvider: null, modelId: null, modelCredentialId: null, thinkingLevel: null };
}

function catalogEntry(catalog: ModelCatalogEntryView[], provider: string | null | undefined,
  modelId: string | null | undefined): ModelCatalogEntryView | undefined {
  if (!provider || !modelId) return undefined;
  return catalog.find((entry: ModelCatalogEntryView): boolean =>
    canonical(entry.provider) === canonical(provider) && entry.id === modelId);
}

function credentialLabel(credential: ModelCredentialView,
  entry: ModelCatalogEntryView | undefined): string {
  const provider = entry?.providerName ?? credential.provider;
  if (!credential.label || credential.label === credential.provider || credential.label === provider) {
    return provider;
  }
  return credential.label.startsWith(provider) ? credential.label : `${provider} (${credential.label})`;
}

function modelLabel(credential: ModelCredentialView, modelId: string,
  entry: ModelCatalogEntryView | undefined): string {
  if (credential.provider === OPENAI_COMPATIBLE_PROVIDER_ID) {
    const label = credential.modelLabels?.[modelId];
    if (label) return label;
  }
  return entry?.label ?? modelId;
}

function withConnection(label: string, connection: string): string {
  return `${label} (${connection})`;
}

function connectedChoices(credentials: ModelCredentialView[],
  catalog: ModelCatalogEntryView[]): ChatModelChoice[] {
  const choices: ChatModelChoice[] = [];
  const seen: string[] = [];
  const add = (choice: ChatModelChoice, preserveModelOrder?: boolean): void => {
    if (!seen.includes(choice.key)) {
      if (preserveModelOrder === true) choice.preserveModelOrder = true;
      seen.push(choice.key);
      choices.push(choice);
    }
  };
  for (const credential of credentials) {
    const providerCount = credentials.filter((item: ModelCredentialView): boolean =>
      canonical(item.provider) === canonical(credential.provider)).length;
    const byConnection = providerCount > 1;
    const entries = catalog.filter((entry: ModelCatalogEntryView): boolean =>
      canonical(entry.provider) === canonical(credential.provider) && !entry.placeholder
      && (!byConnection || entry.credentialIds === undefined
        || entry.credentialIds.includes(credential.id)));
    const enabled = (credential.enabledModelIds ?? []).filter((id: string): boolean => !!id.trim());
    const raw = credential.modelId?.trim() ?? '';
    const ids: string[] = [];
    if (enabled.length > 0) {
      for (const id of enabled) if (!ids.includes(id)) ids.push(id);
    } else if ((credential.provider === OPENAI_COMPATIBLE_PROVIDER_ID || credential.authKind === 'cli')
      && raw) ids.push(raw);
    if (ids.length > 0) {
      for (const id of ids) {
        if (id === credential.displayOnlyModelId) continue;
        const entry = catalogEntry(entries, credential.provider, id);
        const label = modelLabel(credential, id, entry);
        const connection = credentialLabel(credential, entry ?? entries[0]);
        const choice: ChatModelChoice = {
          key: modelOptionKey(credential.provider, id, byConnection ? credential.id : null),
          label: withConnection(label, connection), title: label, modelLabel: label,
          provider: credential.provider, modelId: id, providerLabel: connection,
        };
        if (byConnection) choice.credentialId = credential.id;
        if (credential.provider === OPENAI_COMPATIBLE_PROVIDER_ID) {
          const own = credential.modelSettings?.[id]?.images;
          const known = entry?.images;
          const served = credential.visionModelIds?.includes(id);
          const images = served ?? own ?? known;
          if (images !== undefined) choice.images = images;
        }
        add(choice, credential.preserveModelOrder);
      }
      continue;
    }
    if (raw && !catalogEntry(entries, credential.provider, raw)) {
      const connection = credentialLabel(credential, entries[0]);
      const label = modelLabel(credential, raw, undefined);
      const custom: ChatModelChoice = {
        key: modelOptionKey(credential.provider, raw, byConnection ? credential.id : null),
        label: withConnection(label, connection), title: label, modelLabel: label,
        provider: credential.provider, modelId: raw, providerLabel: connection,
      };
      if (byConnection) custom.credentialId = credential.id;
      add(custom, credential.preserveModelOrder);
      continue;
    }
    for (const entry of entries) {
      const connection = credentialLabel(credential, entry);
      const choice: ChatModelChoice = {
        key: modelOptionKey(entry.provider, entry.id, byConnection ? credential.id : null),
        label: withConnection(entry.label, connection), title: entry.label, modelLabel: entry.label,
        provider: entry.provider, modelId: entry.id, providerLabel: connection,
      };
      if (byConnection) choice.credentialId = credential.id;
      if (entry.images !== undefined) choice.images = entry.images;
      add(choice);
    }
  }
  for (const entry of catalog) {
    if (entry.managed !== true || entry.placeholder) continue;
    add({
      key: modelOptionKey(entry.provider, entry.id), label: entry.label, title: entry.label,
      modelLabel: entry.label, provider: entry.provider, modelId: entry.id,
      providerLabel: entry.providerName ?? entry.provider, images: entry.images,
    });
  }
  return choices;
}

function rowKey(choices: ChatModelChoice[], credentials: ModelCredentialView[], provider: string,
  modelId: string, credentialId?: string | null): string {
  const pinned = modelOptionKey(provider, modelId, credentialId);
  if (choices.some((choice: ChatModelChoice): boolean => choice.key === pinned)) return pinned;
  const plain = modelOptionKey(provider, modelId);
  if (choices.some((choice: ChatModelChoice): boolean => choice.key === plain)) return plain;
  const serving = credentials.find((credential: ModelCredentialView): boolean =>
    canonical(credential.provider) === canonical(provider)
    && (credential.modelId === modelId || credential.enabledModelIds?.includes(modelId) === true));
  if (serving !== undefined) {
    const served = modelOptionKey(provider, modelId, serving.id);
    if (choices.some((choice: ChatModelChoice): boolean => choice.key === served)) return served;
  }
  return choices.find((choice: ChatModelChoice): boolean =>
    canonical(choice.provider ?? '') === canonical(provider) && choice.modelId === modelId)?.key ?? plain;
}

function shortName(label: string | undefined): string | undefined {
  if (label === undefined) return undefined;
  const match = label.match(/^[^:]+: (.+)$/);
  return match?.[1] ?? label;
}

function currentCredential(credentials: ModelCredentialView[], provider: string | null,
  modelId: string | null, credentialId: string | null | undefined): ModelCredentialView | undefined {
  if (credentialId) return credentials.find((entry: ModelCredentialView): boolean => entry.id === credentialId);
  if (!provider || !modelId) return undefined;
  return credentials.find((entry: ModelCredentialView): boolean =>
    canonical(entry.provider) === canonical(provider)
    && (entry.modelId === modelId || entry.enabledModelIds?.includes(modelId) === true));
}

export function botModelState(credentials: ModelCredentialView[], catalog: ModelCatalogEntryView[],
  me: MeView | null, bot: BotView): BotModelState {
  const connected = connectedChoices(credentials, catalog);
  const stored: StoredChatModel | null = bot.modelProvider && bot.modelId
    ? { provider: bot.modelProvider, modelId: bot.modelId, credentialId: bot.modelCredentialId } : null;
  const selectedModelKey = stored === null ? ''
    : modelOptionKey(stored.provider, stored.modelId, stored.credentialId);
  const selectedRowKey = stored === null ? ''
    : rowKey(connected, credentials, stored.provider, stored.modelId, stored.credentialId);
  const defaultEntry = catalogEntry(catalog, me?.defaultProvider, me?.defaultModel);
  const defaultModelKey = me?.defaultProvider && me.defaultModel
    ? rowKey(connected, credentials, me.defaultProvider, me.defaultModel, me.defaultCredentialId) : '';
  const shownKey = selectedRowKey || defaultModelKey;
  const choices = [...connected];
  if (defaultModelKey && !choices.some((choice: ChatModelChoice): boolean => choice.key === defaultModelKey)) {
    choices.unshift({
      key: defaultModelKey, label: defaultEntry?.label ?? me?.defaultModel ?? '',
      title: defaultEntry?.label, modelLabel: defaultEntry?.label,
      provider: me?.defaultProvider ?? undefined, modelId: me?.defaultModel ?? undefined,
      images: defaultEntry?.images,
    });
  }
  if (shownKey && !choices.some((choice: ChatModelChoice): boolean => choice.key === shownKey)) {
    choices.unshift({ key: shownKey, label: stored?.modelId ?? '', modelId: stored?.modelId,
      provider: stored?.provider });
  }
  const shown = choices.find((choice: ChatModelChoice): boolean => choice.key === shownKey);
  const provider = stored?.provider ?? me?.defaultProvider ?? null;
  const modelId = stored?.modelId ?? me?.defaultModel ?? null;
  const entry = catalogEntry(catalog, provider, modelId);
  const credential = currentCredential(credentials, provider, modelId,
    stored?.credentialId ?? me?.defaultCredentialId);
  const onLevels = modelThinkingLevels(credential, entry, modelId)
    .filter((level: string): boolean => level !== 'off');
  const defaultThinking = modelDefaultThinkingLevel(credential, modelId, onLevels);
  const levels = onLevels.length > 0 && defaultThinking === 'off' ? ['off', ...onLevels] : onLevels;
  const cliProviders: ProviderChoiceView[] = [];
  for (const item of catalog) {
    if (item.auth !== 'cli' || cliProviders.some((p: ProviderChoiceView): boolean =>
      p.provider === item.provider) || credentials.some((c: ModelCredentialView): boolean =>
      c.provider === item.provider)) continue;
    const choice: ProviderChoiceView = {
      provider: item.provider, label: item.providerName ?? item.label,
    };
    if (item.cliSignInCommand !== undefined) choice.signInCommand = item.cliSignInCommand;
    cliProviders.push(choice);
  }
  const picked = (key: string): string | undefined => {
    if (stored !== null && key === selectedRowKey) return undefined;
    if (stored === null && key === defaultModelKey) return undefined;
    const saved = key === defaultModelKey ? '' : key;
    return saved === selectedModelKey ? undefined : saved;
  };
  return {
    choices: choices, shownKey: shownKey,
    selectedName: shortName(shown?.modelLabel ?? shown?.label) ?? shortName(defaultEntry?.label),
    thinkingLevels: levels, defaultThinkingLevel: defaultThinking,
    nothingConnected: connected.length === 0, connectableCliProviders: cliProviders,
    pickedModelKey: picked,
    savedThinkingLevel: (level: string): string | null => level === defaultThinking ? null : level,
  };
}

interface ModelRelease {
  family: string;
  version: number[];
  tagged: boolean;
  date: number[];
}

function isYear(part: number): boolean {
  return part >= 1990 && part <= 2099;
}

function compareNumbers(left: number[], right: number[]): number {
  const length = Math.max(left.length, right.length);
  for (let index = 0; index < length; index++) {
    const difference = (left[index] ?? -1) - (right[index] ?? -1);
    if (difference) return difference;
  }
  return 0;
}

function compareReleases(left: ModelRelease, right: ModelRelease): number {
  return compareNumbers(left.version, right.version) || Number(right.tagged) - Number(left.tagged)
    || Number(!left.date.length) - Number(!right.date.length) || compareNumbers(left.date, right.date);
}

/** The same family, version, release-tag and date parsing as the shared model picker. */
function modelRelease(choice: ChatModelChoice): ModelRelease {
  const id = (choice.modelId ?? '').toLowerCase();
  const vendor = id.slice(0, id.lastIndexOf('/') + 1);
  const local = id.slice(vendor.length);
  const tagAt = local.indexOf(':');
  const name = tagAt >= 0 ? local.slice(0, tagAt) : local;
  const tag = tagAt >= 0 ? local.slice(tagAt + 1) : '';
  const words: string[] = [];
  const version: number[] = [];
  const date: number[] = [];
  let tagged = false;
  const parts = name.match(/\d+(?:\.\d+)?[a-z][a-z\d]*|[a-z]+|\d+/g) ?? [];
  let wordAfterVersion = false;
  for (let index = 0; index < parts.length; index++) {
    const part = parts[index];
    if (!/^\d+$/.test(part)) {
      if (part === 'latest' || part === 'preview' || part === 'exp') tagged = true;
      else words.push(part);
      if (version.length) wordAfterVersion = true;
    } else if (date.length || part.length >= 4 || /^0\d/.test(part) || wordAfterVersion
      || (/^20\d\d$/.test(parts[index + 1] ?? '') && !/^\d+$/.test(parts[index + 2] ?? ''))) {
      date.push(Number(part));
    } else {
      version.push(Number(part));
    }
  }
  return {
    family: `${choice.provider ?? ''}:${choice.providerLabel ?? ''}:${vendor}${words.join('-')}:${tag}`,
    version: version, tagged: tagged,
    date: [...date.filter(isYear), ...date.filter((part: number): boolean => !isYear(part))],
  };
}

function modelProviderSection(choice: ChatModelChoice): string {
  return choice.providerLabel ?? '';
}

/** Older releases stay behind one Show more row per provider, except the model already in use. */
export function collapseChatModelChoices(choices: ChatModelChoice[], selectedKey: string,
  expandedProviders: string[]): CollapsedChatModelChoices {
  const releases: (ModelRelease | null)[] = choices.map((choice: ChatModelChoice): ModelRelease | null =>
    choice.preserveModelOrder === true || !choice.modelId || !modelProviderSection(choice)
      ? null : modelRelease(choice));
  const newest: ChatModelChoice[] = [];
  const newestReleases: ModelRelease[] = [];
  for (let index = 0; index < choices.length; index++) {
    const release = releases[index];
    if (release === null) continue;
    const current = newestReleases.findIndex((item: ModelRelease): boolean =>
      item.family === release.family);
    if (current < 0) {
      newest.push(choices[index]);
      newestReleases.push(release);
    } else if (compareReleases(release, newestReleases[current]) > 0) {
      newest[current] = choices[index];
      newestReleases[current] = release;
    }
  }
  const visible: ChatModelChoice[] = [];
  const collapsedProviders: string[] = [];
  for (let index = 0; index < choices.length; index++) {
    const choice = choices[index];
    const release = releases[index];
    const provider = modelProviderSection(choice);
    const newestIndex = release === null ? -1 : newestReleases.findIndex((item: ModelRelease): boolean =>
      item.family === release.family);
    if (release === null || expandedProviders.includes(provider) || newest[newestIndex] === choice
      || choice.key === selectedKey) {
      visible.push(choice);
    } else if (!collapsedProviders.includes(provider)) {
      collapsedProviders.push(provider);
    }
  }
  return { visible: visible, collapsedProviders: collapsedProviders };
}

export function filterChatModelChoices(choices: ChatModelChoice[], query: string): ChatModelChoice[] {
  const terms = query.trim().toLowerCase().split(/\s+/).filter((term: string): boolean => !!term);
  if (terms.length === 0) return [...choices];
  return choices.filter((choice: ChatModelChoice): boolean => {
    const text = `${choice.label} ${choice.modelId ?? ''} ${choice.provider ?? ''} ${choice.provider
      ? choice.providerLabel ?? '' : ''}`.toLowerCase();
    return terms.every((term: string): boolean => text.includes(term));
  });
}

export function composerModelPickerEnabled(account: boolean | null | undefined,
  device: boolean): boolean {
  return account ?? device;
}
