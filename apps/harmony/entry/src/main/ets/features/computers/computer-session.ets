// Mounted computer lifecycle. Status follows the upstream two-second poll while foregrounded;
// explicit writes supersede scheduled reads, and protocol heartbeats keep their own intervals.
import type { ComputerStatusView, ComputerScreenState } from './computer-rules';
import {
  COMPUTER_CONTROL_HEARTBEAT_MS, COMPUTER_HEARTBEAT_MS, COMPUTER_LIFECYCLE_TIMEOUT_MS,
  COMPUTER_STATUS_REFRESH_MS, ComputerReconnect, computerCanRetry, computerHasControl,
  computerCleanupBody, computerHeartbeatBody, computerKeepAwakeBody, computerModeBody,
  computerPreviewBody, computerReleaseBody, computerTargetBody,
  copyComputerStatus, decodeComputerLease, decodeComputerPreview, decodeComputerScreen, decodeComputerStatus,
  isProxiedScreenPage, nextLoadedScreenUrl, SCREEN_PAGE_TIMEOUT_MS, SCREEN_RECONNECT_PROBE_MS,
  SCREEN_RECONNECT_TRIES, SCREEN_RECONNECT_WAIT_MS, SCREEN_URL_OPEN_ATTEMPTS, SCREEN_URL_RENEW_MS,
  SCREEN_URL_RETRY_DELAY_MS, screenProbeUrl, screenRenewReadAt,
} from './computer-rules';

export type ComputerRpc = (proc: string, body: Record<string, Object>, timeoutMs?: number) => Promise<Object>;

export interface ComputerSessionDeps {
  call: ComputerRpc;
  probe: (target: string) => Promise<number | null>;
  now: () => number;
  errorText: (error: Error, fallback: string) => string;
  bootError: (error: Error, starting: boolean, fallback: string) => string;
  translate: (msgid: string) => string;
  retryable: (error: Error) => boolean;
  timedOut: (error: Error) => boolean;
  errorCode: (error: Error) => string;
}

export interface ComputerSessionTimers {
  setTimeout: (action: () => void, ms: number) => number;
  clearTimeout: (id: number) => void;
  setInterval: (action: () => void, ms: number) => number;
  clearInterval: (id: number) => void;
}

function screenKey(status: ComputerStatusView): string {
  return [status.state, status.mode, status.kind, status.controlHolder, status.controlBotId ?? '',
    status.screenAvailable, status.screenWidth, status.screenHeight, status.homeRevision ?? ''].join('|');
}

@ObservedV2
export class ComputerSession {
  @Trace status: ComputerStatusView | null = null;
  @Trace screenUrl: string | null = null;
  @Trace loadedScreenUrl: string | null = null;
  @Trace error = '';
  @Trace ready = false;
  @Trace booting = false;
  @Trace bootFailed = false;
  @Trace switching = false;
  @Trace releasing = false;
  @Trace cleaning = false;
  @Trace keepingAwake = false;
  @Trace foreground = true;
  @Trace open = false;
  @Trace screenError = '';
  @Trace screenOriginError = false;
  @Trace reloadKey = 0;
  @Trace heartbeatCount = 0;
  private botId = '';
  private active = false;
  private activeActions = 0;
  private generation = 0;
  private readRevision = 0;
  private screenLoaded = false;
  private screenStatus = '';
  private errorKind = '';
  private autoBooted = false;
  private heartbeatTimer = -1;
  private heartbeatKey = '';
  private statusTimer = -1;
  private awakeTimer = -1;
  private screenRenewTimer = -1;
  private screenReportTimer = -1;
  private screenReadAt = 0;
  private inputLease = '';
  private reconnectTimer = -1;
  private sleepResolves: Map<number, () => void> = new Map<number, () => void>();
  private reconnecting = false;
  private rendererReloads = 0;
  private releasedLeases: Set<string> = new Set<string>();
  readonly reconnect = new ComputerReconnect();

  private deps: ComputerSessionDeps;
  private timers: ComputerSessionTimers;

  constructor(deps: ComputerSessionDeps, timers: ComputerSessionTimers) {
    this.deps = deps;
    this.timers = timers;
  }

  isActive(): boolean {
    return this.active;
  }

  hasControl(): boolean {
    return computerHasControl(this.status, this.botId);
  }

