// UI-independent model-account policy, routing, recovery and per-model limit rules.
import { url } from '@kit.ArkTS';
import type { ModelCredentialView, ModelSettingsView } from '../../../contract/decode-models';
import type { ModelAccountConfigView, ModelAccountLimitsView,
  ModelAccountStatusView } from './model-account-protocol';
import { MODEL_ACCOUNT_ERROR_CODES } from './model-account-protocol';
import { credentialModelSettings, connectionModels, DEFAULT_MODEL_CONTEXT_WINDOW,
  DEFAULT_MODEL_MAX_TOKENS, DEFAULT_THINKING_LEVEL, MAX_MODEL_CONTEXT_WINDOW,
  MAX_MODEL_MAX_TOKENS } from '../settings/model-settings-form';
import type { ConnectionModelView } from '../settings/model-settings-form';

export interface ModelAccountGuardDecision {
  kind: string;
  spaceId?: string;
}

export interface ModelAccountTargetRequest {
  scope: string;
  spaceId?: string;
}

/** The old route's explicit Space wins; a connection request contributes its Space-scoped target. */
export function modelAccountGuardSpaceId(spaceId: string | undefined,
  request: ModelAccountTargetRequest | undefined): string {
  if (spaceId) return spaceId;
  return request?.scope === 'space' ? request.spaceId ?? '' : '';
}

/** loading / failed / redirect / children, matching useModelAccountRouteGuard. */
export function modelAccountRouteGuard(guarded: boolean, failed: boolean,
  config: ModelAccountConfigView | null, spaceId: string): ModelAccountGuardDecision {
  if (!guarded) return { kind: 'children' };
  if (failed && config === null) return { kind: 'failed' };
  if (config === null) return { kind: 'loading' };
  if (config.modelAccountOnly === true) {
    const decision: ModelAccountGuardDecision = { kind: 'redirect' };
    if (spaceId) decision.spaceId = spaceId;
    return decision;
  }
  return { kind: 'children' };
}

export interface SignedInRouteView {
  path: string;
  next?: string;
}

/** B17 feeds me's two flags and the account-only config; unavailable config keeps upstream routing. */
export function signedInRoute(needsSignupSurvey: boolean, needsModel: boolean,
  modelAccountOnly: boolean): SignedInRouteView {
  if (!needsModel) return { path: needsSignupSurvey ? 'signupSurvey' : 'inbox' };
  if (!modelAccountOnly) return { path: needsSignupSurvey ? 'signupSurvey' : 'inbox' };
  if (needsSignupSurvey) return { path: 'signupSurvey', next: 'models' };
  return { path: 'models' };
}

export function modelAuthorizationRoute(stackSize: number): string {
  return stackSize > 1 ? 'pop' : 'models';
}

export function isModelAuthorizationCallback(target: string): boolean {
  try {
    const parsed = url.URL.parseURL(target);
    return parsed.protocol.toLowerCase() === 'rakazo:' && parsed.host === 'model-authorization'
      && !parsed.username && !parsed.password && (!parsed.pathname || parsed.pathname === '/');
  } catch (err) {
    return false;
  }
}

export function modelAuthorizationError(target: string): string {
  if (!isModelAuthorizationCallback(target)) return 'unavailable';
  try {
    const parsed = url.URL.parseURL(target);
    const code = parsed.params.get('error') ?? '';
    return MODEL_ACCOUNT_ERROR_CODES.includes(code) ? code : '';
  } catch (err) {
    return 'unavailable';
  }
}

export function modelAccountSetupStatus(status: ModelAccountStatusView | null,
  rejected: boolean): ModelAccountStatusView | null {
  if (status === null || !rejected || !status.connected || status.recovery !== undefined) return status;
  const copy: ModelAccountStatusView = {
    enabled: status.enabled, connected: status.connected, recovery: 'authorization_required',
  };
  if (status.credentialId !== undefined) copy.credentialId = status.credentialId;
  if (status.linked !== undefined) copy.linked = status.linked;
  if (status.apiProtocol !== undefined) copy.apiProtocol = status.apiProtocol;
  return copy;
}

export function modelAccountIdentityUnavailable(status: ModelAccountStatusView | null,
  error: string): boolean {
  return status?.linked === false || error === 'link_required';
}

export function modelAccountNeedsSetup(status: ModelAccountStatusView | null,
  error: string): boolean {
  return status === null || !status.connected || status.recovery !== undefined
    || modelAccountIdentityUnavailable(status, error) || error === 'authorization_required';
}

/** The source msgid, translated at the render call site just like mobile's model-account-i18n. */
export function modelAccountMessage(status: ModelAccountStatusView | null, error: string,
  identityError: string): string {
  const identityUnavailable = modelAccountIdentityUnavailable(status, error);
  if (identityError) return identityError;
  if (status?.recovery === 'revocation_unknown') return 'Disconnection pending confirmation.';
  if (error && error !== 'authorization_required' && error !== 'result_unknown' && !identityUnavailable) {
    return 'Model account unavailable';
  }
  if (error === 'result_unknown' || status?.recovery === 'authorization_unknown') {
    return 'Could not confirm authorization. Try again.';
  }
  if (error === 'authorization_required' || status?.recovery === 'authorization_required') {
    return 'Authorize the model account to continue.';
  }
  if (status?.recovery === 'authorization_pending') return 'Authorization incomplete.';
  if (identityUnavailable) return 'Sign in with SSO to use the model account.';
  return error ? 'Model account unavailable' : '';
}

