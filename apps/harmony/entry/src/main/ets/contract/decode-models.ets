// Model RPC decoders. Every consumed field is guarded at the trust boundary; optional fields stay
// optional so responses from older servers continue to decode. Secrets are never part of these views.
import { asRecord, decodeRows, readBoolean, readNumber, readOptionalText, readString } from './decode';

export interface ModelSettingsView {
  contextWindow?: number;
  maxTokens?: number;
  images?: boolean;
  maxImagesPerPrompt?: number;
  reasoning?: boolean;
  thinkingLevel?: string;
}

/** A saved connection; never carries the API key or custom-header values. */
export interface ModelCredentialView {
  id: string;
  provider: string;
  label: string;
  hasKey: boolean;
  modelId: string | null;
  baseUrl: string | null;
  isDefault?: boolean;
  preserveModelOrder?: boolean;
  preferenceRank?: number;
  preferenceModelId?: string | null;
  displayOnlyModelId?: string;
  contextWindow?: number;
  maxTokens?: number;
  maxImagesPerPrompt?: number;
  headerNames?: string[];
  endpointName?: string;
  apiProtocol?: string;
  accountId?: string;
  gatewayId?: string;
  projectId?: string;
  region?: string;
  zeroDataRetention?: boolean;
  reasoning?: boolean;
  thinkingLevel?: string | null;
  enabledModelIds?: string[];
  modelLabels?: Record<string, string>;
  originalModelNames?: Record<string, string>;
  visionModelIds?: string[];
  defaultReasoningModelIds?: string[];
  modelSettings?: Record<string, ModelSettingsView>;
  modelDefaults?: Record<string, ModelSettingsView>;
  modelThinkingLevels?: Record<string, string[]>;
  authKind?: string;
  reconnectRequired?: boolean;
  signInExpiresAt?: string;
}

export interface ModelRoleChoice {
  provider: string;
  modelId: string;
  credentialId?: string;
  creditOfferingId?: string;
  thinkingLevel?: string | null;
}

export interface ModelRoleView {
  primary: ModelRoleChoice | null;
  backups: ModelRoleChoice[];
  deploymentPrimary?: ModelRoleChoice | null;
  deploymentIncluded?: boolean;
  seesImages?: boolean;
}

export interface MediaModelChoice {
  credentialId: string;
  modelId: string;
}

export interface MediaModelOption extends MediaModelChoice {
  label: string;
  provider: string;
  connectionLabel: string;
}

export interface MediaModelRoleView {
  options: MediaModelOption[];
  selected: MediaModelChoice | null;
  usesMainModel?: boolean;
}

export interface MediaModelsView {
  image: MediaModelRoleView;
  video: MediaModelRoleView;
}

export interface OrganizationModelConnection {
  id: string;
  provider: string;
  modelId: string;
  label: string;
  supportsImages?: boolean;
}

export interface OrganizationModelsView {
  connections: OrganizationModelConnection[];
  selectedId: string | null;
  canManage: boolean;
}

export interface ModelDisconnectPreviewView {
  mainModel: boolean;
  otherChoice: boolean;
  usedBy: string[];
  usedByTotal: number;
}

export interface ModelOAuthBeginView {
  loginId: string;
  provider: string;
  verificationUri: string;
  expiresInSeconds: number;
  mode: string;
  userCode?: string;
}

export interface ModelOAuthCompletionView {
  status: string;
  error?: string;
}

export interface CliModelView {
  id: string;
  label: string;
  thinkingLevels?: string[];
}

export interface CliProbeView {
  models: CliModelView[];
  defaultModelId?: string;
}

export interface ModelProbeView {
  models: string[];
  modelLabels?: Record<string, string>;
}

function optionalBoolean(record: Record<string, Object>, key: string): boolean | null | undefined {
  const value = record[key];
  if (value === undefined || value === null) return null;
  return typeof value === 'boolean' ? value as boolean : undefined;
}

function optionalNumber(record: Record<string, Object>, key: string): number | null | undefined {
  const value = record[key];
  if (value === undefined || value === null) return null;
  return typeof value === 'number' && Number.isSafeInteger(value as number) ? value as number : undefined;
}

function optionalStrings(record: Record<string, Object>, key: string): string[] | null | undefined {
  const raw = record[key];
  if (raw === undefined || raw === null) return null;
  if (!Array.isArray(raw)) return undefined;
  const values: string[] = [];
  for (const item of raw as Object[]) {
    if (typeof item !== 'string') return undefined;
    values.push(item as string);
  }
  return values;
}

