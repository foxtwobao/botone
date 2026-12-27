// Custom tool-source detail: list lookup, Space availability and confirmed removal.
import type { IntegrationSend } from '../catalog/integration-transport';
import { decodeCapabilityInstalls, decodeSpaceChoices } from '../../../contract/decode-integrations';
import type { CapabilityInstallView, NamedChoiceView } from '../../../contract/decode-integrations';
import { availabilitySetInput } from './source-form-rules';

export interface ToolSourceState {
  loading: boolean;
  busy: boolean;
  error: string;
  installs: CapabilityInstallView[];
  spaces: NamedChoiceView[];
}

export class ToolSourceController {
  private send: IntegrationSend;
  private generation: number = 0;
  private listeners: Set<() => void> = new Set<() => void>();
  private state: ToolSourceState = { loading: false, busy: false, error: '', installs: [], spaces: [] };

  constructor(send: IntegrationSend) {
    this.send = send;
  }

  snapshot(): ToolSourceState {
    return this.state;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  private publish(): void {
    for (const listener of this.listeners) listener();
  }

  source(id: string): CapabilityInstallView | null {
    return this.state.installs.find((item: CapabilityInstallView): boolean => item.id === id
      && (item.kind === 'mcp' || item.kind === 'api' || item.kind === 'graphql')) ?? null;
  }

  async load(): Promise<boolean> {
    const generation = ++this.generation;
    this.state.loading = true;
    this.state.error = '';
    this.publish();
    try {
      const values = await Promise.all([this.send('capabilities/list', {}), this.send('spaces/list', {})]);
      const installs = decodeCapabilityInstalls(values[0]);
      const spaces = decodeSpaceChoices(values[1]);
      if (installs === null || spaces === null) throw new Error('Could not load integrations');
      if (generation !== this.generation) return false;
      this.state.installs = installs;
      this.state.spaces = spaces;
      this.state.loading = false;
      this.publish();
      return true;
    } catch (error) {
      if (generation !== this.generation) return false;
      this.state.loading = false;
      this.state.error = error instanceof Error ? error.message : 'Could not load integrations';
      this.publish();
      return false;
    }
  }

  private async mutate(work: () => Promise<void>): Promise<boolean> {
    if (this.state.busy) return false;
    this.state.busy = true;
    this.state.error = '';
    this.publish();
    try {
      await work();
      const loaded = await this.load();
      this.state.busy = false;
      this.publish();
      return loaded;
    } catch (error) {
      this.state.busy = false;
      this.state.error = error instanceof Error ? error.message : 'Could not save';
      this.publish();
      return false;
    }
  }

  async setAvailability(id: string, allSpaces: boolean, spaceIds: string[]): Promise<boolean> {
    return this.mutate(async (): Promise<void> => {
      await this.send('availability/set', availabilitySetInput('install', id, allSpaces, spaceIds));
    });
  }

  async remove(id: string): Promise<boolean> {
    return this.mutate(async (): Promise<void> => {
      const input: Record<string, Object> = {};
      input['id'] = id;
      await this.send('capabilities/remove', input);
    });
  }

  cancel(): void {
    this.generation += 1;
    this.state.loading = false;
    this.publish();
  }
}
