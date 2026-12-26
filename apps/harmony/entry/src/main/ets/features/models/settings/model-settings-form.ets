// Per-model settings rules, ported from packages/core/src/models/model-settings-form.ts. Pure and
// UI-free so vitest and Hypium exercise the exact decisions the ArkUI form renders.
import type { ModelCatalogEntryView } from '../../../contract/decode';
import type { ModelCredentialView, ModelSettingsView } from '../../../contract/decode-models';
import { OPENAI_COMPATIBLE_PROVIDER_ID } from '../model-providers';

export const MAX_MODEL_CONTEXT_WINDOW = 2_147_483_647;
export const MAX_MODEL_MAX_TOKENS = MAX_MODEL_CONTEXT_WINDOW;
export const DEFAULT_MODEL_CONTEXT_WINDOW = 262_144;
export const DEFAULT_MODEL_MAX_TOKENS = 4_096;
export const DEFAULT_THINKING_LEVEL = 'medium';
const COMPATIBLE_LEVELS: string[] = ['minimal', 'low', 'medium', 'high', 'xhigh', 'max'];
const ALL_LEVELS: string[] = ['off', ...COMPATIBLE_LEVELS];

export interface ModelSettingsFields {
  contextWindow: string;
  maxTokens: string;
  images: boolean;
  maxImagesPerPrompt: string;
  thinkingLevel: string;
}

export interface ModelSettingsDefaults {
  contextWindow?: number;
  maxTokens?: number;
}

export interface ModelSettingsRequest {
  status: string;
  field?: string;
  settings?: ModelSettingsView;
}

export interface ConnectionModelView {
  id: string;
  label: string;
  hasSettings: boolean;
}

export function copyModelSettings(settings: ModelSettingsView | undefined): ModelSettingsView {
  const result: ModelSettingsView = {};
  if (settings === undefined) return result;
  if (settings.contextWindow !== undefined) result.contextWindow = settings.contextWindow;
  if (settings.maxTokens !== undefined) result.maxTokens = settings.maxTokens;
  if (settings.images !== undefined) result.images = settings.images;
  if (settings.maxImagesPerPrompt !== undefined) result.maxImagesPerPrompt = settings.maxImagesPerPrompt;
  if (settings.reasoning !== undefined) result.reasoning = settings.reasoning;
  if (settings.thinkingLevel !== undefined) result.thinkingLevel = settings.thinkingLevel;
  return result;
}

function canonical(provider: string): string {
  return provider === 'azure-openai-responses' ? 'azure' : provider;
}

export function catalogEntryFor(catalog: ModelCatalogEntryView[], provider: string,
  modelId: string): ModelCatalogEntryView | undefined {
  return catalog.find((entry: ModelCatalogEntryView): boolean =>
    canonical(entry.provider) === canonical(provider) && entry.id === modelId);
}

export function modelCapabilitiesConfigurable(provider: string,
  entry: ModelCatalogEntryView | undefined): boolean {
  return provider === OPENAI_COMPATIBLE_PROVIDER_ID || entry === undefined || entry.live === true;
}

export function modelHasOwnSettings(credential: ModelCredentialView, modelId: string): boolean {
  const own = credential.modelSettings?.[modelId];
  return own !== undefined && Object.keys(own).length > 0;
}

function savedModelSettings(credential: ModelCredentialView, modelId: string): ModelSettingsView {
  const own = credential.modelSettings?.[modelId];
  const catalogReasoning = credential.defaultReasoningModelIds?.includes(modelId) === true;
  if (own !== undefined) {
    const result = copyModelSettings(own);
    if (catalogReasoning && result.reasoning === undefined) result.reasoning = true;
    return result;
  }
  const compatible = credential.provider === OPENAI_COMPATIBLE_PROVIDER_ID;
  const result: ModelSettingsView = {};
  if (credential.maxTokens !== undefined) result.maxTokens = credential.maxTokens;
  if (credential.contextWindow !== undefined) result.contextWindow = credential.contextWindow;
  if (compatible && (catalogReasoning || credential.reasoning === true)) result.reasoning = true;
  if (compatible && credential.visionModelIds?.includes(modelId) === true) result.images = true;
  if (compatible && credential.maxImagesPerPrompt !== undefined) {
    result.maxImagesPerPrompt = credential.maxImagesPerPrompt;
  }
  return result;
}

function ownThinkingLevels(credential: ModelCredentialView | undefined,
  modelId: string | null): string[] | undefined {
  if (credential?.modelThinkingLevels === undefined || modelId === null) return undefined;
  const map = credential.modelThinkingLevels;
  if (Object.keys(map).indexOf(modelId) < 0) return undefined;
  return map[modelId];
}