function stringMap(value: Object | undefined): Record<string, string> | null | undefined {
  if (value === undefined || value === null) return null;
  const record = asRecord(value);
  if (record === null) return undefined;
  const result: Record<string, string> = {};
  for (const key of Object.keys(record)) {
    const item = record[key];
    if (typeof item !== 'string') return undefined;
    result[key] = item as string;
  }
  return result;
}

function decodeSettings(value: Object | null): ModelSettingsView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const contextWindow = optionalNumber(record, 'contextWindow');
  const maxTokens = optionalNumber(record, 'maxTokens');
  const images = optionalBoolean(record, 'images');
  const maxImagesPerPrompt = optionalNumber(record, 'maxImagesPerPrompt');
  const reasoning = optionalBoolean(record, 'reasoning');
  const thinkingLevel = readOptionalText(record, 'thinkingLevel');
  if (contextWindow === undefined || maxTokens === undefined || images === undefined
    || maxImagesPerPrompt === undefined || reasoning === undefined || thinkingLevel === undefined) {
    return null;
  }
  const result: ModelSettingsView = {};
  if (contextWindow !== null) result.contextWindow = contextWindow;
  if (maxTokens !== null) result.maxTokens = maxTokens;
  if (images !== null) result.images = images;
  if (maxImagesPerPrompt !== null) result.maxImagesPerPrompt = maxImagesPerPrompt;
  if (reasoning !== null) result.reasoning = reasoning;
  if (thinkingLevel !== null) result.thinkingLevel = thinkingLevel;
  return result;
}

function settingsMap(value: Object | undefined): Record<string, ModelSettingsView> | null | undefined {
  if (value === undefined || value === null) return null;
  const record = asRecord(value);
  if (record === null) return undefined;
  const result: Record<string, ModelSettingsView> = {};
  for (const key of Object.keys(record)) {
    const settings = decodeSettings(record[key]);
    if (settings === null) return undefined;
    result[key] = settings;
  }
  return result;
}

function levelsMap(value: Object | undefined): Record<string, string[]> | null | undefined {
  if (value === undefined || value === null) return null;
  const record = asRecord(value);
  if (record === null) return undefined;
  const result: Record<string, string[]> = {};
  for (const key of Object.keys(record)) {
    const raw = record[key];
    if (!Array.isArray(raw)) return undefined;
    const levels: string[] = [];
    for (const item of raw as Object[]) {
      if (typeof item !== 'string') return undefined;
      levels.push(item as string);
    }
    result[key] = levels;
  }
  return result;
}

function assignOptionalCredentialFields(result: ModelCredentialView,
  record: Record<string, Object>): boolean {
  const endpointName = readOptionalText(record, 'endpointName');
  const apiProtocol = readOptionalText(record, 'apiProtocol');
  const accountId = readOptionalText(record, 'accountId');
  const gatewayId = readOptionalText(record, 'gatewayId');
  const projectId = readOptionalText(record, 'projectId');
  const region = readOptionalText(record, 'region');
  const thinkingLevel = readOptionalText(record, 'thinkingLevel');
  const displayOnlyModelId = readOptionalText(record, 'displayOnlyModelId');
  const preferenceModelId = readOptionalText(record, 'preferenceModelId');
  const authKind = readOptionalText(record, 'authKind');
  const signInExpiresAt = readOptionalText(record, 'signInExpiresAt');
  if (endpointName === undefined || apiProtocol === undefined || accountId === undefined
    || gatewayId === undefined || projectId === undefined || region === undefined
    || thinkingLevel === undefined || displayOnlyModelId === undefined
    || preferenceModelId === undefined || authKind === undefined || signInExpiresAt === undefined) {
    return false;
  }
  if (endpointName !== null) result.endpointName = endpointName;
  if (apiProtocol !== null) result.apiProtocol = apiProtocol;
  if (accountId !== null) result.accountId = accountId;
  if (gatewayId !== null) result.gatewayId = gatewayId;
  if (projectId !== null) result.projectId = projectId;
  if (region !== null) result.region = region;
  if (thinkingLevel !== null) result.thinkingLevel = thinkingLevel;
  if (displayOnlyModelId !== null) result.displayOnlyModelId = displayOnlyModelId;
  if (preferenceModelId !== null) result.preferenceModelId = preferenceModelId;
  if (authKind !== null) result.authKind = authKind;
  if (signInExpiresAt !== null) result.signInExpiresAt = signInExpiresAt;
  return true;
}

