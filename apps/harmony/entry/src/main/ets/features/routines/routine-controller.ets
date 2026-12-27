// B05 RPC controllers. Views subscribe and repaint through revision; every request is pinned to the
// route's Space by the injected sender. No timers or polling: focus, signals and explicit retries.
import { errorText } from '../../net/errors';
import { foreground } from '../../realtime/foreground';
import { subscribeSpaceChange } from '../../realtime/roster';
import { t } from '../../i18n/i18n';
import {
  decodeAccountEmail,
  decodeBotEmail,
  decodeClaimedEmailAddress,
  decodeMessagingInstallations,
  decodeMessagingStatus,
  decodeRoutine,
  decodeRoutineHistory,
  decodeRoutineTestRun,
  decodeRoutines,
  decodeWebhookReady,
} from '../../contract/decode-routines';
import type {
  BotEmailView,
  MessagingStatusView,
  RoutineHistoryView,
  RoutineRunView,
  RoutineTestRunView,
  RoutineView,
} from '../../contract/decode-routines';
import type { IntegrationSend } from '../integrations/catalog/integration-transport';
import {
  botChatApps,
  chatConnections,
  mergeRoutineRunPages,
  routineHistoryPage,
  routineActiveCopy,
  routineMessagingApp,
  routineSaveRequest,
} from './routine-rules';
import type { MobileRoutineDraft } from './routine-rules';

export interface RoutinesState {
  routines: RoutineView[];
  loading: boolean;
  loaded: boolean;
  error: string;
  readSinceShown: boolean;
  failedSinceShown: boolean;
  pendingActive: string[];
  deleting: boolean;
  running: boolean;
  actionError: string;
  email: BotEmailView | null;
  ownerDomain: string;
  messagingApp: string;
  chatApps: string[];
  auxiliaryError: string;
}

export interface RoutineSaveResult {
  ok: boolean;
  created: boolean;
  unchanged: boolean;
  error: string;
  routine: RoutineView | null;
}

export class RoutinesController {
  private state: RoutinesState = {
    routines: [], loading: false, loaded: false, error: '', readSinceShown: false,
    failedSinceShown: false, pendingActive: [], deleting: false, running: false, actionError: '',
    email: null, ownerDomain: '', messagingApp: '', chatApps: [], auxiliaryError: '',
  };
  private send: IntegrationSend;
  private botId: string;
  private request: number = 0;
  private auxiliaryRequest: number = 0;
  private listGeneration: number = 0;
  private writesInFlight: number = 0;
  private readInFlight: boolean = false;
  private reloadPending: boolean = false;
  private listeners: Set<() => void> = new Set();
  private offChange: (() => void) | null = null;
  private offForeground: (() => void) | null = null;