export function credentialModelSettings(credential: ModelCredentialView,
  modelId: string): ModelSettingsView {
  const saved = savedModelSettings(credential, modelId);
  const runs = credential.modelDefaults?.[modelId];
  const result: ModelSettingsView = {};
  if (runs?.images !== undefined) result.images = runs.images;
  if (runs?.reasoning !== undefined) result.reasoning = runs.reasoning;
  else if ((ownThinkingLevels(credential, modelId)?.length ?? 0) > 0) result.reasoning = true;
  const merged = copyModelSettings(result);
  if (saved.contextWindow !== undefined) merged.contextWindow = saved.contextWindow;
  if (saved.maxTokens !== undefined) merged.maxTokens = saved.maxTokens;
  if (saved.images !== undefined) merged.images = saved.images;
  if (saved.maxImagesPerPrompt !== undefined) merged.maxImagesPerPrompt = saved.maxImagesPerPrompt;
  if (saved.reasoning !== undefined) merged.reasoning = saved.reasoning;
  if (saved.thinkingLevel !== undefined) merged.thinkingLevel = saved.thinkingLevel;
  return merged;
}

export function compatibleThinkingLevels(apiProtocol: string | undefined): string[] {
  return apiProtocol === 'anthropic-messages'
    ? COMPATIBLE_LEVELS.filter((level: string): boolean => level !== 'xhigh' && level !== 'max')
    : [...COMPATIBLE_LEVELS];
}

export function clampCatalogThinkingLevel(level: string | null | undefined,
  supported: string[] | undefined): string | null {
  if (level === undefined || level === null || level === '' || level === 'off') return null;
  if (supported === undefined) return level;
  const available = supported.filter((entry: string): boolean => entry !== 'off');
  if (available.length === 0) return null;
  if (available.includes(level)) return level;
  const requested = ALL_LEVELS.indexOf(level);
  if (requested < 0) return null;
  for (let index = requested; index < ALL_LEVELS.length; index++) {
    const candidate = ALL_LEVELS[index];
    if (candidate !== 'off' && available.includes(candidate)) return candidate;
  }
  for (let index = requested - 1; index >= 0; index--) {
    const candidate = ALL_LEVELS[index];
    if (candidate !== 'off' && available.includes(candidate)) return candidate;
  }
  return null;
}

export function modelThinkingLevels(credential: ModelCredentialView | undefined,
  entry: ModelCatalogEntryView | undefined, modelId: string | null): string[] {
  if (credential !== undefined && modelId !== null && entry?.defaultCapabilities !== undefined) {
    const reasoning = credentialModelSettings(credential, modelId).reasoning
      ?? entry.defaultCapabilities.reasoning;
    return reasoning === true ? [...(entry.defaultCapabilities.thinkingLevels ?? [])] : ['off'];
  }
  const probed = ownThinkingLevels(credential, modelId);
  if (probed !== undefined && probed.length > 0) return [...probed];
  if (credential?.provider !== OPENAI_COMPATIBLE_PROVIDER_ID || modelId === null) {
    return [...(entry?.thinkingLevels ?? [])];
  }
  return credentialModelSettings(credential, modelId).reasoning === true
    ? compatibleThinkingLevels(credential.apiProtocol) : [];
}

export function modelSettingsThinkingLevels(credential: ModelCredentialView,
  entry: ModelCatalogEntryView | undefined, modelId: string): string[] {
  const probed = ownThinkingLevels(credential, modelId);
  const levels = entry?.defaultCapabilities?.thinkingLevels ?? entry?.thinkingLevels ?? probed
    ?? compatibleThinkingLevels(credential.apiProtocol);
  return ['off', ...levels.filter((level: string): boolean => level !== 'off')];
}

export function modelDefaultThinkingLevel(credential: ModelCredentialView | undefined,
  modelId: string | null, levels?: string[]): string {
  const own = credential !== undefined && modelId !== null
    ? credentialModelSettings(credential, modelId) : undefined;
  let level = own?.thinkingLevel ?? null;
  if (level === null && credential !== undefined && modelId !== null
    && credential.modelId === modelId) level = credential.thinkingLevel ?? null;
  level = level ?? DEFAULT_THINKING_LEVEL;
  return clampCatalogThinkingLevel(level, levels) ?? level;
}

export function modelSettingsDefaults(provider: string, entry: ModelCatalogEntryView | undefined,
  runs: ModelSettingsView | undefined): ModelSettingsDefaults {
  if (provider === OPENAI_COMPATIBLE_PROVIDER_ID) {
    const result: ModelSettingsDefaults = {
      contextWindow: runs?.contextWindow ?? DEFAULT_MODEL_CONTEXT_WINDOW,
      maxTokens: runs?.maxTokens ?? DEFAULT_MODEL_MAX_TOKENS,
    };
    return result;
  }
  const result: ModelSettingsDefaults = {};
  if (entry?.contextWindow !== undefined) result.contextWindow = entry.contextWindow;
  if (entry?.maxTokens !== undefined) result.maxTokens = entry.maxTokens;
  return result;
}

export function modelSettingsFields(settings: ModelSettingsView,
  entry: ModelCatalogEntryView | undefined, level: string, levels: string[]): ModelSettingsFields {
  const reasoning = settings.reasoning ?? entry?.defaultCapabilities?.reasoning ?? entry?.reasoning
    ?? false;
  const clamped = clampCatalogThinkingLevel(settings.thinkingLevel ?? level, levels);
  return {
    contextWindow: settings.contextWindow !== undefined ? String(settings.contextWindow) : '',
    maxTokens: settings.maxTokens !== undefined ? String(settings.maxTokens) : '',
    images: settings.images ?? entry?.defaultCapabilities?.images ?? entry?.images ?? false,
    maxImagesPerPrompt: settings.maxImagesPerPrompt !== undefined
      ? String(settings.maxImagesPerPrompt) : '',
    thinkingLevel: reasoning && clamped !== null ? clamped : 'off',
  };
}