export function decodeModelCredential(json: Object | null): ModelCredentialView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const id = readString(record, 'id');
  const provider = readString(record, 'provider');
  const label = readString(record, 'label');
  const hasKey = readBoolean(record, 'hasKey');
  const modelId = readOptionalText(record, 'modelId');
  const baseUrl = readOptionalText(record, 'baseUrl');
  if (id === null || !id || provider === null || !provider || label === null || hasKey === null
    || modelId === undefined || baseUrl === undefined) return null;
  const result: ModelCredentialView = {
    id: id, provider: provider, label: label, hasKey: hasKey, modelId: modelId, baseUrl: baseUrl,
  };
  if (!assignOptionalCredentialFields(result, record)) return null;
  const booleans: string[] = ['isDefault', 'preserveModelOrder', 'zeroDataRetention', 'reasoning',
    'reconnectRequired'];
  for (const key of booleans) {
    const value = optionalBoolean(record, key);
    if (value === undefined) return null;
    if (value !== null) {
      if (key === 'isDefault') result.isDefault = value;
      else if (key === 'preserveModelOrder') result.preserveModelOrder = value;
      else if (key === 'zeroDataRetention') result.zeroDataRetention = value;
      else if (key === 'reasoning') result.reasoning = value;
      else result.reconnectRequired = value;
    }
  }
  const numbers: string[] = ['preferenceRank', 'contextWindow', 'maxTokens', 'maxImagesPerPrompt'];
  for (const key of numbers) {
    const value = optionalNumber(record, key);
    if (value === undefined) return null;
    if (value !== null) {
      if (key === 'preferenceRank') result.preferenceRank = value;
      else if (key === 'contextWindow') result.contextWindow = value;
      else if (key === 'maxTokens') result.maxTokens = value;
      else result.maxImagesPerPrompt = value;
    }
  }
  const headerNames = optionalStrings(record, 'headerNames');
  const enabledModelIds = optionalStrings(record, 'enabledModelIds');
  const visionModelIds = optionalStrings(record, 'visionModelIds');
  const defaultReasoningModelIds = optionalStrings(record, 'defaultReasoningModelIds');
  const modelLabels = stringMap(record['modelLabels']);
  const originalModelNames = stringMap(record['originalModelNames']);
  const modelSettings = settingsMap(record['modelSettings']);
  const modelDefaults = settingsMap(record['modelDefaults']);
  const modelThinkingLevels = levelsMap(record['modelThinkingLevels']);
  if (headerNames === undefined || enabledModelIds === undefined || visionModelIds === undefined
    || defaultReasoningModelIds === undefined || modelLabels === undefined
    || originalModelNames === undefined || modelSettings === undefined || modelDefaults === undefined
    || modelThinkingLevels === undefined) return null;
  if (headerNames !== null) result.headerNames = headerNames;
  if (enabledModelIds !== null) result.enabledModelIds = enabledModelIds;
  if (visionModelIds !== null) result.visionModelIds = visionModelIds;
  if (defaultReasoningModelIds !== null) result.defaultReasoningModelIds = defaultReasoningModelIds;
  if (modelLabels !== null) result.modelLabels = modelLabels;
  if (originalModelNames !== null) result.originalModelNames = originalModelNames;
  if (modelSettings !== null) result.modelSettings = modelSettings;
  if (modelDefaults !== null) result.modelDefaults = modelDefaults;
  if (modelThinkingLevels !== null) result.modelThinkingLevels = modelThinkingLevels;
  return result;
}

export function decodeModelCredentials(json: Object | null): ModelCredentialView[] | null {
  return decodeRows(json, decodeModelCredential);
}

export function decodeModelRoleChoice(json: Object | null): ModelRoleChoice | null {
  const record = asRecord(json);
  if (record === null) return null;
  const provider = readString(record, 'provider');
  const modelId = readString(record, 'modelId');
  const credentialId = readOptionalText(record, 'credentialId');
  const creditOfferingId = readOptionalText(record, 'creditOfferingId');
  const thinkingLevel = readOptionalText(record, 'thinkingLevel');
  if (provider === null || !provider || modelId === null || !modelId || credentialId === undefined
    || creditOfferingId === undefined || thinkingLevel === undefined) return null;
  const result: ModelRoleChoice = { provider: provider, modelId: modelId };
  if (credentialId !== null) result.credentialId = credentialId;
  if (creditOfferingId !== null) result.creditOfferingId = creditOfferingId;
  result.thinkingLevel = thinkingLevel;
  return result;
}

