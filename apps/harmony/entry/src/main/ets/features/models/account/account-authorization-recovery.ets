// Hosted-account recovery: the global automatic route, one return after authorization, and the
// failed-run action. UI-independent so the contract and device suites exercise the production rules.
import { normalizeRunError } from '../../chat/run-error-classify';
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

/** Uses the same complete branch order as core; no status-only auth shortcut. */
export function isAuthRunError(details: string): boolean {
  return normalizeRunError(details).kind === 'auth';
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
