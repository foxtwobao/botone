// Hosted-account recovery: the global automatic route, one return after authorization, and the
// failed-run action. UI-independent so the contract and device suites exercise the production rules.
import { asRecord } from '../../../contract/decode';
import type { ThreadRoute } from '../../chat/thread-route';
import type { ModelAccountConfigView, ModelAccountStatusView } from './model-account-protocol';

export function modelAccountAuthorizationReason(status: ModelAccountStatusView | null): string {
  if (status === null) return '';
  return status.recovery ?? (status.connected ? '' : 'authorization_required');
}

export interface AccountAuthorizationPromptDeps {
  signedIn: () => Promise<boolean>;
  readConfig: () => Promise<ModelAccountConfigView>;
  readStatus: () => Promise<ModelAccountStatusView>;
  currentRoute: () => string;
  sessionKey: () => string;
  open: () => void;
}

const EXCLUDED_ROUTES: string[] = [
  'signIn', 'sso', 'signupSurvey', 'share', 'models', 'modelConnection', 'modelPicker', 'modelAuthorization',
];

/** Same dedupe as Expo: server + session generation + reason; leaving an excluded route retries. */
export class AccountAuthorizationPrompt {
  private prompted: string | null = null;
  private status: ModelAccountStatusView | null = null;
  private statusSession: string = '';
  private attempt: number = 0;
  private readonly deps: AccountAuthorizationPromptDeps;

  constructor(deps: AccountAuthorizationPromptDeps) {
    this.deps = deps;
  }

  cancel(): void {
    this.attempt += 1;
    this.status = null;
  }

  /** The account page shares its fresher status into the same recovery cache. */
  acceptStatus(status: ModelAccountStatusView): boolean {
    this.attempt += 1;
    this.status = status;
    this.statusSession = this.deps.sessionKey();
    return this.present(status, this.statusSession);
  }

  /** Navigation re-evaluates the fetched status without issuing another request. */
  routeChanged(): boolean {
    if (this.status === null || this.statusSession !== this.deps.sessionKey()) return false;
    return this.present(this.status, this.statusSession);
  }

  private present(status: ModelAccountStatusView, session: string): boolean {
    const reason = modelAccountAuthorizationReason(status);
    if (!reason) {
      this.prompted = null;
      return false;
    }
    const key = `${session}:${reason}`;
    if (this.prompted === key) return false;
    const route = this.deps.currentRoute();
    if (route === 'modelAccount') {
      this.prompted = key;
      return false;
    }
    if (EXCLUDED_ROUTES.includes(route)) return false;
    this.prompted = key;
    this.deps.open();
    return true;
  }

  async refresh(): Promise<boolean> {
    const attempt = ++this.attempt;
    const session = this.deps.sessionKey();
    try {
      if (!(await this.deps.signedIn())) {
        this.status = null;
        return false;
      }
      if (attempt !== this.attempt || session !== this.deps.sessionKey()) return false;
      const config = await this.deps.readConfig();
      if (attempt !== this.attempt || session !== this.deps.sessionKey()) return false;
      if (!config.enabled || config.modelAccountOnly !== true) {
        this.status = null;
        return false;
      }
      const status = await this.deps.readStatus();
      if (attempt !== this.attempt || session !== this.deps.sessionKey()) return false;
      this.status = status;
      this.statusSession = session;
      return this.present(status, session);
    } catch (err) {
      return false;
    }
  }
}

export interface AccountAuthorizationReturnActions {
  canGoBack: () => boolean;
  back: () => void;
  home: () => void;
}

/** Initial connected is inert; only a previously needed authorization returns once on success. */
export class AccountAuthorizationReturn {
  private needed: boolean = false;
  private readonly actions: AccountAuthorizationReturnActions;

  constructor(actions: AccountAuthorizationReturnActions) {
    this.actions = actions;
  }

  apply(status: ModelAccountStatusView | null): string {
    if (status === null) return 'none';
    if (modelAccountAuthorizationReason(status)) {
      this.needed = true;
      return 'none';
    }
    if (!status.connected || !this.needed) return 'none';
    this.needed = false;
    if (this.actions.canGoBack()) {
      this.actions.back();
      return 'back';
    }
    this.actions.home();
    return 'home';
  }
}

export type ModelAccountPush = (name: string, param: ThreadRoute) => void;

export function pushModelAccount(push: ModelAccountPush, modelAccountError: string = ''): void {
  const route: ThreadRoute = { botId: '', groupId: '', title: '' };
  if (modelAccountError) route.modelAccountError = modelAccountError;
  push('modelAccount', route);
}

export interface RunErrorPresentation {
  message: string;
  action: string;
  modelAccountError: string;
  managed: boolean;
}

interface ProviderError {
  message: string;
  status?: number;
  signals: string;
}

function record(value: Object | null | undefined): Record<string, Object> {
  return asRecord(value) ?? {};
}

function parseJson(value: string): Object | null {
  try {
    return JSON.parse(value) as Object;
  } catch (err) {
    return null;
  }
}