  canRetry(): boolean {
    return computerCanRetry(this.status, this.booting, this.bootFailed, this.error);
  }

  start(botId: string): void {
    this.dispose();
    this.botId = botId;
    this.active = true;
    this.foreground = true;
    this.releasedLeases.clear();
    void this.refresh(true).then((): void => { this.maybeAutoBoot(); }).catch((): void => {
      this.ready = true;
    });
  }

  private maybeAutoBoot(): void {
    const state = this.status?.state;
    if (!this.active || this.autoBooted || state === undefined || state === 'booting' || state === 'suspended') return;
    this.autoBooted = true;
    void this.boot(false, state !== 'running', true, false).catch((): void => {});
  }

  async refresh(forceScreen: boolean = true, screenAttempts: number = 1): Promise<boolean> {
    // A mode mutation performs its own forced read; its notification must not supersede that read.
    if (!this.active || (this.switching && !forceScreen)) return false;
    this.clearScheduledReads();
    const generation = this.generation;
    const revision = ++this.readRevision;
    const current = (): boolean => this.active && generation === this.generation && revision === this.readRevision;
    try {
      const status = decodeComputerStatus(await this.deps.call('computer/status', computerTargetBody(this.botId)));
      if (status === null) throw new Error('Unexpected response from the server');
      if (!current()) return false;
      this.status = status;
      this.ready = true;
      if (status.state === 'running') this.bootFailed = false;
      if (this.errorKind === 'read' || (this.errorKind === 'start' && status.state === 'running')) {
        this.error = '';
        this.errorKind = '';
      }
      if (forceScreen || !this.screenLoaded || this.screenStatus !== screenKey(status)
        || this.deps.now() - this.screenReadAt >= SCREEN_URL_RENEW_MS) {
        try {
          const next = await this.readScreen(screenAttempts, revision);
          if (!current()) return false;
          this.screenLoaded = true;
          this.screenStatus = screenKey(status);
          this.screenReadAt = screenRenewReadAt(next, this.deps.now());
          this.screenUrl = next;
          if (this.open) {
            this.loadedScreenUrl = nextLoadedScreenUrl(this.loadedScreenUrl, next, true, this.deps.now());
          }
        } catch (err) {
          // A failed read retains the last URL; a successful null is the only clear.
        }
      }
      if (!current()) return false;
      this.syncHeartbeat();
      this.scheduleRefreshes(false);
      return true;
    } catch (err) {
      if (current()) {
        const error = err instanceof Error ? err : new Error(String(err));
        this.error = this.deps.errorText(error, 'Could not open computer');
        this.errorKind = 'read';
        this.ready = true;
        this.scheduleRefreshes(this.deps.retryable(error));
      }
      return false;
    }
  }

  private scheduleRefreshes(retryRead: boolean): void {
    if (!this.active || !this.foreground || this.activeActions > 0) return;
    // Upstream computer-refresh schedule(): one completed read earns one later status read.
    // A refused read stops here; retryable failures and healthy statuses both use this timer.
    if (this.statusTimer >= 0) this.timers.clearTimeout(this.statusTimer);
    this.statusTimer = -1;
    if (retryRead || this.errorKind !== 'read') {
      this.statusTimer = this.timers.setTimeout((): void => {
        this.statusTimer = -1;
        this.refreshScheduled();
      }, COMPUTER_STATUS_REFRESH_MS);
    }
    const awakeUntil = this.status?.awakeUntil;
    if (this.awakeTimer >= 0) this.timers.clearTimeout(this.awakeTimer);
    this.awakeTimer = -1;
    if (this.status?.computerId && awakeUntil) {
      const delay = Date.parse(awakeUntil) - this.deps.now();
      if (Number.isFinite(delay)) {
        this.awakeTimer = this.timers.setTimeout((): void => {
          this.awakeTimer = -1;
          this.refreshScheduled();
        }, Math.max(1, delay));
      }
    }
    if (this.screenRenewTimer >= 0) this.timers.clearTimeout(this.screenRenewTimer);
    this.screenRenewTimer = -1;
    if (this.screenLoaded && this.screenUrl) {
      const delay = this.screenReadAt + SCREEN_URL_RENEW_MS - this.deps.now();
      this.screenRenewTimer = this.timers.setTimeout((): void => {
        this.screenRenewTimer = -1;
        this.refreshScheduled();
      }, Math.max(COMPUTER_STATUS_REFRESH_MS, delay));
    }
  }

