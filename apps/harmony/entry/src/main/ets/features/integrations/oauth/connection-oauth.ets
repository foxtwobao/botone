// Managed app OAuth uses the system browser. The backend owns OAuth state; the client completes
// only by polling its own connectionId. Catalog attempts stop as pending; chat attempts resume on
// foreground, matching connectCatalogItem and waitForSignIn.
import { decodeConnections } from '../../../contract/decode-integrations';
import type { ConnectionView } from '../../../contract/decode-integrations';

export const CONNECTION_OAUTH_INVALID = 'oauth_invalid';
export const CONNECTION_OAUTH_PENDING = 'pending';
export const CONNECTION_OAUTH_OPEN_FAILED = 'oauth_open_failed';
const CATALOG_POLL_ATTEMPTS: number = 45;
const PROMPT_SIGN_IN_ATTEMPTS: number = 60;
const RETURN_READ_ATTEMPTS: number = 3;
const POLL_MS: number = 2000;

export type ConnectionOAuthSend = (procedure: string, input: Record<string, Object>) => Promise<Object>;
export type ConnectionOAuthOpen = (authorizationUrl: string) => Promise<boolean>;
export type ConnectionOAuthWhenBack = (read: () => void) => () => void;
export type ConnectionOAuthWait = (milliseconds: number) => Promise<boolean>;

export interface ConnectionOAuthState {
  pending: boolean;
  authorizationUrl: string;
  connectionId: string;
  status: string;
  error: string;
  row: ConnectionView | null;
  slow: boolean;
}

interface ConnectionReadResult {
  row: ConnectionView | null;
  missing: boolean;
}

function record(value: Object | undefined): Record<string, Object> | null {
  return value !== undefined && value !== null && typeof value === 'object' && !Array.isArray(value)
    ? value as Record<string, Object> : null;
}

function text(value: Object | undefined): string {
  return typeof value === 'string' ? value as string : '';
}

function errorMessage(error: Object): string {
  return error instanceof Error ? error.message : CONNECTION_OAUTH_INVALID;
}

/** Builds begin/reconnect input without inventing fields absent from the managed connection schema. */
export function connectionBeginInput(connectorId: string, provider: string,
  displayName: string): Record<string, Object> {
  const input: Record<string, Object> = {};
  input['connectorId'] = connectorId;
  input['provider'] = provider;
  input['displayName'] = displayName;
  return input;
}

export class ConnectionOAuthController {
  private send: ConnectionOAuthSend;
  private openExternal: ConnectionOAuthOpen;
  private whenBack: ConnectionOAuthWhenBack | null;
  private injectedWait: ConnectionOAuthWait | null;
  private generation: number = 0;
  private listeners: Set<() => void> = new Set<() => void>();
  private pendingWaits: Set<() => void> = new Set<() => void>();
  private run: Promise<boolean> | null = null;
  private offBack: (() => void) | null = null;
  private returnResolve: ((connected: boolean) => void) | null = null;
  private returnReading: boolean = false;
  private state: ConnectionOAuthState = {
    pending: false, authorizationUrl: '', connectionId: '', status: 'idle', error: '', row: null, slow: false,
  };

  constructor(send: ConnectionOAuthSend, openExternal: ConnectionOAuthOpen,
    whenBack: ConnectionOAuthWhenBack | null = null, wait: ConnectionOAuthWait | null = null) {
    this.send = send;
    this.openExternal = openExternal;
    this.whenBack = whenBack;
    this.injectedWait = wait;
  }

