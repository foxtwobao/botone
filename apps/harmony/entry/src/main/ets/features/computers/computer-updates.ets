// Faithful port of core createComputerUpdates: the server owns operation lifetime; live signals,
// not polling, drive successful reads. Failed reads alone use the retry policy's backoff.
import type { ComputerUpdateView } from './computer-settings-rules';

export const COMPUTER_UPDATE_RETRY_MS: number = 5_000;

export interface ComputerUpdatesSnapshot {
  updates: ComputerUpdateView[];
  openId: string | null;
}

export interface ComputerUpdatesClient {
  list: () => Promise<ComputerUpdateView[]>;
  start: (botId: string, action: string) => Promise<ComputerUpdateView>;
  dismiss: (id: string) => Promise<Object>;
  onSpaceChange?: (listener: () => void) => () => void;
  now: () => number;
  retryable: (error: Error) => boolean;
  retryDelay: (error: Error, fallback: number) => number;
}

export type ComputerUpdateBegin = (botId: string, action: string) => Promise<ComputerUpdateView>;

export class ComputerUpdatesStore {
  private readonly client: ComputerUpdatesClient;
  private state: ComputerUpdatesSnapshot = { updates: [], openId: null };
  private listeners: Set<() => void> = new Set<() => void>();
  private timer: number = -1;
  private generation: number = 0;
  private watching: boolean = false;
  private refused: boolean = false;
  private backoffUntil: number = 0;
  private revision: number = 0;
  private fetching: boolean = false;
  private again: boolean = false;

  constructor(client: ComputerUpdatesClient) {
    this.client = client;
  }

  getSnapshot(): ComputerUpdatesSnapshot {
    return this.state;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  private emit(): void {
    for (const listener of this.listeners) listener();
  }

  private clearTimer(): void {
    if (this.timer >= 0) clearTimeout(this.timer);
    this.timer = -1;
  }

  private retry(failure: Error): void {
    this.clearTimer();
    const delay = this.client.retryDelay(failure, COMPUTER_UPDATE_RETRY_MS);
    this.backoffUntil = this.client.now() + delay;
    this.timer = setTimeout((): void => {
      this.timer = -1;
      this.backoffUntil = 0;
      void this.refresh();
    }, delay);
  }

  private async read(): Promise<void> {
    const epoch = this.generation;
    const stamp = this.revision;
    this.clearTimer();
    try {
      const updates = await this.client.list();
      if (epoch !== this.generation) return;
      if (stamp !== this.revision) {
        this.again = true;
        return;
      }
      this.backoffUntil = 0;
      if (JSON.stringify(this.state.updates) !== JSON.stringify(updates)) {
        this.state = {
          updates: updates,
          openId: updates.some((item: ComputerUpdateView): boolean => item.id === this.state.openId)
            ? this.state.openId : null,
        };
        this.emit();
      }
    } catch (err) {
      if (epoch !== this.generation) return;
      const error = err instanceof Error ? err as Error : new Error(String(err));
      if (!this.client.retryable(error)) {
        this.refused = true;
        this.clearTimer();
        return;
      }
      this.retry(error);
    }
  }

  private mayRead(): boolean {
    return this.watching && !this.refused && this.client.now() >= this.backoffUntil;
  }

  async refresh(): Promise<void> {
    if (!this.mayRead()) return;
    if (this.fetching) {
      this.again = true;
      return;
    }
    this.fetching = true;
    try {
      do {
        this.again = false;
        await this.read();
      } while (this.again && this.mayRead());
    } finally {
      this.fetching = false;
    }
  }

  private begin(): () => void {
    this.generation += 1;
    this.watching = true;
    this.refused = false;
    this.backoffUntil = 0;
    void this.refresh();
    return (): void => {
      this.generation += 1;
      this.watching = false;
      this.clearTimer();
      this.state = { updates: [], openId: null };
    };
  }

  watch(): () => void {
    let stop = this.begin();
    const unfollowSpace = this.client.onSpaceChange?.((): void => {
      stop();
      this.emit();
      stop = this.begin();
    });
    return (): void => {
      unfollowSpace?.();
      stop();
    };
  }

  signalled(): void {
    this.emit();
    void this.refresh();
  }

  open(id: string | null): void {
    this.state = { updates: this.state.updates, openId: id };
    this.emit();
  }

  async start(botId: string, action: string = 'update', begin?: ComputerUpdateBegin): Promise<void> {
    const epoch = this.generation;
    const update = await (begin ?? this.client.start)(botId, action);
    if (epoch !== this.generation) return;
    this.revision += 1;
    this.state = {
      updates: [update, ...this.state.updates.filter((item: ComputerUpdateView): boolean => item.id !== update.id)],
      openId: update.id,
    };
    this.emit();
  }

  async dismiss(id: string): Promise<void> {
    const epoch = this.generation;
    await this.client.dismiss(id);
    if (epoch !== this.generation) return;
    this.revision += 1;
    this.state = {
      updates: this.state.updates.filter((item: ComputerUpdateView): boolean => item.id !== id),
      openId: this.state.openId === id ? null : this.state.openId,
    };
    this.emit();
  }
}
