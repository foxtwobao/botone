// B10: what a usage row is called (core billing/usage-model-labels.ts with contracts
// model-backups distinctModelLabels). Usage adds up by provider and model ID, so a name must
// agree across serving connections: a custom connection's own names win, two rows that would
// read alike are told apart by their provider, and the rest are numbered.
import { compatibleModelLabel } from '../../models/connection/model-search';
import { canonicalPiProviderId, OPENAI_COMPATIBLE_PROVIDER_ID } from '../../models/model-providers';
import type { ModelCatalogEntryView } from '../../../contract/decode';
import type { UsageModelIdentityView } from '../../../contract/decode-settings';
import type { ModelCredentialView, MediaModelsView } from '../../../contract/decode-models';

/** Usage aggregates by provider and ID, so a row's key is the pair. */
export function usageModelKey(identity: UsageModelIdentityView): string {
  return JSON.stringify([identity.provider, identity.model]);
}

function visibleModelLabel(label: string): string {
  return label.trim().replace(/\s+/g, ' ');
}

/** Only add routing ids where the server name alone would be ambiguous (contracts model-backups). */
export function distinctModelLabels(ids: string[], labels: Record<string, string>): Record<string, string> {
  const counts: Map<string, number> = new Map();
  for (const id of new Set(ids)) {
    const name: string = visibleModelLabel(compatibleModelLabel(labels, id));
    counts.set(name, (counts.get(name) ?? 0) + 1);
  }
  // The next suffix per visible title, including ids that differ only in whitespace.
  const reserved: Set<string> = new Set(counts.keys());
  const next: Map<string, number> = new Map();
  const allocate = (base: string): string => {
    const key: string = visibleModelLabel(base);
    if (!reserved.has(key)) {
      reserved.add(key);
      return base;
    }
    let suffix: number = next.get(key) ?? 2;
    while (reserved.has(visibleModelLabel(`${base} (${suffix})`))) {
      suffix += 1;
    }
    next.set(key, suffix + 1);
    reserved.add(visibleModelLabel(`${base} (${suffix})`));
    return `${base} (${suffix})`;
  };
  const result: Record<string, string> = {};
  for (const id of Object.keys(labels)) {
    const name: string = labels[id];
    if ((counts.get(visibleModelLabel(name)) ?? 0) < 2) {
      result[id] = name;
      continue;
    }
    result[id] = allocate(`${name} (${id})`);
  }
  return result;
}

/** The names a custom (compatible) connection gave its models, keyed by provider and model ID. */
export function customUsageNames(credentials: ModelCredentialView[] | null): Map<string, string> {
  const names: Map<string, string> = new Map();
  for (const credential of credentials ?? []) {
    if (credential.provider !== OPENAI_COMPATIBLE_PROVIDER_ID) {
      continue;
    }
    const originals: Record<string, string> = {};
    const saved: Record<string, string> = credential.modelLabels ?? {};
    const renamed: Record<string, string> = credential.originalModelNames ?? {};
    for (const key of Object.keys(saved)) {
      originals[key] = saved[key];
    }
    for (const key of Object.keys(renamed)) {
      originals[key] = renamed[key];
    }
    const models: string[] = [];
    if (credential.modelId !== null) {
      models.push(credential.modelId);
    }
    for (const model of credential.enabledModelIds ?? []) {
      models.push(model);
    }
    for (const model of models) {
      if (!model || model === credential.displayOnlyModelId) {
        continue;
      }
      // Two connections naming one model differently leave its ID as the name.
      const name: string = compatibleModelLabel(originals, model);
      names.set(model, names.has(model) && names.get(model) !== name ? model : name);
    }
  }
  const ids: string[] = Array.from(names.keys());
  const named: Record<string, string> = {};
  for (const id of ids) {
    if (names.get(id) !== id) {
      named[id] = names.get(id) ?? id;
    }
  }
  const distinct: Record<string, string> = distinctModelLabels(ids, named);
  const result: Map<string, string> = new Map();
  for (const model of ids) {
    const usage: UsageModelIdentityView = { provider: OPENAI_COMPATIBLE_PROVIDER_ID, model: model };
    result.set(usageModelKey(usage), compatibleModelLabel(distinct, model));
  }
  return result;
}