export function decodeModelRole(json: Object | null): ModelRoleView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const rawPrimary = record['primary'];
  const primary = rawPrimary === null ? null : decodeModelRoleChoice(rawPrimary);
  const rawBackups = record['backups'];
  if (rawPrimary === undefined || primary === undefined || !Array.isArray(rawBackups)) return null;
  const backups: ModelRoleChoice[] = [];
  for (const item of rawBackups as Object[]) {
    const choice = decodeModelRoleChoice(item);
    if (choice === null) return null;
    backups.push(choice);
  }
  if (rawPrimary !== null && primary === null) return null;
  const result: ModelRoleView = { primary: primary, backups: backups };
  if (record['deploymentPrimary'] !== undefined) {
    const raw = record['deploymentPrimary'];
    const deployment = raw === null ? null : decodeModelRoleChoice(raw);
    if (raw !== null && deployment === null) return null;
    result.deploymentPrimary = deployment;
  }
  const included = optionalBoolean(record, 'deploymentIncluded');
  const seesImages = optionalBoolean(record, 'seesImages');
  if (included === undefined || seesImages === undefined) return null;
  if (included !== null) result.deploymentIncluded = included;
  if (seesImages !== null) result.seesImages = seesImages;
  return result;
}

function decodeMediaChoice(json: Object | null): MediaModelChoice | null {
  const record = asRecord(json);
  if (record === null) return null;
  const credentialId = readString(record, 'credentialId');
  const modelId = readString(record, 'modelId');
  if (credentialId === null || !credentialId || modelId === null || !modelId) return null;
  return { credentialId: credentialId, modelId: modelId };
}

function decodeMediaRole(json: Object | null): MediaModelRoleView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const rawOptions = record['options'];
  if (!Array.isArray(rawOptions)) return null;
  const options: MediaModelOption[] = [];
  for (const item of rawOptions as Object[]) {
    const optionRecord = asRecord(item);
    const choice = decodeMediaChoice(item);
    if (optionRecord === null || choice === null) return null;
    const label = readString(optionRecord, 'label');
    const provider = readString(optionRecord, 'provider');
    const connectionLabel = readString(optionRecord, 'connectionLabel');
    if (label === null || provider === null || connectionLabel === null) return null;
    const option: MediaModelOption = {
      credentialId: choice.credentialId, modelId: choice.modelId,
      label: label, provider: provider, connectionLabel: connectionLabel,
    };
    options.push(option);
  }
  const rawSelected = record['selected'];
  const selected = rawSelected === null ? null : decodeMediaChoice(rawSelected);
  if (rawSelected === undefined || (rawSelected !== null && selected === null)) return null;
  const usesMainModel = optionalBoolean(record, 'usesMainModel');
  if (usesMainModel === undefined) return null;
  const result: MediaModelRoleView = { options: options, selected: selected };
  if (usesMainModel !== null) result.usesMainModel = usesMainModel;
  return result;
}

export function decodeMediaModels(json: Object | null): MediaModelsView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const image = decodeMediaRole(record['image']);
  const video = decodeMediaRole(record['video']);
  if (image === null || video === null) return null;
  return { image: image, video: video };
}

export function decodeOrganizationModels(json: Object | null): OrganizationModelsView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const raw = record['connections'];
  const selectedId = readOptionalText(record, 'selectedId');
  const canManage = readBoolean(record, 'canManage');
  if (!Array.isArray(raw) || selectedId === undefined || canManage === null) return null;
  const connections: OrganizationModelConnection[] = [];
  for (const item of raw as Object[]) {
    const row = asRecord(item);
    if (row === null) return null;
    const id = readString(row, 'id');
    const provider = readString(row, 'provider');
    const modelId = readString(row, 'modelId');
    const label = readString(row, 'label');
    const supportsImages = optionalBoolean(row, 'supportsImages');
    if (id === null || provider === null || modelId === null || label === null
      || supportsImages === undefined) return null;
    const connection: OrganizationModelConnection = {
      id: id, provider: provider, modelId: modelId, label: label,
    };
    if (supportsImages !== null) connection.supportsImages = supportsImages;
    connections.push(connection);
  }
  return { connections: connections, selectedId: selectedId, canManage: canManage };
}

