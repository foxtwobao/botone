// Search, enabled ticks and manual-id rules for an OpenAI-compatible endpoint.
import type { ModelCredentialView } from '../../../contract/decode-models';
import { normalizeOpenAiCompatibleBaseUrl } from '../compatible-url';
export { compatibleModelLabel, filterCompatibleModels } from './model-search';

export function compatibleModelRows(savedIds: string[], enabledIds: string[],
  probedIds: string[]): string[] {
  const rows: string[] = [];
  for (const id of [...savedIds, ...enabledIds, ...probedIds]) {
    if (!rows.includes(id)) rows.push(id);
  }
  return rows;
}

export function toggleEnabledModelId(enabledIds: string[], id: string, enabled: boolean): string[] {
  if (enabled) return enabledIds.includes(id) ? [...enabledIds] : [...enabledIds, id];
  return enabledIds.filter((entry: string): boolean => entry !== id);
}

export function offersFoundModels(rows: string[], modelId: string, typing: boolean): boolean {
  return rows.length > 0 && !typing && (!modelId || rows.includes(modelId));
}

export function isUnlistedCompatibleModel(modelId: string, models: string[]): boolean {
  const id = modelId.trim();
  return Boolean(id && models.length > 0 && !models.includes(id));
}

export function sameCompatibleModelEndpoint(previous: string, next: string): boolean {
  if (previous.trim() === next.trim()) return true;
  const oldUrl = normalizeOpenAiCompatibleBaseUrl(previous);
  const newUrl = normalizeOpenAiCompatibleBaseUrl(next);
  return oldUrl.ok && newUrl.ok && oldUrl.url === newUrl.url;
}

export function savedCompatibleModelIds(credential: ModelCredentialView | null,
  baseUrl: string): string[] {
  if (credential?.enabledModelIds === undefined
    || !sameCompatibleModelEndpoint(credential.baseUrl ?? '', baseUrl)) return [];
  return [...credential.enabledModelIds];
}

export function modelSearchShow(rows: number): boolean {
  return rows >= 6;
}