/** Image and video models have their own catalog, appended to the chat one. */
export function usageModelCatalog(chat: ModelCatalogEntryView[] | null,
  media: MediaModelsView | null): ModelCatalogEntryView[] {
  const catalog: ModelCatalogEntryView[] = [...(chat ?? [])];
  const options = media === null ? [] : [...media.image.options, ...media.video.options];
  for (const option of options) {
    catalog.push({
      provider: option.provider, id: option.modelId, label: option.label, providerName: null,
      recommended: false, auth: null, placeholder: false,
    });
  }
  return catalog;
}

export interface UsageModelLabelView {
  key: string;
  label: string;
  providerLabel: string | null;
}

export interface UsageModelLabelsView {
  options: UsageModelLabelView[];
  byKey: Map<string, UsageModelLabelView>;
  /** A row's name outside the list the labels were built from. */
  labelsFor: (identity: UsageModelIdentityView) => UsageModelLabelView;
}

/** Each usage row's name: its catalog label, or `fallbackLabel` when the catalog does not know it. */
export function usageModelLabels(models: UsageModelIdentityView[], catalog: ModelCatalogEntryView[],
  fallbackLabel: string, customNames: Map<string, string> | null,
  allModelsLabel: string): UsageModelLabelsView {
  const catalogModels: Map<string, ModelCatalogEntryView> = new Map();
  const providerNames: Map<string, string> = new Map();
  for (const entry of catalog) {
    const provider: string = canonicalPiProviderId(entry.provider);
    const identity: UsageModelIdentityView = { provider: provider, model: entry.id };
    const key: string = usageModelKey(identity);
    if (!catalogModels.has(key)) {
      catalogModels.set(key, entry);
    }
    if (entry.providerName && !providerNames.has(provider)) {
      providerNames.set(provider, entry.providerName);
    }
  }
  const labelsFor = (identity: UsageModelIdentityView): UsageModelLabelView => {
    const canonical: string = canonicalPiProviderId(identity.provider);
    const lookup: UsageModelIdentityView = { provider: canonical, model: identity.model };
    const key: string = usageModelKey(lookup);
    const entry: ModelCatalogEntryView | undefined = catalogModels.get(key);
    const custom: string | undefined = customNames === null ? undefined : customNames.get(key);
    const view: UsageModelLabelView = {
      key: usageModelKey(identity),
      label: custom ?? entry?.label ?? fallbackLabel,
      providerLabel: entry?.providerName ?? providerNames.get(canonical) ?? null,
    };
    return view;
  };
  const names: UsageModelLabelView[] = models.map(labelsFor);
  const labelCounts: Map<string, number> = new Map();
  for (const model of names) {
    labelCounts.set(model.label, (labelCounts.get(model.label) ?? 0) + 1);
  }
  // Two rows with one name take their provider's name.
  const candidates: UsageModelLabelView[] = names.map((model): UsageModelLabelView => {
    const shared: boolean = (labelCounts.get(model.label) ?? 0) > 1;
    const view: UsageModelLabelView = {
      key: model.key,
      label: shared && model.providerLabel !== null ? `${model.label} (${model.providerLabel})` : model.label,
      providerLabel: shared ? null : model.providerLabel,
    };
    return view;
  });
  // Reserve the reset option alongside model names as displayed in the filter.
  const titles: Set<string> = new Set(candidates.map((model): string => visibleModelLabel(model.label)));
  const needsReferences: boolean = titles.size < candidates.length || titles.has(visibleModelLabel(allModelsLabel));
  const references: Map<string, number> = new Map();
  candidates.map((model): string => model.key).sort()
    .forEach((key: string, index: number): void => { references.set(key, index + 1); });
  const options: UsageModelLabelView[] = candidates.map((model): UsageModelLabelView => {
    const view: UsageModelLabelView = {
      key: model.key,
      label: needsReferences ? `${references.get(model.key)}. ${model.label}` : model.label,
      providerLabel: model.providerLabel,
    };
    return view;
  });
  const byKey: Map<string, UsageModelLabelView> = new Map();
  for (const option of options) {
    byKey.set(option.key, option);
  }
  const result: UsageModelLabelsView = { options: options, byKey: byKey, labelsFor: labelsFor };
  return result;
}