export function decodeDisconnectPreview(json: Object | null): ModelDisconnectPreviewView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const mainModel = readBoolean(record, 'mainModel');
  const otherChoice = readBoolean(record, 'otherChoice');
  const usedBy = optionalStrings(record, 'usedBy');
  const usedByTotal = readNumber(record, 'usedByTotal');
  if (mainModel === null || otherChoice === null || usedBy === null || usedBy === undefined
    || usedByTotal === null || usedByTotal < 0) return null;
  return {
    mainModel: mainModel, otherChoice: otherChoice, usedBy: usedBy, usedByTotal: usedByTotal,
  };
}

export function decodeOAuthBegin(json: Object | null): ModelOAuthBeginView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const loginId = readString(record, 'loginId');
  const provider = readString(record, 'provider');
  const verificationUri = readString(record, 'verificationUri');
  const expiresInSeconds = readNumber(record, 'expiresInSeconds');
  const mode = readString(record, 'mode');
  if (loginId === null || provider === null || verificationUri === null
    || !verificationUri.startsWith('https://') || expiresInSeconds === null
    || !Number.isSafeInteger(expiresInSeconds) || expiresInSeconds <= 0
    || (mode !== 'device-code' && mode !== 'auth-url')) return null;
  const result: ModelOAuthBeginView = {
    loginId: loginId, provider: provider, verificationUri: verificationUri,
    expiresInSeconds: expiresInSeconds, mode: mode,
  };
  if (mode === 'device-code') {
    const userCode = readString(record, 'userCode');
    if (userCode === null || !userCode) return null;
    result.userCode = userCode;
  }
  return result;
}

export function decodeOAuthCompletion(json: Object | null): ModelOAuthCompletionView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const status = readString(record, 'status');
  if (status !== 'pending' && status !== 'ready' && status !== 'error') return null;
  const result: ModelOAuthCompletionView = { status: status };
  if (status === 'error') {
    const message = readString(record, 'error');
    if (message === null) return null;
    result.error = message;
  }
  return result;
}

export function decodeCliProbe(json: Object | null): CliProbeView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const raw = record['models'];
  const defaultModelId = readOptionalText(record, 'defaultModelId');
  if (!Array.isArray(raw) || defaultModelId === undefined) return null;
  const models: CliModelView[] = [];
  for (const item of raw as Object[]) {
    const row = asRecord(item);
    if (row === null) return null;
    const id = readString(row, 'id');
    const label = readString(row, 'label');
    const levels = optionalStrings(row, 'thinkingLevels');
    if (id === null || label === null || levels === undefined) return null;
    const model: CliModelView = { id: id, label: label };
    if (levels !== null) model.thinkingLevels = levels;
    models.push(model);
  }
  const result: CliProbeView = { models: models };
  if (defaultModelId !== null) result.defaultModelId = defaultModelId;
  return result;
}

export function decodeModelProbe(json: Object | null): ModelProbeView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const raw = record['models'];
  if (!Array.isArray(raw)) return null;
  const models: string[] = [];
  for (const item of raw as Object[]) {
    if (typeof item === 'string' && models.indexOf(item as string) < 0) models.push(item as string);
  }
  const labels = stringMap(record['modelLabels']);
  if (labels === undefined) return null;
  const result: ModelProbeView = { models: models };
  if (labels !== null) result.modelLabels = labels;
  return result;
}

/** Compatibility wrapper for the M9 device port test. */
export function decodeProbeModels(json: Object | null): string[] | null {
  const result = decodeModelProbe(json);
  return result === null ? null : result.models;
}

export function decodeStringList(json: Object | null): string[] | null {
  if (json === null || !Array.isArray(json)) return null;
  const result: string[] = [];
  for (const item of json as Object[]) {
    if (typeof item !== 'string') return null;
    result.push(item as string);
  }
  return result;
}

/** Only the composer chip consumes this policy field: a locked model hides the picker. */
export function decodeSpaceModelLock(json: Object | null): boolean | null {
  const record = asRecord(json);
  if (record === null || record['model'] === undefined) return null;
  return record['model'] !== null;
}
