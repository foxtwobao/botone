// Shared native lifecycle for role reads and writes: optimistic patches, one write queue per scope,
// and generations that keep an old load or save response from replacing newer state.
import type { ModelCatalogEntryView } from '../../../contract/decode';
import type { ModelRoleView } from '../../../contract/decode-models';
import type { ModelRolePatch } from './model-role-rules';

export interface ModelRoleTransport {
  load: () => Promise<ModelRoleView>;
  catalog: () => Promise<ModelCatalogEntryView[]>;
  save: (patch: ModelRolePatch) => Promise<ModelRoleView>;
}

export interface ModelRoleState {
  settings: ModelRoleView | null;
  catalog: ModelCatalogEntryView[];
  busy: boolean;
  stale: boolean;
  error: string | null;
}

interface SaveQueue {
  tail: Promise<void>;
  failures: number;
}

const pendingWrites: Map<string, SaveQueue> = new Map<string, SaveQueue>();

function mergeSettings(current: ModelRoleView, patch: ModelRolePatch): ModelRoleView {
  const next: ModelRoleView = {
    primary: Object.keys(patch).includes('primary') ? patch.primary ?? null : current.primary,
    backups: patch.backups !== undefined ? patch.backups : current.backups,
  };
  if (current.deploymentPrimary !== undefined) next.deploymentPrimary = current.deploymentPrimary;
  if (current.deploymentIncluded !== undefined) next.deploymentIncluded = current.deploymentIncluded;
  if (current.seesImages !== undefined) next.seesImages = current.seesImages;
  return next;
}

export class ModelRoleController {
  private transport: ModelRoleTransport;
  private scopeKey: string;
  private state: ModelRoleState;
  private generation: number = 0;
  private confirmed: ModelRoleView | null = null;
  private loading: Promise<void> | null = null;
  private listeners: Set<() => void> = new Set<() => void>();

  constructor(transport: ModelRoleTransport, scopeKey: string) {
    this.transport = transport;
    this.scopeKey = scopeKey;
    this.state = { settings: null, catalog: [], busy: true, stale: false, error: null };
  }

  snapshot(): ModelRoleState {
    return this.state;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  private publish(settings: ModelRoleView | null | undefined,
    catalog: ModelCatalogEntryView[] | undefined, busy: boolean | undefined,
    stale: boolean | undefined, error: string | null | undefined): void {
    this.state = {
      settings: settings === undefined ? this.state.settings : settings,
      catalog: catalog === undefined ? this.state.catalog : catalog,
      busy: busy === undefined ? this.state.busy : busy,
      stale: stale === undefined ? this.state.stale : stale,
      error: error === undefined ? this.state.error : error,
    };
    for (const listener of this.listeners) listener();
  }

  load(): Promise<void> {
    const current = ++this.generation;
    this.publish(undefined, undefined, true, undefined, null);
    this.loading = this.fetchSettings(current);
    return this.loading;
  }

  private async fetchSettings(current: number): Promise<void> {
    try {
      const pending = pendingWrites.get(this.scopeKey);
      if (pending !== undefined) await pending.tail;
      const values = await Promise.all([this.transport.load(), this.transport.catalog()]);
      if (current === this.generation) {
        this.confirmed = values[0];
        this.publish(values[0], values[1], false, false, undefined);
      }
    } catch (error) {
      if (current === this.generation) {
        const message = error instanceof Error ? error.message : 'Could not load models';
        this.publish(undefined, undefined, false, true, message);
      }
    }
  }

  async save(update: (settings: ModelRoleView) => ModelRolePatch): Promise<void> {
    while (this.state.busy && this.loading !== null) {
      const settled = this.loading;
      await settled;
      if (this.loading === settled) break;
    }
    if (this.state.busy || this.state.stale || this.state.settings === null) return;
    const patch = update(this.state.settings);
    if (Object.keys(patch).length === 0) return;
    const current = this.generation;
    this.publish(mergeSettings(this.state.settings, patch), undefined, undefined, undefined, null);
    const queue = pendingWrites.get(this.scopeKey) ?? { tail: Promise.resolve(), failures: 0 };
    const failures = queue.failures;
    const write = queue.tail.then(async (): Promise<void> => {
      if (failures !== queue.failures) return;
      try {
        this.confirmed = await this.transport.save(patch);
      } catch (error) {
        queue.failures += 1;
        if (current === this.generation) {
          const message = error instanceof Error ? error.message : 'Could not save models';
          this.publish(this.confirmed, undefined, undefined, undefined, message);
        }
      }
    });
    queue.tail = write;
    pendingWrites.set(this.scopeKey, queue);
    await write;
    if (queue.tail === write) {
      pendingWrites.delete(this.scopeKey);
      if (current === this.generation && failures === queue.failures && this.confirmed !== null) {
        this.publish(this.confirmed, undefined, undefined, undefined, undefined);
      }
    }
  }
}
