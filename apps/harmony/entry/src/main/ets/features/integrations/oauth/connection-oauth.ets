// Managed app OAuth. The provider returns to the deployment's HTTPS /integrations/callback;
// the backend owns OAuth state. The client completes only by polling its own connectionId.
import { decodeConnections } from '../../../contract/decode-integrations';
import type { ConnectionView } from '../../../contract/decode-integrations';

export const CONNECTION_OAUTH_DENIED = 'oauth_denied';
export const CONNECTION_OAUTH_INVALID = 'oauth_invalid';
export const CONNECTION_OAUTH_PENDING = 'pending';
const POLL_ATTEMPTS: number = 45;
const POLL_MS: number = 2000;

export type ConnectionOAuthSend = (procedure: string, input: Record<string, Object>) => Promise<Object>;

export interface ConnectionOAuthState {
  pending: boolean;
  open: boolean;
  authorizationUrl: string;
  connectionId: string;
  status: string;
  error: string;
  row: ConnectionView | null;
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

function queryValue(target: string, wanted: string): string {
  const queryAt = target.indexOf('?');
  if (queryAt < 0) return '';
  const end = target.indexOf('#', queryAt);
  const query = target.slice(queryAt + 1, end >= 0 ? end : target.length);
  for (const pair of query.split('&')) {
    const at = pair.indexOf('=');
    const key = at >= 0 ? pair.slice(0, at) : pair;
    if (key !== wanted) continue;
    try {
      return decodeURIComponent((at >= 0 ? pair.slice(at + 1) : '').replace(/\+/g, ' '));
    } catch (error) {
      return '';
    }
  }
  return '';
}

function validWebCallback(value: string): boolean {
  if (!/^https?:\/\/[^\/?#\s]+\/integrations\/callback$/.test(value) || value.includes('@')) return false;
  if (value.startsWith('https://')) return true;
  return /^http:\/\/(localhost|127\.0\.0\.1|10\.0\.2\.2)(:\d+)?\/integrations\/callback$/.test(value);
}

/** Exact callback origins: the current deployment and a provider-declared redirect_uri, if present. */
export function connectionOAuthCallbacks(authorizationUrl: string, apiBase: string): string[] {
  const out: string[] = [];
  const origin = /^(https?:\/\/[^\/?#\s]+)/.exec(apiBase.trim())?.[1] ?? '';
  const own = origin ? `${origin}/integrations/callback` : '';
  if (validWebCallback(own)) out.push(own);
  const redirect = queryValue(authorizationUrl, 'redirect_uri');
  if (validWebCallback(redirect) && !out.includes(redirect)) out.push(redirect);
  return out;
}

export function connectionOAuthCallbackMatches(target: string, callbacks: string[]): boolean {
  return callbacks.some((callback: string): boolean => target === callback
    || target.startsWith(`${callback}?`) || target.startsWith(`${callback}#`));
}

export function connectionOAuthCallbackError(target: string): string {
  return queryValue(target, 'error');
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
  private generation: number = 0;
  private listeners: Set<() => void> = new Set<() => void>();
  private callbacks: string[] = [];
  private callbackReceived: boolean = false;
  private timer: number = -1;
  private wake: ((completed: boolean) => void) | null = null;
  private run: Promise<boolean> | null = null;
  private state: ConnectionOAuthState = {
    pending: false, open: false, authorizationUrl: '', connectionId: '', status: 'idle', error: '', row: null,
  };

  constructor(send: ConnectionOAuthSend) {
    this.send = send;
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

  private current(connectionId: string, status: string, open: boolean, authorizationUrl: string,
    pending: boolean, error: string = '', row: ConnectionView | null = this.state.row): ConnectionOAuthState {
    return {
      pending: pending, open: open, authorizationUrl: authorizationUrl, connectionId: connectionId,
      status: status, error: error, row: row,
    };
  }

  async begin(procedure: string, input: Record<string, Object>, apiBase: string): Promise<boolean> {
    if (this.state.pending) return false;
    this.cancelTimer();
    const generation = ++this.generation;
    this.callbackReceived = false;
    this.callbacks = [];
    this.publish(this.current('', 'starting', false, '', true, '', null));
    try {
      const started = record(await this.send(procedure, input));
      if (generation !== this.generation) return false;
      const connectionId = text(started?.['connectionId']);
      const rawUrl = started?.['authorizationUrl'];
      const authorizationUrl = typeof rawUrl === 'string' ? rawUrl as string : '';
      if (!connectionId || (rawUrl !== null && typeof rawUrl !== 'string')) throw new Error(CONNECTION_OAUTH_INVALID);
      this.callbacks = connectionOAuthCallbacks(authorizationUrl, apiBase);
      this.publish(this.current(connectionId, 'pending', Boolean(authorizationUrl), authorizationUrl, true));
      this.run = this.poll(generation, connectionId);
      if (!authorizationUrl) return await this.run;
      return true;
    } catch (error) {
      if (generation !== this.generation) return false;
      this.publish(this.current('', 'idle', false, '', false, errorMessage(error as Object), null));
      return false;
    }
  }

  private async poll(generation: number, connectionId: string): Promise<boolean> {
    for (let attempt = 0; attempt < POLL_ATTEMPTS; attempt += 1) {
      if (generation !== this.generation) return false;
      try {
        const input: Record<string, Object> = {};
        input['connectionId'] = connectionId;
        const rows = decodeConnections([await this.send('connections/complete', input)]);
        const row = rows?.[0] ?? null;
        if (generation !== this.generation) return false;
        if (row?.status === 'connected') {
          this.publish(this.current(connectionId, 'connected', false, '', false, '', row));
          return true;
        }
        if (row?.status === 'revoked') {
          this.publish(this.current(connectionId, 'idle', false, '', false, '', row));
          return false;
        }
      } catch (error) {
        const code = text((error as Record<string, Object>)['code']);
        if (code === 'NOT_FOUND' && generation === this.generation) {
          this.publish(this.current(connectionId, 'idle', false, '', false));
          return false;
        }
      }
      if (attempt + 1 < POLL_ATTEMPTS) {
        const proceeded = await this.delay();
        if (!proceeded || generation !== this.generation) return false;
      }
    }
    if (generation !== this.generation) return false;
    this.publish(this.current(connectionId, CONNECTION_OAUTH_PENDING, false, '', false));
    return false;
  }

  private delay(): Promise<boolean> {
    return new Promise<boolean>((resolve: (value: boolean) => void): void => {
      this.wake = resolve;
      this.timer = setTimeout((): void => {
        this.timer = -1;
        this.wake = null;
        resolve(true);
      }, POLL_MS) as number;
    });
  }

  private cancelTimer(): void {
    if (this.timer >= 0) clearTimeout(this.timer);
    this.timer = -1;
    const wake = this.wake;
    this.wake = null;
    if (wake !== null) wake(false);
  }

  /** A callback only closes the browser; the in-flight completion poll verifies the server row. */
  callback(target: string): boolean {
    if (!this.state.open || this.callbackReceived || !connectionOAuthCallbackMatches(target, this.callbacks)) {
      return false;
    }
    this.callbackReceived = true;
    const error = connectionOAuthCallbackError(target);
    if (error) {
      const denied = error === 'access_denied';
      const connectionId = this.state.connectionId;
      this.cancel();
      this.publish(this.current(connectionId, 'idle', false, '', false,
        denied ? CONNECTION_OAUTH_DENIED : CONNECTION_OAUTH_INVALID));
      return true;
    }
    this.publish(this.current(this.state.connectionId, this.state.status, false, '', this.state.pending));
    return true;
  }

  settled(): Promise<boolean> {
    return this.run ?? Promise.resolve(this.state.status === 'connected');
  }

  callbackUrls(): string[] {
    return [...this.callbacks];
  }

  cancel(): void {
    this.generation += 1;
    this.cancelTimer();
    this.callbackReceived = false;
    this.callbacks = [];
    this.publish(this.current('', 'idle', false, '', false, '', null));
  }
}
