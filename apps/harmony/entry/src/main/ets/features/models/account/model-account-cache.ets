// Shared in-flight reads and config-cache notifications for the model-account store.
import type { ModelAccountConfigView } from './model-account-protocol';

export class KeyedSingleFlight<T> {
  private reads: Map<string, Promise<T>> = new Map<string, Promise<T>>();

  run(key: string, read: () => Promise<T>): Promise<T> {
    const running = this.reads.get(key);
    if (running !== undefined) return running;
    let shared: Promise<T>;
    shared = read().finally((): void => {
      if (this.reads.get(key) === shared) this.reads.delete(key);
    });
    this.reads.set(key, shared);
    return shared;
  }

  clear(): void {
    this.reads.clear();
  }
}

export type ModelAccountConfigListener = () => void;

export class ModelAccountConfigCache {
  private values: Map<string, ModelAccountConfigView> = new Map<string, ModelAccountConfigView>();
  private reads: KeyedSingleFlight<ModelAccountConfigView> = new KeyedSingleFlight<ModelAccountConfigView>();
  private listeners: Set<ModelAccountConfigListener> = new Set<ModelAccountConfigListener>();

  cached(key: string): ModelAccountConfigView | null {
    return this.values.get(key) ?? null;
  }

  read(key: string, force: boolean, load: () => Promise<ModelAccountConfigView>): Promise<ModelAccountConfigView> {
    const cached = this.values.get(key);
    if (!force && cached !== undefined) return Promise.resolve(cached);
    return this.reads.run(key, async (): Promise<ModelAccountConfigView> => {
      const config = await load();
      this.values.set(key, config);
      this.publish();
      return config;
    });
  }

  subscribe(listener: ModelAccountConfigListener): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  clear(): void {
    const hadValues = this.values.size > 0;
    this.values.clear();
    this.reads.clear();
    if (hadValues) this.publish();
  }

  private publish(): void {
    for (const listener of this.listeners) listener();
  }
}
