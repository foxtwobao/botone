// Ordered model-role rules, ported from contracts/model-backups and core/model-role-settings.
import type { ModelCatalogEntryView } from '../../../contract/decode';
import type { ModelCredentialView, ModelRoleChoice, ModelRoleView } from '../../../contract/decode-models';
import { OPENAI_COMPATIBLE_PROVIDER_ID } from '../model-providers';

export const MAX_MODEL_BACKUPS = 10;

export interface ConnectedBackupOption extends ModelRoleChoice {
  label: string;
  providerName: string;
  connectionName: string;
}

export interface ModelRolePatch {
  primary?: ModelRoleChoice | null;
  backups?: ModelRoleChoice[];
}

export interface ModelRoleOrganizationState {
  selectedId: string | null;
  hiddenPrimaryCount: number;
  showEmptyPrimary: boolean;
  showFallback: boolean;
}

export function copyRoleChoice(choice: ModelRoleChoice): ModelRoleChoice {
  const result: ModelRoleChoice = { provider: choice.provider, modelId: choice.modelId };
  if (choice.credentialId !== undefined) result.credentialId = choice.credentialId;
  if (choice.creditOfferingId !== undefined) result.creditOfferingId = choice.creditOfferingId;
  if (choice.thinkingLevel !== undefined) result.thinkingLevel = choice.thinkingLevel;
  return result;
}

function canonical(provider: string): string {
  return provider === 'azure-openai-responses' ? 'azure' : provider;
}

export function roleConnectionId(choice: ModelRoleChoice): string | undefined {
  return choice.creditOfferingId ? `credits:${choice.creditOfferingId}` : choice.credentialId;
}

export function backupChoiceKey(choice: ModelRoleChoice): string {
  return JSON.stringify([canonical(choice.provider), choice.modelId]);
}

export function modelRoleChoiceKey(choice: ModelRoleChoice): string {
  return JSON.stringify([canonical(choice.provider), choice.modelId, roleConnectionId(choice) ?? null]);
}

export function sameModelRoleChoice(left: ModelRoleChoice, right: ModelRoleChoice): boolean {
  return modelRoleChoiceKey(left) === modelRoleChoiceKey(right);
}

export function canAddModelRoleChoice(choice: ModelRoleChoice, existing: ModelRoleChoice[]): boolean {
  const key = modelRoleChoiceKey(choice);
  const model = backupChoiceKey(choice);
  return !existing.some((item: ModelRoleChoice): boolean => modelRoleChoiceKey(item) === key
    || (roleConnectionId(item) === undefined && backupChoiceKey(item) === model));
}

export function modelRolePrimaryPatch(current: ModelRoleView,
  primary: ModelRoleChoice | null): ModelRolePatch {
  const patch: ModelRolePatch = { primary: primary };
  patch.backups = primary === null ? current.backups.map(copyRoleChoice)
    : current.backups.filter((item: ModelRoleChoice): boolean => !sameModelRoleChoice(item, primary))
      .map(copyRoleChoice);
  return patch;
}

/** Resolve the row against the latest list so a stale pick cannot recreate a removed fallback. */
export function modelRoleFallbackPatch(current: ModelRoleView, target: ModelRoleChoice | null,
  choice: ModelRoleChoice): ModelRolePatch {
  const index = target === null ? current.backups.length
    : current.backups.findIndex((item: ModelRoleChoice): boolean => sameModelRoleChoice(item, target));
  if (index < 0 || (target !== null && sameModelRoleChoice(target, choice))) return {};
  const others = current.backups.filter((_item: ModelRoleChoice, itemIndex: number): boolean =>
    itemIndex !== index);
  const occupied = current.primary === null ? others : [current.primary, ...others];
  if (!canAddModelRoleChoice(choice, occupied)) return {};
  const next = current.backups.map(copyRoleChoice);
  if (target === null) next.push(copyRoleChoice(choice));
  else next[index] = copyRoleChoice(choice);
  return { backups: next };
}

export function modelRoleListPatch(current: ModelRoleView,
  list: ModelRoleChoice[]): ModelRolePatch {
  if (current.primary === null) return { backups: list.map(copyRoleChoice) };
  const primary = list.length > 0 ? list[0] : null;
  const backups = list.slice(1).map(copyRoleChoice);
  if (primary !== null && sameModelRoleChoice(primary, current.primary)) return { backups: backups };
  return { primary: primary, backups: backups };
}