  private refreshScheduled(): void {
    if (this.activeActions === 0) void this.refresh(false);
  }

  private beginAction(): void {
    this.activeActions += 1;
    // The action owns the next read; an older timer or in-flight read cannot restore stale state.
    this.readRevision += 1;
    this.clearScheduledReads();
  }

  private endAction(): void {
    this.activeActions = Math.max(0, this.activeActions - 1);
    if (this.activeActions === 0) this.scheduleRefreshes(false);
  }

  private clearScheduledReads(): void {
    if (this.statusTimer >= 0) this.timers.clearTimeout(this.statusTimer);
    if (this.awakeTimer >= 0) this.timers.clearTimeout(this.awakeTimer);
    if (this.screenRenewTimer >= 0) this.timers.clearTimeout(this.screenRenewTimer);
    this.statusTimer = -1;
    this.awakeTimer = -1;
    this.screenRenewTimer = -1;
    this.cancelSleeps();
  }

  private cancelSleeps(): void {
    const pending: Array<() => void> = [];
    this.sleepResolves.forEach((resolve: () => void, timer: number): void => {
      this.timers.clearTimeout(timer);
      pending.push(resolve);
    });
    this.sleepResolves.clear();
    for (const resolve of pending) resolve();
  }

  private async readScreen(attempts: number, revision: number): Promise<string | null> {
    const generation = this.generation;
    let lastError: Error | null = null;
    for (let attempt = 1; this.active && this.foreground && generation === this.generation
      && revision === this.readRevision && attempt <= Math.max(1, attempts); attempt += 1) {
      try {
        const screen = decodeComputerScreen(await this.deps.call('computer/screenUrl', computerTargetBody(this.botId)));
        if (screen === null) throw new Error('Unexpected response from the server');
        if (screen.url) return screen.url;
        lastError = null;
      } catch (err) {
        const error = err instanceof Error ? err : new Error(String(err));
        if (!this.deps.retryable(error)) throw error;
        lastError = error;
      }
      if (attempt < attempts) await this.sleep(SCREEN_URL_RETRY_DELAY_MS);
    }
    if (lastError !== null) throw lastError;
    return null;
  }

  private async boot(takeControl: boolean, showProgress: boolean, force: boolean,
    openAfter: boolean): Promise<boolean> {
    if (!this.active || this.booting || this.switching) return false;
    this.beginAction();
    const generation = this.generation;
    const needsBoot = force || this.status?.state !== 'running' || !this.screenUrl;
    let starting = needsBoot;
    this.bootFailed = false;
    if (showProgress && needsBoot) {
      this.booting = true;
      this.error = '';
      this.errorKind = '';
    }
    try {
      if (needsBoot) {
        try {
          await this.deps.call('computer/boot', computerTargetBody(this.botId), COMPUTER_LIFECYCLE_TIMEOUT_MS);
        } catch (err) {
          const error = err instanceof Error ? err : new Error(String(err));
          // The server continues after the deadline; a status read, not another boot, takes over.
          if (this.deps.timedOut(error)) {
            await this.refresh(true, SCREEN_URL_OPEN_ATTEMPTS);
            return false;
          }
          throw error;
        }
      }
      starting = false;
      if (!this.active || generation !== this.generation) return false;
      if (takeControl) {
        try {
          const lease = decodeComputerLease(await this.deps.call('computer/takeover', computerTargetBody(this.botId)));
          if (lease === null) throw new Error('Unexpected response from the server');
        } catch (err) {
          const error = err instanceof Error ? err : new Error(String(err));
          if (!this.deps.timedOut(error)) throw error;
          const status = decodeComputerStatus(await this.deps.call('computer/status', computerTargetBody(this.botId)));
          if (!status?.controlLeaseId) throw error;
        }
      }
      if (!await this.refresh(true, SCREEN_URL_OPEN_ATTEMPTS)) return false;
      if (!this.active || generation !== this.generation) return false;
      this.error = '';
      this.errorKind = '';
      if (openAfter) {
        this.open = true;
        this.loadedScreenUrl = this.screenUrl;
        this.screenError = '';
        this.screenOriginError = false;
        this.rendererReloads = 0;
      }
      this.syncHeartbeat();
      return true;
    } catch (err) {
      if (!this.active || generation !== this.generation) return false;
      const error = err instanceof Error ? err : new Error(String(err));
      if (starting && this.deps.errorCode(error) === 'COMPUTER_BUSY') {
        await this.refresh(true);
        if (this.status?.busyBotName) {
          this.error = '';
          this.errorKind = '';
          return false;
        }
      }
      this.error = this.deps.bootError(error, starting, starting
        ? 'Something went wrong while it was starting. Try again in a moment.' : 'Could not open computer');
      this.errorKind = starting ? 'start' : 'action';
      this.bootFailed = starting;
      throw error;
    } finally {
      if (this.active && generation === this.generation && showProgress && needsBoot) this.booting = false;
      this.endAction();
    }
  }

