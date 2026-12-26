// The complete connection-form request rule, ported from core/model-connection-form.ts. Optional
// draft fields keep older M9 callers valid; the B01 store supplies every field the UI exposes.
import type { ModelCatalogEntryView } from '../../contract/decode';
import type { ModelCredentialView } from '../../contract/decode-models';
import type { ModelCredentialRef } from './model-providers';
import { OPENAI_COMPATIBLE_PROVIDER_ID } from './model-providers';
import type { ModelHeaderRow } from './connection/header-rows';
import { modelHeadersInput, validHeaderRows } from './connection/header-rows';
import { clampCatalogThinkingLevel } from './settings/model-settings-form';

export const MODEL_CONNECT_TIMEOUT_MS = 60_000;
export { hideKnownKey } from './connection/secret-mask';

export type ConnectionCredential = ModelCredentialView | ModelCredentialRef;

export interface ConnectionFormDraft {
  enabledModelIds: string[];
  baseUrl: string;
  modelId: string;
  apiKey: string;
  apiProtocol?: string;
  headerRows?: ModelHeaderRow[] | null;
  thinkingLevel?: string | null;
  accountId?: string;
  gatewayId?: string;
  projectId?: string;
  region?: string;
  zeroDataRetention?: boolean;
}

export interface ModelConnectInput {
  provider: string;
  cli?: boolean;
  apiKey?: string;
  accountId?: string;
  gatewayId?: string;
  projectId?: string;
  region?: string;
  zeroDataRetention?: boolean;
  headers?: Record<string, string>;
  baseUrl?: string;
  apiProtocol?: string;
  modelId?: string;
  label: string;
  credentialId: string | null;
  thinkingLevel?: string | null;
  makeDefault: boolean;
  scope: string;
  enabledModelIds?: string[];
}

export interface ModelConnectRequest {
  status: string;
  input?: ModelConnectInput;
  savingWithoutKey?: boolean;
  activeModelId?: string;
}

export interface ConnectRequestInputs {
  form: ConnectionFormDraft;
  selected: ModelCatalogEntryView;
  credential: ConnectionCredential | null;
  credentialId: string | null;
  makeDefault: boolean;
  scope: string;
  settingsOnly?: boolean;
}

const ROUTING_ID = /^[A-Za-z0-9_-]{1,64}$/;

export function modelRoutingId(value: string | undefined): string | undefined {
  const id = value?.trim() ?? '';
  return ROUTING_ID.test(id) ? id : undefined;
}

function routingFieldsForSave(fields: string[] | undefined, form: ConnectionFormDraft,
  existing: ConnectionCredential | null): string[] {
  let result = fields ?? [];
  if (result.includes('projectId') && existing !== null && !existing.projectId && !existing.region
    && !form.projectId?.trim() && (!form.region?.trim() || form.region.trim() === 'global')) {
    result = result.filter((field: string): boolean => field !== 'projectId' && field !== 'region');
  }
  return result;
}

function routingValue(field: string, form: ConnectionFormDraft): string | undefined {
  if (field === 'accountId') return form.accountId;
  if (field === 'gatewayId') return form.gatewayId;
  if (field === 'projectId') return form.projectId;
  return form.region;
}

export function modelRoutingReady(fields: string[] | undefined, form: ConnectionFormDraft,
  existing: ConnectionCredential | null = null): boolean {
  return routingFieldsForSave(fields, form, existing)
    .every((field: string): boolean => modelRoutingId(routingValue(field, form)) !== undefined);
}

export function modelRoutingDirty(form: ConnectionFormDraft,
  existing: ConnectionCredential | null): boolean {
  return (form.accountId?.trim() ?? '') !== (existing?.accountId ?? '')
    || (form.gatewayId?.trim() ?? '') !== (existing?.gatewayId ?? '')
    || (form.projectId?.trim() ?? '') !== (existing?.projectId ?? '')
    || Boolean(form.projectId?.trim()
      && (form.region?.trim() ?? '') !== (existing?.region ?? 'global'));
}

export function dataRetentionDirty(selected: ModelCatalogEntryView, zeroDataRetention: boolean,
  credential: ConnectionCredential | null): boolean {
  return selected.dataRetentionControl === true
    && zeroDataRetention !== (credential?.zeroDataRetention === true);
}