export function modelRoleThinkingPatch(current: ModelRoleView, target: ModelRoleChoice,
  level: string | null): ModelRolePatch {
  const withLevel = (item: ModelRoleChoice): ModelRoleChoice => {
    const next = copyRoleChoice(item);
    if (sameModelRoleChoice(item, target)) next.thinkingLevel = level;
    return next;
  };
  if (current.primary !== null && sameModelRoleChoice(current.primary, target)) {
    return { primary: withLevel(current.primary) };
  }
  return { backups: current.backups.map(withLevel) };
}

export function canMoveModelRoleRow(rows: ModelRoleChoice[], index: number, target: number,
  hiddenPrimaryCount: number, isCliRow: (row: ModelRoleChoice) => boolean): boolean {
  if (target < hiddenPrimaryCount || target >= rows.length || target === index || !rows[index]) {
    return false;
  }
  if (isCliRow(rows[index]) && target > 0) return false;
  if (target === 0 && index > 0 && rows[0] && isCliRow(rows[0])) return false;
  return true;
}

export function withConnectionName(label: string, connection: string): string {
  const open = connection.endsWith(')') ? connection.lastIndexOf(' (', connection.length - 4) : -1;
  const named = open > 0 ? `${connection.slice(0, open)}, ${connection.slice(open + 2, -1)}` : connection;
  return `${label} (${named})`;
}

function providerName(entry: ModelCatalogEntryView, authKind?: string): string {
  const signedIn = entry.auth === 'oauth' || authKind === 'oauth';
  return signedIn && entry.subscriptionName !== undefined ? entry.subscriptionName
    : entry.providerName ?? entry.provider;
}

function connectionDisplayName(credential: ModelCredentialView, maker: string): string {
  const provider = credential.provider === OPENAI_COMPATIBLE_PROVIDER_ID
    ? credential.endpointName ?? maker : maker;
  const label = credential.label.trim();
  const folded = label.toLowerCase();
  if (!label || folded === credential.provider.toLowerCase() || folded === maker.toLowerCase()
    || (credential.provider === OPENAI_COMPATIBLE_PROVIDER_ID && folded === 'openai-compatible')) {
    return provider;
  }
  if (folded.startsWith(provider.toLowerCase())) return label;
  return `${provider} (${label})`;
}

function connectionName(entry: ModelCatalogEntryView, credential: ModelCredentialView | undefined,
  credentials: ModelCredentialView[]): string {
  const maker = providerName(entry, credential?.authKind);
  if (credential === undefined) return maker;
  const siblings = credentials.filter((item: ModelCredentialView): boolean =>
    canonical(item.provider) === canonical(credential.provider));
  if (credential.authKind === 'oauth' && credential.label.includes('@') && siblings.length <= 1) {
    return maker;
  }
  return connectionDisplayName(credential, maker);
}

function compatibleLabel(credential: ModelCredentialView, modelId: string,
  entry: ModelCatalogEntryView | undefined): string {
  if (credential.provider === OPENAI_COMPATIBLE_PROVIDER_ID) {
    const label = credential.modelLabels?.[modelId];
    if (label !== undefined && label) return label;
  }
  return entry !== undefined && !entry.placeholder ? entry.label : modelId;
}

function option(entry: ModelCatalogEntryView, credential: ModelCredentialView | undefined,
  credentials: ModelCredentialView[]): ConnectedBackupOption {
  const result: ConnectedBackupOption = {
    provider: entry.provider, modelId: entry.id, label: entry.label,
    providerName: providerName(entry, credential?.authKind),
    connectionName: connectionName(entry, credential, credentials),
  };
  if (credential !== undefined) result.credentialId = credential.id;
  return result;
}

function duplicateNames(credentials: ModelCredentialView[], maker: string): Record<string, string> {
  const sorted = [...credentials].sort((left: ModelCredentialView, right: ModelCredentialView): number =>
    left.id.localeCompare(right.id));
  const used: string[] = [];
  const result: Record<string, string> = {};
  for (const credential of sorted) {
    const base = connectionDisplayName(credential, maker);
    let name = base;
    let suffix = 2;
    while (used.includes(name.trim().replace(/\s+/g, ' '))) {
      name = `${base} (${suffix})`;
      suffix++;
    }
    used.push(name.trim().replace(/\s+/g, ' '));
    result[credential.id] = name;
  }
  return result;
}