  async openComputer(takeControl: boolean): Promise<boolean> {
    return await this.boot(takeControl, takeControl || this.status?.state !== 'running',
      this.status?.state !== 'running', true);
  }

  async retryBoot(): Promise<boolean> {
    return await this.boot(false, true, true, false);
  }

  setForeground(active: boolean): void {
    if (this.foreground === active) return;
    this.foreground = active;
    if (!active) {
      this.stopHeartbeat();
      this.clearScheduledReads();
      this.clearScreenReport();
      this.cancelReconnect();
      return;
    }
    if (this.activeActions > 0) return;
    void this.refresh(true).then((): void => {
      if (this.active && this.open) void this.reloadScreen(false);
    }).catch((): void => {});
  }

  private syncHeartbeat(): void {
    const key = this.active && this.foreground && this.status?.state === 'running'
      ? `${this.botId}:${this.status.controlLeaseId ?? ''}:${this.hasControl()}` : '';
    if (key === this.heartbeatKey) return;
    this.stopHeartbeat();
    this.heartbeatKey = key;
    if (!key) return;
    void this.ping();
    this.heartbeatTimer = this.timers.setInterval((): void => { void this.ping(); },
      this.hasControl() ? COMPUTER_CONTROL_HEARTBEAT_MS : COMPUTER_HEARTBEAT_MS);
  }

  private async ping(): Promise<void> {
    if (!this.active || !this.foreground || this.status?.state !== 'running') return;
    const lease = this.inputLease;
    this.inputLease = '';
    const controlled = this.hasControl() && lease !== '' && lease === this.status.controlLeaseId;
    const body = computerHeartbeatBody(this.botId, controlled ? lease : '', controlled);
    try {
      await this.deps.call('computer/heartbeat', body);
      this.heartbeatCount += 1;
    } catch (err) {
      const error = err instanceof Error ? err : new Error(String(err));
      if (!this.deps.retryable(error)) this.stopHeartbeat();
    }
  }

  noteInput(): void {
    this.inputLease = this.status?.controlLeaseId ?? '';
  }

  private stopHeartbeat(): void {
    if (this.heartbeatTimer >= 0) this.timers.clearInterval(this.heartbeatTimer);
    this.heartbeatTimer = -1;
    this.heartbeatKey = '';
  }

  private closeWithoutRelease(): void {
    this.open = false;
    this.loadedScreenUrl = null;
    this.readRevision += 1;
    this.clearScreenReport();
    this.cancelReconnect();
  }

  private releaseHeldLease(): Promise<Object> | null {
    if (!this.hasControl() || !this.open) return null;
    const lease = this.status?.controlLeaseId;
    if (!lease) return null;
    const key = `${this.botId}:${lease}`;
    if (this.releasedLeases.has(key)) return null;
    this.releasedLeases.add(key);
    const body = computerReleaseBody(this.botId, undefined, undefined, lease);
    return this.deps.call('computer/release', body);
  }

  async closeComputer(): Promise<void> {
    const action = this.active;
    if (action) this.beginAction();
    const release = this.releaseHeldLease();
    this.closeWithoutRelease();
    try {
      await release?.catch((): void => {});
    } finally {
      if (action) this.endAction();
    }
  }

  async releaseComputer(reason?: string): Promise<boolean> {
    if (!this.active || this.releasing) return false;
    this.beginAction();
    this.releasing = true;
    try {
      const body = computerReleaseBody(this.botId, reason);
      await this.deps.call('computer/release', body);
      if (!this.active) return false;
      this.closeWithoutRelease();
      await this.refresh(true);
      return true;
    } catch (err) {
      if (this.active) {
        this.screenOriginError = false;
        this.screenError = this.deps.translate('Could not continue');
      }
      return false;
    } finally {
      this.releasing = false;
      this.endAction();
    }
  }