function wholeNumber(value: string, maximum: number): number | undefined {
  const parsed = Number(value);
  return Number.isInteger(parsed) && parsed >= 1 && parsed <= maximum ? parsed : undefined;
}

function outputLeavesRoom(maxTokens: number | undefined, contextWindow: number | undefined): boolean {
  return maxTokens === undefined || contextWindow === undefined || maxTokens < contextWindow;
}

export function modelSettingsRequest(fields: ModelSettingsFields, provider: string,
  entry: ModelCatalogEntryView | undefined, runs: ModelSettingsView | undefined,
  followedThinkingLevel?: string): ModelSettingsRequest {
  const settings: ModelSettingsView = {};
  if (fields.contextWindow.trim()) {
    const context = wholeNumber(fields.contextWindow.trim(), MAX_MODEL_CONTEXT_WINDOW);
    if (context === undefined) return { status: 'invalid', field: 'contextWindow' };
    settings.contextWindow = context;
  }
  if (fields.maxTokens.trim()) {
    const output = wholeNumber(fields.maxTokens.trim(), MAX_MODEL_MAX_TOKENS);
    if (output === undefined) return { status: 'invalid', field: 'maxTokens' };
    settings.maxTokens = output;
  }
  const defaults = modelSettingsDefaults(provider, entry, runs);
  if ((settings.maxTokens !== undefined || settings.contextWindow !== undefined)
    && !outputLeavesRoom(settings.maxTokens ?? defaults.maxTokens,
      settings.contextWindow ?? defaults.contextWindow)) {
    return { status: 'invalid', field: 'outputRoom' };
  }
  if (modelCapabilitiesConfigurable(provider, entry)) {
    settings.images = fields.images;
    settings.reasoning = fields.thinkingLevel !== 'off';
    if (settings.reasoning && fields.thinkingLevel !== followedThinkingLevel) {
      settings.thinkingLevel = fields.thinkingLevel;
    }
  }
  if (fields.images && fields.maxImagesPerPrompt.trim()) {
    const images = wholeNumber(fields.maxImagesPerPrompt.trim(), 1000);
    if (images === undefined) return { status: 'invalid', field: 'maxImagesPerPrompt' };
    settings.maxImagesPerPrompt = images;
  }
  return { status: 'ready', settings: settings };
}

export function modelSettingsEditable(credential: ModelCredentialView,
  entry: ModelCatalogEntryView | undefined, modelId: string): boolean {
  return credential.provider === OPENAI_COMPATIBLE_PROVIDER_ID || entry?.live === true
    || modelHasOwnSettings(credential, modelId) || credential.maxTokens !== undefined
    || credential.contextWindow !== undefined;
}

function compatibleModelLabel(credential: ModelCredentialView, modelId: string): string {
  return credential.modelLabels?.[modelId] || modelId;
}

export function connectionServesModel(credential: ModelCredentialView,
  catalog: ModelCatalogEntryView[], modelId: string): boolean {
  if (credential.provider === OPENAI_COMPATIBLE_PROVIDER_ID || credential.authKind === 'cli') {
    return (credential.enabledModelIds ?? (credential.modelId !== null ? [credential.modelId] : []))
      .includes(modelId);
  }
  return catalog.some((entry: ModelCatalogEntryView): boolean =>
    canonical(entry.provider) === canonical(credential.provider) && entry.id === modelId
    && !entry.placeholder
    && (entry.credentialIds === undefined || entry.credentialIds.includes(credential.id)));
}

export function connectionModels(credential: ModelCredentialView,
  catalog: ModelCatalogEntryView[]): ConnectionModelView[] {
  let models: ConnectionModelView[] = [];
  if (credential.provider === OPENAI_COMPATIBLE_PROVIDER_ID || credential.authKind === 'cli') {
    const ids = credential.enabledModelIds ?? (credential.modelId !== null ? [credential.modelId] : []);
    models = ids.map((id: string): ConnectionModelView => ({
      id: id, label: compatibleModelLabel(credential, id),
      hasSettings: modelHasOwnSettings(credential, id),
    }));
  } else {
    models = catalog.filter((entry: ModelCatalogEntryView): boolean =>
      canonical(entry.provider) === canonical(credential.provider) && !entry.placeholder
      && (entry.credentialIds === undefined || entry.credentialIds.includes(credential.id))
      && modelSettingsEditable(credential, entry, entry.id))
      .map((entry: ModelCatalogEntryView): ConnectionModelView => ({
        id: entry.id, label: entry.label, hasSettings: modelHasOwnSettings(credential, entry.id),
      }));
  }
  return [...models.filter((model: ConnectionModelView): boolean => model.hasSettings),
    ...models.filter((model: ConnectionModelView): boolean => !model.hasSettings)];
}