/** Every model a role may choose, pinned to the connection that runs it where appropriate. */
export function connectedBackupOptions(catalog: ModelCatalogEntryView[],
  credentials: ModelCredentialView[], computerUse: boolean, includeCli: boolean): ConnectedBackupOption[] {
  const options: ConnectedBackupOption[] = [];
  const providers: string[] = [];
  for (const entry of catalog) {
    if (entry.provider === OPENAI_COMPATIBLE_PROVIDER_ID || entry.placeholder) continue;
    const provider = canonical(entry.provider);
    if (!providers.includes(provider)) providers.push(provider);
  }
  for (const provider of providers) {
    const models = catalog.filter((entry: ModelCatalogEntryView): boolean =>
      entry.provider !== OPENAI_COMPATIBLE_PROVIDER_ID && !entry.placeholder
      && canonical(entry.provider) === provider);
    const owners = credentials.filter((credential: ModelCredentialView): boolean =>
      canonical(credential.provider) === provider);
    for (const entry of models) {
      if (entry.creditOfferingId === undefined || (computerUse && entry.images === false)) continue;
      const credit = option(entry, undefined, credentials);
      credit.label = entry.offeringLabel ?? entry.label;
      credit.creditOfferingId = entry.creditOfferingId;
      credit.connectionName = 'Rakazo credits';
      options.push(credit);
    }
    if (owners.length === 0) {
      if (!computerUse) {
        for (const entry of models) {
          if (entry.managed === true && entry.creditOfferingId === undefined) {
            options.push(option(entry, undefined, credentials));
          }
        }
      }
      continue;
    }
    for (const owner of owners) {
      for (const entry of models) {
        if (entry.credentialIds === undefined || entry.credentialIds.includes(owner.id)) {
          options.push(option(entry, owner, credentials));
        }
      }
    }
  }
  const compatibleCredentials = credentials.filter((credential: ModelCredentialView): boolean =>
    credential.provider === OPENAI_COMPATIBLE_PROVIDER_ID);
  const compatibleEntry = catalog.find((entry: ModelCatalogEntryView): boolean =>
    entry.provider === OPENAI_COMPATIBLE_PROVIDER_ID);
  const compatibleMaker = compatibleEntry?.providerName ?? OPENAI_COMPATIBLE_PROVIDER_ID;
  const serverNames = duplicateNames(compatibleCredentials, compatibleMaker);
  for (const credential of credentials) {
    const compatible = credential.provider === OPENAI_COMPATIBLE_PROVIDER_ID;
    const cli = credential.authKind === 'cli';
    if (!compatible && (!cli || !includeCli || computerUse)) continue;
    if (cli && !catalog.some((entry: ModelCatalogEntryView): boolean =>
      entry.provider === credential.provider && entry.auth === 'cli')) continue;
    const seen: string[] = [];
    for (const raw of credential.enabledModelIds ?? [credential.modelId ?? '']) {
      const modelId = raw.trim();
      if (!modelId || modelId === credential.displayOnlyModelId || seen.includes(modelId)) continue;
      if (compatible && computerUse && credential.visionModelIds?.includes(modelId) !== true) continue;
      seen.push(modelId);
      const entry = catalog.find((candidate: ModelCatalogEntryView): boolean =>
        candidate.provider === credential.provider
        && (candidate.id === modelId || (cli && candidate.placeholder)));
      const providerEntry = entry ?? catalog.find((candidate: ModelCatalogEntryView): boolean =>
        candidate.provider === credential.provider);
      const maker = providerEntry?.providerName ?? credential.provider;
      const item: ConnectedBackupOption = {
        provider: credential.provider, modelId: modelId,
        label: compatibleLabel(credential, modelId, entry), providerName: maker,
        connectionName: compatible ? serverNames[credential.id] ?? connectionDisplayName(credential, maker)
          : connectionDisplayName(credential, maker), credentialId: credential.id,
      };
      options.push(item);
    }
  }
  return options;
}

export function organizationChoiceKey(connectionId: string): string {
  return `organization:${connectionId}`;
}

export function organizationChoiceId(key: string): string | null {
  return key.startsWith('organization:') ? key.slice('organization:'.length) : null;
}

export function organizationModelsApply(role: string, scope: string,
  overrides: string[] | null): boolean {
  return role === 'main' && (scope === 'space' || (overrides !== null && !overrides.includes('models')));
}

/** Organization selection replaces only the main role's visible primary slot. */
export function modelRoleOrganizationState(role: string, settings: ModelRoleView | null,
  organizationId: string | null): ModelRoleOrganizationState {
  const selectedId = role === 'main' ? organizationId : null;
  return {
    selectedId: selectedId,
    hiddenPrimaryCount: selectedId !== null && settings?.primary != null ? 1 : 0,
    showEmptyPrimary: settings?.primary === null && selectedId === null,
    showFallback: settings?.primary != null || settings?.deploymentPrimary != null
      || selectedId !== null,
  };
}