  constructor(send: IntegrationSend, botId: string) {
    this.send = send;
    this.botId = botId;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  private publish(): void {
    for (const listener of this.listeners) listener();
  }

  private patch(patch: Partial<RoutinesState>): void {
    if (patch.routines !== undefined) this.state.routines = patch.routines;
    if (patch.loading !== undefined) this.state.loading = patch.loading;
    if (patch.loaded !== undefined) this.state.loaded = patch.loaded;
    if (patch.error !== undefined) this.state.error = patch.error;
    if (patch.readSinceShown !== undefined) this.state.readSinceShown = patch.readSinceShown;
    if (patch.failedSinceShown !== undefined) this.state.failedSinceShown = patch.failedSinceShown;
    if (patch.pendingActive !== undefined) this.state.pendingActive = patch.pendingActive;
    if (patch.deleting !== undefined) this.state.deleting = patch.deleting;
    if (patch.running !== undefined) this.state.running = patch.running;
    if (patch.actionError !== undefined) this.state.actionError = patch.actionError;
    if (patch.email !== undefined) this.state.email = patch.email;
    if (patch.ownerDomain !== undefined) this.state.ownerDomain = patch.ownerDomain;
    if (patch.messagingApp !== undefined) this.state.messagingApp = patch.messagingApp;
    if (patch.chatApps !== undefined) this.state.chatApps = patch.chatApps;
    if (patch.auxiliaryError !== undefined) this.state.auxiliaryError = patch.auxiliaryError;
    this.publish();
  }

  snapshot(): RoutinesState {
    return this.state;
  }

  start(): void {
    if (this.offChange === null) {
      this.offChange = subscribeSpaceChange((kind: string): void => {
        if (kind === 'routines') void this.load();
      });
    }
    if (this.offForeground === null) {
      this.offForeground = foreground.subscribe((active: boolean): void => {
        if (active) void this.load();
      });
    }
  }

  cancel(): void {
    this.request += 1;
    this.auxiliaryRequest += 1;
    this.listGeneration += 1;
    this.readInFlight = false;
    this.patch({ loading: false });
    this.offChange?.();
    this.offChange = null;
    this.offForeground?.();
    this.offForeground = null;
  }

  private beginWrite(): void {
    if (this.readInFlight) this.reloadPending = true;
    this.writesInFlight += 1;
    this.request += 1;
    this.listGeneration += 1;
    this.readInFlight = false;
    this.patch({ loading: false });
  }

  private endWrite(): void {
    this.writesInFlight -= 1;
    this.listGeneration += 1;
    if (this.writesInFlight > 0 || !this.reloadPending) return;
    this.reloadPending = false;
    void this.load();
  }

  async load(): Promise<boolean> {
    if (!this.botId) return false;
    if (this.writesInFlight > 0) {
      this.reloadPending = true;
      return false;
    }
    const request = ++this.request;
    const generation = this.listGeneration;
    this.readInFlight = true;
    this.patch({ loading: true, error: '' });
    const input: Record<string, Object> = {};
    input['botId'] = this.botId;
    try {
      const routines = decodeRoutines(await this.send('routines/list', input));
      if (request !== this.request || generation !== this.listGeneration || this.writesInFlight > 0) return false;
      this.readInFlight = false;
      if (routines === null) throw new Error(t('Something went wrong. Try again.'));
      this.patch({
        routines: routines, loading: false, loaded: true, readSinceShown: true, failedSinceShown: false,
      });
      return true;
    } catch (error) {
      if (request !== this.request || generation !== this.listGeneration || this.writesInFlight > 0) return false;
      this.readInFlight = false;
      this.patch({
        loading: false, error: errorText(error, t('Could not load routines')), failedSinceShown: true,
      });
      return false;
    }
  }

  async loadAuxiliary(): Promise<boolean> {
    const request = ++this.auxiliaryRequest;
    this.patch({ auxiliaryError: '' });
    const botInput: Record<string, Object> = {};
    botInput['botId'] = this.botId;
    const empty: Record<string, Object> = {};
    try {
      const values = await Promise.all([
        this.send('bots/emailAddress', botInput),
        this.send('me', empty),
        this.send('messaging/status', empty),
        this.send('messaging/installations/list', empty),
      ]);
      if (request !== this.auxiliaryRequest) return false;
      const email = decodeBotEmail(values[0]);
      const ownerDomain = decodeAccountEmail(values[1]) ?? '';
      const messaging = decodeMessagingStatus(values[2]);
      const installations = decodeMessagingInstallations(values[3]);
      if (messaging === null || installations === null) throw new Error(t('Something went wrong. Try again.'));
      const connections = chatConnections(messaging, installations);
      this.patch({
        email: email,
        ownerDomain: ownerDomain,
        messagingApp: routineMessagingApp(this.botId, messaging.identities),
        chatApps: botChatApps(this.botId, connections, messaging.providers),
      });
      return true;
    } catch (error) {
      if (request !== this.auxiliaryRequest) return false;
      this.patch({ auxiliaryError: errorText(error, t('Could not load routine')) });
      return false;
    }
  }

  routine(id: string): RoutineView | null {
    return this.state.routines.find((routine: RoutineView): boolean => routine.id === id) ?? null;
  }

  clearActionError(): void {
    this.patch({ actionError: '' });
  }

  async setActive(routine: RoutineView, active: boolean): Promise<boolean> {
    if (this.state.pendingActive.includes(routine.id)) return false;
    const before = routine.active;
    this.beginWrite();
    this.patch({
      pendingActive: [...this.state.pendingActive, routine.id], actionError: '',
      routines: this.state.routines.map((row: RoutineView): RoutineView =>
        row.id === routine.id ? routineActiveCopy(row, active) : row),
    });
    const body: Record<string, Object> = {};
    body['routineId'] = routine.id;
    body['active'] = active;
    try {
      const saved = decodeRoutine(await this.send('routines/update', body));
      if (saved === null) throw new Error(t('Something went wrong. Try again.'));
      this.patch({
        routines: this.state.routines.map((row: RoutineView): RoutineView => row.id === saved.id ? saved : row),
      });
      return true;
    } catch (error) {
      this.patch({
        routines: this.state.routines.map((row: RoutineView): RoutineView =>
          row.id === routine.id ? routineActiveCopy(row, before) : row),
        actionError: errorText(error, t('Could not update routine')),
      });
      return false;
    } finally {
      this.patch({ pendingActive: this.state.pendingActive.filter((id: string): boolean => id !== routine.id) });
      this.endWrite();
    }
  }

  async save(draft: MobileRoutineDraft, base: RoutineView | null,
    copyOf: RoutineView | null, deviceZone: string): Promise<RoutineSaveResult> {
    const request = routineSaveRequest(draft, base, this.botId, deviceZone, copyOf);
    if (request.kind === 'error') {
      return { ok: false, created: false, unchanged: false, error: request.error, routine: null };
    }
    if (request.kind === 'unchanged' || request.body === null) {
      return { ok: true, created: false, unchanged: true, error: '', routine: base };
    }
    this.patch({ actionError: '' });
    this.beginWrite();
    try {
      if (draft.webhookEnabled === true && base?.webhookEnabled !== true) {
        const input: Record<string, Object> = {};
        input['botId'] = this.botId;
        if (!decodeWebhookReady(await this.send('bots/ensureWebhookSecret', input))) {
          throw new Error(t('Something went wrong. Try again.'));
        }
      }
      const input = JSON.parse(JSON.stringify(request.body)) as Record<string, Object>;
      const procedure = request.kind === 'create' ? 'routines/create' : 'routines/update';
      const saved = decodeRoutine(await this.send(procedure, input));
      if (saved === null) throw new Error(t('Something went wrong. Try again.'));
      const routines = request.kind === 'create' ? [...this.state.routines, saved]
        : this.state.routines.map((row: RoutineView): RoutineView => row.id === saved.id ? saved : row);
      this.patch({ routines: routines });
      return { ok: true, created: request.kind === 'create', unchanged: false, error: '', routine: saved };
    } catch (error) {
      const message = errorText(error, t('Could not save routine'));
      this.patch({ actionError: message });
      return { ok: false, created: false, unchanged: false, error: message, routine: null };
    } finally {
      this.endWrite();
    }
  }

  async remove(routineId: string): Promise<boolean> {
    if (this.state.deleting) return false;
    this.beginWrite();
    this.patch({ deleting: true, actionError: '' });
    const input: Record<string, Object> = {};
    input['routineId'] = routineId;
    try {
      await this.send('routines/remove', input);
      this.patch({ routines: this.state.routines.filter((routine: RoutineView): boolean => routine.id !== routineId) });
      return true;
    } catch (error) {
      this.patch({ actionError: errorText(error, t('Could not delete routine')) });
      return false;
    } finally {
      this.patch({ deleting: false });
      this.endWrite();
    }
  }

  async claimEmailAddress(name: string): Promise<string> {
    const email = this.state.email;
    if (email === null) throw new Error(t('Something went wrong. Try again.'));
    const input: Record<string, Object> = {};
    input['botId'] = this.botId;
    input['name'] = name;
    const address = decodeClaimedEmailAddress(await this.send('bots/claimEmailAddress', input));
    if (!address) throw new Error(t('Something went wrong. Try again.'));
    // A read that started before the claim must not make the claimed address disappear.
    this.auxiliaryRequest += 1;
    const claimed: BotEmailView = { domain: email.domain, address: address };
    this.patch({ email: claimed, auxiliaryError: '' });
    return address;
  }

  async runNow(routineId: string): Promise<RoutineTestRunView | null> {
    if (this.state.running) return null;
    this.patch({ running: true, actionError: '' });
    const input: Record<string, Object> = {};
    input['routineId'] = routineId;
    try {
      const result = decodeRoutineTestRun(await this.send('routines/testRun', input));
      if (result === null) throw new Error(t('Something went wrong. Try again.'));
      return result;
    } catch (error) {
      this.patch({ actionError: errorText(error, t('Could not run routine')) });
      return null;
    } finally {
      this.patch({ running: false });
    }
  }
}

export interface RoutineRunsState {
  runs: RoutineRunView[];
  loading: boolean;
  loadingOlder: boolean;
  loaded: boolean;
  error: string;
  nextCursor: Object | null;
}

export class RoutineRunsController {
  private send: IntegrationSend;
  private routineId: string;
  private pages: RoutineHistoryView[] = [];
  private state: RoutineRunsState = {
    runs: [], loading: false, loadingOlder: false, loaded: false, error: '', nextCursor: null,
  };
  private request: number = 0;
  private olderRequest: number = 0;
  private listeners: Set<() => void> = new Set();
  private offChange: (() => void) | null = null;
  private offForeground: (() => void) | null = null;