  async setMode(mode: string): Promise<boolean> {
    if (!this.active || this.switching || mode === this.status?.mode
      || (mode !== 'team' && mode !== 'dedicated')) return false;
    this.beginAction();
    this.switching = true;
    this.error = '';
    this.errorKind = '';
    let refreshed = false;
    try {
      if (this.hasControl()) {
        const release = computerReleaseBody(this.botId,
          this.status?.takeoverRequested ? 'skipped' : undefined);
        await this.deps.call('computer/release', release);
      }
      const body = computerModeBody(this.botId, mode);
      await this.deps.call('bots/setComputer', body, COMPUTER_LIFECYCLE_TIMEOUT_MS);
      if (!this.active) return false;
      this.status = null;
      this.screenUrl = null;
      this.loadedScreenUrl = null;
      this.screenLoaded = false;
      this.autoBooted = false;
      refreshed = await this.refresh(true);
      return refreshed;
    } catch (err) {
      if (this.active) {
        const error = err instanceof Error ? err : new Error(String(err));
        this.error = this.deps.errorText(error, 'Could not switch computer');
        this.errorKind = 'action';
      }
      return false;
    } finally {
      this.switching = false;
      if (refreshed) this.maybeAutoBoot();
      this.endAction();
    }
  }

  async keepAwake(hours: number): Promise<boolean> {
    const computerId = this.status?.computerId;
    if (!this.active || this.keepingAwake || !computerId || this.status?.awakeUntil === undefined
      || ![0, 1, 4, 8, 24].includes(hours)) return false;
    this.beginAction();
    this.keepingAwake = true;
    try {
      await this.deps.call('computer/keepAwake', computerKeepAwakeBody(this.botId, computerId, hours));
      if (!this.active) return false;
      return await this.refresh(true);
    } catch (err) {
      if (this.active) {
        const error = err instanceof Error ? err : new Error(String(err));
        this.error = this.deps.errorText(error, 'Could not change automatic sleep');
        this.errorKind = 'action';
      }
      return false;
    } finally {
      this.keepingAwake = false;
      this.endAction();
    }
  }

  dismissDiskWarning(): void {
    if (this.status !== null) {
      const next = copyComputerStatus(this.status);
      next.diskFullPercent = undefined;
      this.status = next;
    }
    void this.deps.call('computer/dismissDiskWarning', computerTargetBody(this.botId)).catch((): void => {});
  }

  async cleanUpDisk(): Promise<boolean> {
    if (this.cleaning) return false;
    this.cleaning = true;
    try {
      const body = computerCleanupBody(this.botId,
        this.deps.translate("Your computer's disk is nearly full. Free up space by removing build output and caches you no longer need."));
      await this.deps.call('threads/send', body);
      this.dismissDiskWarning();
      return true;
    } catch (err) {
      const error = err instanceof Error ? err : new Error(String(err));
      this.error = this.deps.errorText(error, 'Could not continue');
      this.errorKind = 'action';
      return false;
    } finally {
      this.cleaning = false;
    }
  }

  async readPreview(runId: string): Promise<string | null> {
    const body = computerPreviewBody(this.botId, runId);
    const preview = decodeComputerPreview(await this.deps.call('computer/preview', body));
    if (preview === null) throw new Error('Unexpected response from the server');
    return preview.image;
  }

  async reloadScreen(manual: boolean = true): Promise<void> {
    if (!this.active || !this.foreground) return;
    if (manual) {
      this.reconnect.reset();
      this.rendererReloads = 0;
    }
    this.cancelReconnect();
    await this.refresh(true).catch((): void => {});
    if (!this.active || !this.foreground) return;
    this.loadedScreenUrl = null;
    this.screenError = '';
    this.screenOriginError = false;
    this.reloadKey += 1;
    this.loadedScreenUrl = this.screenUrl;
  }

  private clearScreenReport(): void {
    if (this.screenReportTimer >= 0) this.timers.clearTimeout(this.screenReportTimer);
    this.screenReportTimer = -1;
  }