export function modelAccountCanConnect(status: ModelAccountStatusView | null, error: string): boolean {
  if (status === null || modelAccountIdentityUnavailable(status, error)
    || status.recovery === 'revocation_unknown') return false;
  return !status.connected || status.recovery !== undefined || error === 'authorization_required';
}

export function modelAccountConnectAction(status: ModelAccountStatusView | null): string {
  return status?.recovery === 'authorization_unknown' ? 'refresh' : 'connect';
}

export function modelAccountProtocolStatus(status: ModelAccountStatusView, protocol: string): ModelAccountStatusView {
  const next: ModelAccountStatusView = {
    enabled: status.enabled, connected: status.connected, apiProtocol: protocol,
  };
  if (status.credentialId !== undefined) next.credentialId = status.credentialId;
  if (status.linked !== undefined) next.linked = status.linked;
  if (status.recovery !== undefined) next.recovery = status.recovery;
  return next;
}

/** The level a model override stands for, including the older boolean reasoning field. */
export function accountModelThinkingLevel(settings: ModelSettingsView | undefined,
  credential: ModelCredentialView, modelId: string): string | null | undefined {
  const reasoning = settings?.reasoning;
  const thinkingLevel = settings?.thinkingLevel;
  if (thinkingLevel !== undefined) return thinkingLevel;
  if (reasoning === undefined) return undefined;
  if (reasoning === null) return null;
  if (!reasoning) return 'off';
  const defaultOn = credential.reasoning === true
    || credential.defaultReasoningModelIds?.includes(modelId) === true;
  return defaultOn ? null : DEFAULT_THINKING_LEVEL;
}

export interface AccountLimitDraft {
  id: string;
  context: string;
  output: string;
  thinkingLevel: string | null;
  initialThinkingLevel: string | null;
}

export function accountLimitModels(credential: ModelCredentialView): ConnectionModelView[] {
  return connectionModels(credential, []);
}

export function accountLimitDraft(credential: ModelCredentialView, id: string): AccountLimitDraft | null {
  const model = accountLimitModels(credential).find((entry: ConnectionModelView): boolean => entry.id === id);
  if (model === undefined) return null;
  const settings = credentialModelSettings(credential, id);
  const thinkingLevel = accountModelThinkingLevel(credential.modelSettings?.[id], credential, id) ?? null;
  const draft: AccountLimitDraft = {
    id: id,
    context: settings.contextWindow !== undefined ? String(settings.contextWindow) : '',
    output: settings.maxTokens !== undefined ? String(settings.maxTokens) : '',
    thinkingLevel: thinkingLevel,
    initialThinkingLevel: thinkingLevel,
  };
  return draft;
}

function wholeNumber(value: string, maximum: number): number | undefined {
  const parsed = Number(value);
  return Number.isInteger(parsed) && parsed >= 1 && parsed <= maximum ? parsed : undefined;
}

/** Null follows the connection; undefined leaves the saved level alone. */
export function parseAccountModelLimits(context: string, output: string,
  thinkingLevel?: string | null): ModelAccountLimitsView | null {
  const trimmedContext = context.trim();
  const trimmedOutput = output.trim();
  const contextWindow = wholeNumber(trimmedContext, MAX_MODEL_CONTEXT_WINDOW);
  const maxTokens = wholeNumber(trimmedOutput, MAX_MODEL_MAX_TOKENS);
  if ((trimmedContext && contextWindow === undefined) || (trimmedOutput && maxTokens === undefined)) return null;
  const effectiveOutput = maxTokens ?? DEFAULT_MODEL_MAX_TOKENS;
  const effectiveContext = contextWindow ?? DEFAULT_MODEL_CONTEXT_WINDOW;
  if (effectiveOutput >= effectiveContext) return null;
  if (thinkingLevel !== undefined && thinkingLevel !== null
    && !['off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'].includes(thinkingLevel)) return null;
  const limits: ModelAccountLimitsView = {};
  if (contextWindow !== undefined) limits.contextWindow = contextWindow;
  if (maxTokens !== undefined) limits.maxTokens = maxTokens;
  if (thinkingLevel !== undefined) limits.thinkingLevel = thinkingLevel;
  return limits;
}

export function accountLimitsForDraft(draft: AccountLimitDraft): ModelAccountLimitsView | null {
  return parseAccountModelLimits(draft.context, draft.output,
    draft.thinkingLevel === draft.initialThinkingLevel ? undefined : draft.thinkingLevel);
}

export function canResetAccountLimits(credential: ModelCredentialView, id: string): boolean {
  const settings = credential.modelSettings?.[id];
  return settings !== undefined && (Boolean(settings.contextWindow) || Boolean(settings.maxTokens)
    || settings.reasoning !== undefined || settings.thinkingLevel !== undefined);
}