  constructor(send: IntegrationSend, routineId: string) {
    this.send = send;
    this.routineId = routineId;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  private publish(): void {
    for (const listener of this.listeners) listener();
  }

  private patch(patch: Partial<RoutineRunsState>): void {
    if (patch.runs !== undefined) this.state.runs = patch.runs;
    if (patch.loading !== undefined) this.state.loading = patch.loading;
    if (patch.loadingOlder !== undefined) this.state.loadingOlder = patch.loadingOlder;
    if (patch.loaded !== undefined) this.state.loaded = patch.loaded;
    if (patch.error !== undefined) this.state.error = patch.error;
    if (patch.nextCursor !== undefined) this.state.nextCursor = patch.nextCursor;
    this.publish();
  }

  private publishPages(nextCursor: Object | null): void {
    this.patch({ runs: mergeRoutineRunPages(this.pages), nextCursor: nextCursor, loaded: true });
  }

  snapshot(): RoutineRunsState {
    return this.state;
  }

  start(): void {
    if (this.offChange === null) {
      this.offChange = subscribeSpaceChange((kind: string): void => {
        if (kind === 'runs') void this.load();
      });
    }
    if (this.offForeground === null) {
      this.offForeground = foreground.subscribe((active: boolean): void => {
        if (active) void this.load();
      });
    }
  }

  cancel(): void {
    this.request += 1;
    this.olderRequest += 1;
    this.patch({ loading: false, loadingOlder: false });
    this.offChange?.();
    this.offChange = null;
    this.offForeground?.();
    this.offForeground = null;
  }

  async load(): Promise<boolean> {
    if (!this.routineId) return false;
    const request = ++this.request;
    this.olderRequest += 1;
    this.patch({ loading: true, loadingOlder: false, error: '' });
    const input = JSON.parse(JSON.stringify(routineHistoryPage(this.routineId, null))) as Record<string, Object>;
    try {
      const history = decodeRoutineHistory(await this.send('routines/history', input));
      if (request !== this.request) return false;
      if (history === null) throw new Error(t('Something went wrong. Try again.'));
      // A refresh owns the cursor chain, including one started while an older page was in flight.
      this.olderRequest += 1;
      this.pages = [history];
      this.publishPages(history.nextCursor);
      this.patch({ loading: false, loadingOlder: false });
      return true;
    } catch (error) {
      if (request !== this.request) return false;
      this.patch({ loading: false, loadingOlder: false, error: errorText(error, t('Could not load run history')) });
      return false;
    }
  }

  async loadOlder(): Promise<boolean> {
    const cursor = this.pages[this.pages.length - 1]?.nextCursor ?? null;
    if (cursor === null || this.state.loading || this.state.loadingOlder) return false;
    const olderRequest = ++this.olderRequest;
    this.patch({ loadingOlder: true, error: '' });
    const input = JSON.parse(JSON.stringify(routineHistoryPage(this.routineId, cursor))) as Record<string, Object>;
    try {
      const history = decodeRoutineHistory(await this.send('routines/history', input));
      if (olderRequest !== this.olderRequest) return false;
      if (history === null) throw new Error(t('Something went wrong. Try again.'));
      this.pages = [...this.pages, history];
      this.publishPages(history.nextCursor);
      this.patch({ loadingOlder: false });
      return true;
    } catch (error) {
      if (olderRequest !== this.olderRequest) return false;
      this.patch({ loadingOlder: false, error: errorText(error, t('Could not load run history')) });
      return false;
    }
  }
}