function diagnostic(value: Object | undefined): string {
  if (value === undefined) return '';
  try {
    return JSON.stringify(value) ?? '';
  } catch (err) {
    return '';
  }
}

function providerError(details: string): ProviderError {
  const trimmed = details.trim();
  const prefix = trimmed.match(/^(?:[^\n():]{1,60} API error \((\d{3})\):\s*|(?:HTTP\s+)?(\d{3})(?:\s*:\s*|\s+|$))/i);
  const body = trimmed.slice(prefix?.[0].length ?? 0);
  const top = record(parseJson(body));
  const error = record(top['error']);
  let payload = Object.keys(error).length > 0 ? error : top;
  const rawMessage = payload['message'];
  let wrapped: Record<string, Object> = {};
  if (typeof rawMessage === 'string') wrapped = record(record(parseJson(rawMessage))['error']);
  if (Object.keys(wrapped).length > 0) payload = wrapped;
  const message = typeof payload['message'] === 'string' ? payload['message'] as string : body;
  let status: number | undefined;
  const candidates: (Object | undefined)[] = [prefix?.[1], prefix?.[2], top['status'], top['code'],
    error['status'], payload['status'], payload['code'], payload['httpCode']];
  for (const candidate of candidates) {
    if (typeof candidate !== 'string' && typeof candidate !== 'number') continue;
    const value = Number(candidate);
    if (Number.isInteger(value) && value >= 100 && value <= 599) {
      status = value;
      break;
    }
  }
  if (status === undefined && /^AccessDeniedException\b/.test(trimmed)) status = 403;
  const metadata = record(payload['metadata'] ?? top['metadata']);
  const signalParts: string[] = [message, diagnostic(metadata), diagnostic(payload['details'])];
  for (const key of ['type', 'code', 'status', 'param']) {
    const value = payload[key];
    if (typeof value === 'string' || typeof value === 'number') signalParts.push(String(value));
  }
  return { message: message, status: status, signals: signalParts.join(' ') };
}

function fallbackPrimary(details: string): string {
  const value = record(parseJson(details.trim()));
  return value['modelFallbackVersion'] === 1 && typeof value['primaryError'] === 'string'
    ? value['primaryError'] as string : '';
}

/** Ports the shared classifier's auth branch and its preceding non-auth branches. */
export function isAuthRunError(details: string): boolean {
  const trimmed = details.trim();
  if (!trimmed) return false;
  const primary = fallbackPrimary(trimmed);
  if (primary) return isAuthRunError(primary);
  if (/^(?:TypeError: )?(?:Headers\.append: "[\s\S]*" is an invalid header value\.|Cannot convert argument to a ByteString because the character at index \d+ has a value of \d+ which is greater than 255\.)$/.test(trimmed)) return true;
  const parsed = providerError(trimmed);
  const signals = parsed.signals;
  if (parsed.status === 409 && /\bendpoint is paused\b/i.test(parsed.message)) return false;
  if (/^(?:Codex error: )?Request blocked\.?$/i.test(parsed.message)) return false;
  const financial = /insufficient[_ ](?:quota|balance)|(?<![a-z])current[_ ]quota|credits?|funds|spend|budget|billing|openrouter_key_limit/i.test(signals);
  if ((parsed.status === 429 || /rate[_ -]limit|too many requests|tokens? per (?:minute|second)|resource[_ ]?exhausted|request limit reached/i.test(signals))
    && (!financial || /\b(?:rpm|tpm)\b/i.test(signals))) return false;
  if (parsed.status === 402
    || /\b(?:daily|weekly|monthly|usage)[\s\S]{0,30}limit|(?<![a-z])current[_ ]quota|\b(?:quota|insufficient[_ ](?:quota|credits?|funds|balance)|credit[_ ]balance|(?:no|out of|more|any) credits?)\b|(?:key|credit|spend|spending|budget|billing)[\s\S]{0,40}(?:limit|exceed|exhaust|insufficient)|(?:limit|insufficient)[\s\S]{0,30}(?:credit|spend|budget)/i.test(signals)) return false;
  if (/context[_ -](?:length|size|window)|maximum context|exceeds the model context|prompt is too long|too many (?:tokens|images)|request too large/i.test(signals)) return false;
  if (parsed.status === 401) return true;
  if ((parsed.status === undefined || parsed.status < 500)
    && /\bpersonal access tokens are not supported\b/i.test(signals)) return true;
  return (parsed.status === 403
    || /(?:invalid|incorrect)[_ -](?:api[_ -])?key|api[_ -]?key[_ -](?:invalid|expired)|authentication_error|\bauthentication token (?:has|is) expired\b|\binvalidated oauth token\b|\bapi key is not scoped to a workspace\b/i.test(signals))
    && /auth|unauthorized|invalid|key/i.test(signals);
}

export function runErrorPresentation(error: string, managedAccount: boolean): RunErrorPresentation {
  if (managedAccount && isAuthRunError(error)) {
    return {
      message: 'Authorize the model account to continue.', action: 'Authorize again',
      modelAccountError: 'authorization_required', managed: true,
    };
  }
  return { message: error, action: '', modelAccountError: '', managed: false };
}
