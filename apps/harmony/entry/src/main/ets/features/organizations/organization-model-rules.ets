// B13 rules for the organization's shared model keys: which providers are offered and when the
// Add form is complete. Pure ports of i18n/model-provider organizationProviderChoices and the
// contracts OrganizationModelConnectInputSchema the server checks the form with.
import type { ModelCatalogEntryView } from '../../contract/decode';
import { OPENAI_COMPATIBLE_PROVIDER_ID, popularModelProvidersFirst, providerDisplayName } from '../models/model-providers';
import type { ProviderChoice } from '../models/model-providers';

/** The providers an organization admin can add a shared model for, popular ones first. */
export function organizationProviderChoices(catalog: ModelCatalogEntryView[],
  message: (id: string) => string): ProviderChoice[] {
  const providers = new Map<string, ProviderChoice>();
  for (const entry of catalog) {
    if (entry.auth === 'cli') continue;
    let name = providerDisplayName(entry);
    if (entry.auth === 'oauth' && entry.subscriptionName) {
      const id = entry.subscriptionNameId ?? entry.subscriptionName;
      const translated = message(id);
      if (translated !== id) name = translated;
    }
    const choice: ProviderChoice = { id: entry.provider, name: name };
    providers.set(choice.id, choice);
  }
  return popularModelProvidersFirst(Array.from(providers.values()));
}

/** A shared key as the server stores it: trimmed, with a Base URL only for the compatible provider. */
export interface OrganizationModelInput {
  provider: string;
  modelId: string;
  label: string;
  apiKey: string;
  baseUrl: string;
}

const MODEL_ID_MAX = 512;
const LABEL_MAX = 80;
const ORGANIZATION_MODEL_API_KEY_MIN = 8;

/** The trimmed input, or null while the form would be refused (a key under 8 characters, a blank name…). */
export function organizationModelInput(compatible: boolean, provider: string, modelId: string, label: string,
  apiKey: string, baseUrl: string): OrganizationModelInput | null {
  const input: OrganizationModelInput = {
    provider: provider,
    modelId: modelId.trim(),
    label: label.trim(),
    apiKey: apiKey.trim(),
    baseUrl: compatible ? baseUrl.trim() : '',
  };
  const valid = input.provider && input.apiKey.length >= ORGANIZATION_MODEL_API_KEY_MIN
    && input.modelId.length > 0 && input.modelId.length <= MODEL_ID_MAX
    && input.label.length > 0 && input.label.length <= LABEL_MAX
    && (!compatible || input.baseUrl.length > 0);
  return valid ? input : null;
}

/** Whether the chosen provider is the one people address by their own Base URL. */
export function isCompatibleProvider(provider: string): boolean {
  return provider === OPENAI_COMPATIBLE_PROVIDER_ID;
}