  onScreenLoadStart(): void {
    this.clearScreenReport();
    this.reconnecting = false;
    this.reconnect.loaded();
    const target = this.loadedScreenUrl ?? this.screenUrl;
    if (target && isProxiedScreenPage(target)) {
      this.screenReportTimer = this.timers.setTimeout((): void => {
        this.screenReportTimer = -1;
        this.onScreenState('failed');
      }, SCREEN_PAGE_TIMEOUT_MS);
    }
  }

  onRendererLost(): void {
    this.rendererReloads += 1;
    if (this.rendererReloads <= SCREEN_RECONNECT_TRIES) {
      void this.reloadScreen(false);
    } else {
      this.screenOriginError = true;
      this.screenError = this.deps.translate('Could not connect to the computer screen');
    }
  }

  onScreenError(): void {
    this.clearScreenReport();
    this.screenLoaded = false;
    this.screenOriginError = true;
    this.screenError = this.deps.translate('Could not load the desktop. This device cannot reach the screen URL.');
  }

  onScreenState(state: ComputerScreenState): void {
    if (state !== 'loading') this.clearScreenReport();
    const next = this.reconnect.report(state, this.deps.now());
    if (next !== 'reconnect') {
      this.screenOriginError = next === 'error';
      this.screenError = next === 'error'
        ? this.deps.translate(state === 'failed' ? 'Could not connect to the computer screen' : 'The screen connection closed.')
        : '';
      return;
    }
    if (this.reconnecting || !this.foreground) return;
    this.reconnecting = true;
    this.cancelReconnectTimer();
    this.reconnectTimer = this.timers.setTimeout((): void => {
      this.reconnectTimer = -1;
      void this.waitThenReload();
    }, this.reconnect.delayMs());
  }

  private async waitThenReload(): Promise<void> {
    const generation = this.generation;
    const target = this.loadedScreenUrl ?? this.screenUrl;
    const probe = target && isProxiedScreenPage(target) ? screenProbeUrl(target) : null;
    const deadline = this.deps.now() + SCREEN_RECONNECT_WAIT_MS;
    while (this.active && this.reconnecting && generation === this.generation) {
      if (this.deps.now() >= deadline) break;
      const status = probe === null ? 200 : await this.deps.probe(probe).catch((): null => null);
      if (!this.active || !this.reconnecting || generation !== this.generation) return;
      if (status !== null && status >= 200 && status < 300) break;
      if (status !== null && status !== 502 && status !== 503) break;
      if (deadline - this.deps.now() <= SCREEN_RECONNECT_PROBE_MS) break;
      await this.sleep(SCREEN_RECONNECT_PROBE_MS);
    }
    if (this.active && this.reconnecting && generation === this.generation) await this.reloadScreen(false);
  }

  private sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void): void => {
      let timer = -1;
      const done = (): void => {
        this.sleepResolves.delete(timer);
        resolve();
      };
      timer = this.timers.setTimeout(done, ms);
      this.sleepResolves.set(timer, done);
    });
  }

  private cancelReconnectTimer(): void {
    if (this.reconnectTimer >= 0) this.timers.clearTimeout(this.reconnectTimer);
    this.reconnectTimer = -1;
  }

  private cancelReconnect(): void {
    this.cancelReconnectTimer();
    this.cancelSleeps();
    this.reconnecting = false;
  }

  dispose(): void {
    const release = this.active ? this.releaseHeldLease() : null;
    void release?.catch((): void => {});
    this.active = false;
    this.activeActions = 0;
    this.generation += 1;
    this.readRevision += 1;
    this.stopHeartbeat();
    this.clearScheduledReads();
    this.clearScreenReport();
    this.cancelReconnect();
    this.open = false;
    this.loadedScreenUrl = null;
    this.status = null;
    this.screenUrl = null;
    this.ready = false;
    this.booting = false;
    this.bootFailed = false;
    this.switching = false;
    this.releasing = false;
    this.cleaning = false;
    this.keepingAwake = false;
    this.screenLoaded = false;
    this.screenStatus = '';
    this.screenReadAt = 0;
    this.autoBooted = false;
    this.reconnect.reset();
    this.rendererReloads = 0;
    this.error = '';
    this.errorKind = '';
    this.screenError = '';
    this.screenOriginError = false;
    this.inputLease = '';
  }
}