function addRouting(input: ModelConnectInput, selected: ModelCatalogEntryView,
  form: ConnectionFormDraft, credential: ConnectionCredential | null): void {
  for (const field of routingFieldsForSave(selected.routingFields, form, credential)) {
    const value = routingValue(field, form)?.trim() ?? '';
    if (field === 'accountId') input.accountId = value;
    else if (field === 'gatewayId') input.gatewayId = value;
    else if (field === 'projectId') input.projectId = value;
    else if (field === 'region') input.region = value;
  }
}

export function modelConnectRequest(inputs: ConnectRequestInputs): ModelConnectRequest {
  const form = inputs.form;
  const selected = inputs.selected;
  const credential = inputs.credential;
  const compatible = selected.provider === OPENAI_COMPATIBLE_PROVIDER_ID;
  const baseUrl = form.baseUrl.trim();
  const modelId = form.modelId.trim();
  const label = selected.providerName ?? selected.provider;
  if (selected.auth === 'cli') {
    if (!modelId) return { status: 'incomplete' };
    const input: ModelConnectInput = {
      provider: selected.provider, cli: true, modelId: modelId,
      enabledModelIds: form.enabledModelIds.length > 0 ? [...form.enabledModelIds] : [modelId],
      label: label, credentialId: inputs.credentialId,
      makeDefault: inputs.makeDefault, scope: inputs.scope,
    };
    return {
      status: 'ready', input: input, savingWithoutKey: credential !== null, activeModelId: modelId,
    };
  }
  const newKey = inputs.settingsOnly === true ? '' : form.apiKey.trim();
  const savingWithoutKey = !compatible && !newKey;
  const activeModelId = compatible ? modelId : selected.id;
  if (compatible) {
    if (!baseUrl || !modelId) return { status: 'incomplete' };
  } else if (savingWithoutKey) {
    if (credential === null) return { status: 'incomplete' };
  } else if (newKey.length < 8) return { status: 'incomplete' };
  if (!modelRoutingReady(selected.routingFields, form, credential)) return { status: 'incomplete' };
  const input: ModelConnectInput = {
    provider: selected.provider, label: label, credentialId: inputs.credentialId,
    makeDefault: inputs.makeDefault, scope: inputs.scope,
  };
  if (compatible) {
    const rows = form.headerRows === undefined ? null : form.headerRows;
    if (rows !== null && !validHeaderRows(rows)) return { status: 'incomplete' };
    const headers = modelHeadersInput(rows);
    input.baseUrl = baseUrl;
    if (form.apiProtocol !== undefined) input.apiProtocol = form.apiProtocol;
    if (headers !== null) input.headers = headers;
    input.modelId = modelId;
    input.enabledModelIds = form.enabledModelIds.filter((id: string): boolean => id !== modelId);
    if (newKey) input.apiKey = newKey;
    return { status: 'ready', input: input, savingWithoutKey: savingWithoutKey,
      activeModelId: activeModelId };
  }
  if (newKey) input.apiKey = newKey;
  addRouting(input, selected, form, credential);
  if (selected.dataRetentionControl === true) input.zeroDataRetention = form.zeroDataRetention === true;
  input.modelId = selected.id;
  const thinkingLevel = clampCatalogThinkingLevel(form.thinkingLevel, selected.thinkingLevels);
  const modelChanged = (credential?.modelId ?? null) !== (activeModelId || null);
  const storedThinking = credential?.modelId === selected.id ? credential.thinkingLevel ?? null : null;
  if (form.thinkingLevel !== undefined
    && (!savingWithoutKey || modelChanged || (form.thinkingLevel ?? null) !== storedThinking)) {
    input.thinkingLevel = thinkingLevel;
  }
  return { status: 'ready', input: input, savingWithoutKey: savingWithoutKey,
    activeModelId: activeModelId };
}

export function openAiCompatibleConnectReady(baseUrl: string, modelId: string, apiKey: string,
  keyRequired: boolean): boolean {
  return Boolean(baseUrl.trim() && modelId.trim() && (!keyRequired || apiKey.trim()));
}