  snapshot(): ConnectionOAuthState {
    return this.state;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  private publish(patch: ConnectionOAuthState): void {
    this.state = patch;
    for (const listener of this.listeners) listener();
  }

  private current(connectionId: string, status: string, authorizationUrl: string,
    pending: boolean, error: string = '', row: ConnectionView | null = this.state.row,
    slow: boolean = false): ConnectionOAuthState {
    return {
      pending: pending, authorizationUrl: authorizationUrl, connectionId: connectionId,
      status: status, error: error, row: row, slow: slow,
    };
  }

  async begin(procedure: string, input: Record<string, Object>, prompt: boolean = false): Promise<boolean> {
    this.cancelTimer();
    this.stopReturn();
    const generation = ++this.generation;
    this.run = null;
    this.publish(this.current('', 'starting', '', true, '', null));
    try {
      const started = record(await this.send(procedure, input));
      if (generation !== this.generation) return false;
      const connectionId = text(started?.['connectionId']);
      const rawUrl = started?.['authorizationUrl'];
      const authorizationUrl = typeof rawUrl === 'string' ? rawUrl as string : '';
      if (!connectionId || (rawUrl !== null && typeof rawUrl !== 'string')) throw new Error(CONNECTION_OAUTH_INVALID);
      this.publish(this.current(connectionId, 'pending', authorizationUrl, true));
      if (authorizationUrl) {
        let opened = false;
        try {
          opened = await this.openExternal(authorizationUrl);
        } catch (error) {
          throw new Error(CONNECTION_OAUTH_OPEN_FAILED);
        }
        if (generation !== this.generation) return false;
        if (!opened) throw new Error(CONNECTION_OAUTH_OPEN_FAILED);
      }
      this.run = this.poll(generation, connectionId, prompt);
      if (!authorizationUrl) return await this.run;
      return true;
    } catch (error) {
      if (generation !== this.generation) return false;
      this.publish(this.current('', 'idle', '', false, errorMessage(error as Object), null));
      return false;
    }
  }

  private async read(connectionId: string): Promise<ConnectionReadResult> {
    try {
      const input: Record<string, Object> = {};
      input['connectionId'] = connectionId;
      const rows = decodeConnections([await this.send('connections/complete', input)]);
      return { row: rows?.[0] ?? null, missing: false };
    } catch (error) {
      const code = text((error as Record<string, Object>)['code']);
      return { row: null, missing: code === 'NOT_FOUND' };
    }
  }

  private async poll(generation: number, connectionId: string, prompt: boolean): Promise<boolean> {
    const attempts = prompt ? PROMPT_SIGN_IN_ATTEMPTS : CATALOG_POLL_ATTEMPTS;
    for (let attempt = 0; attempt < attempts; attempt += 1) {
      if (generation !== this.generation) return false;
      const result = await this.read(connectionId);
      if (generation !== this.generation) return false;
      if (result.row?.status === 'connected') {
        this.publish(this.current(connectionId, 'connected', '', false, '', result.row));
        return true;
      }
      if (result.missing || result.row?.status === 'revoked') {
        this.publish(this.current(connectionId, 'idle', '', false, '', result.row));
        return false;
      }
      if (attempt + 1 < attempts) {
        const proceeded = await this.delay();
        if (!proceeded || generation !== this.generation) return false;
      }
    }
    if (generation !== this.generation) return false;
    if (!prompt) {
      this.publish(this.current(connectionId, CONNECTION_OAUTH_PENDING, '', false));
      return false;
    }
    // A slow chat sign-in stays alive, but its button is available to start a replacement attempt.
    this.publish(this.current(connectionId, CONNECTION_OAUTH_PENDING, '', false, '', this.state.row, true));
    return await this.waitForReturn(generation, connectionId);
  }

  private waitForReturn(generation: number, connectionId: string): Promise<boolean> {
    return new Promise<boolean>((resolve: (connected: boolean) => void): void => {
      this.returnResolve = resolve;
      const read = (): void => { void this.readOnReturn(generation, connectionId); };
      this.offBack = this.whenBack !== null ? this.whenBack(read) : null;
      // The browser may have closed while the final timed read was still in flight.
      read();
    });
  }

  private async readOnReturn(generation: number, connectionId: string): Promise<void> {
    if (this.returnReading || generation !== this.generation) return;
    this.returnReading = true;
    for (let attempt = 0; attempt < RETURN_READ_ATTEMPTS; attempt += 1) {
      if (generation !== this.generation) return;
      const result = await this.read(connectionId);
      if (generation !== this.generation) return;
      if (result.row?.status === 'connected') {
        this.settleReturn(generation, connectionId, true, result.row);
        return;
      }
      if (result.missing || result.row?.status === 'revoked') {
        this.settleReturn(generation, connectionId, false, result.row);
        return;
      }
      if (attempt + 1 < RETURN_READ_ATTEMPTS && !await this.delay()) return;
    }
    this.returnReading = false;
  }

  private settleReturn(generation: number, connectionId: string, connected: boolean,
    row: ConnectionView | null): void {
    if (generation !== this.generation) return;
    const resolve = this.returnResolve;
    const offBack = this.offBack;
    this.returnResolve = null;
    this.offBack = null;
    this.returnReading = false;
    offBack?.();
    this.publish(connected ? this.current(connectionId, 'connected', '', false, '', row)
      : this.current(connectionId, 'idle', '', false, '', row));
    resolve?.(connected);
  }

  private delay(): Promise<boolean> {
    let cancel: () => void;
    return new Promise<boolean>((resolve: (value: boolean) => void, reject: (error: Error) => void): void => {
      const wait = this.injectedWait;
      const timer = wait === null ? setTimeout((): void => resolve(true), POLL_MS) : null;
      cancel = (): void => {
        if (timer !== null) clearTimeout(timer);
        resolve(false);
      };
      this.pendingWaits.add(cancel);
      if (wait !== null) void wait(POLL_MS).then(resolve, reject);
    }).finally((): void => { this.pendingWaits.delete(cancel); });
  }

  private cancelTimer(): void {
    for (const cancel of this.pendingWaits) cancel();
    this.pendingWaits.clear();
  }

  private stopReturn(): void {
    const offBack = this.offBack;
    const resolve = this.returnResolve;
    this.offBack = null;
    this.returnResolve = null;
    this.returnReading = false;
    offBack?.();
    resolve?.(false);
  }

  settled(): Promise<boolean> {
    return this.run ?? Promise.resolve(this.state.status === 'connected');
  }

  cancel(): void {
    this.generation += 1;
    this.cancelTimer();
    this.stopReturn();
    this.publish(this.current('', 'idle', '', false, '', null));
  }
}
