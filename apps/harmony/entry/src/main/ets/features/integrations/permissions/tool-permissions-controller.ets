// Loads the effective approval snapshot and saves one app tool choice at a time.
import type { IntegrationSend } from '../catalog/integration-transport';
import type { ApprovalEffectiveView } from '../../../contract/decode-integrations';
import { decodeApprovalEffective } from '../../../contract/decode-integrations';
import { appToolPermissionRequest } from './tool-permission-rules';

export interface ToolPermissionState {
  loading: boolean;
  saving: boolean;
  error: string;
  effective: ApprovalEffectiveView | null;
}

export class ToolPermissionsController {
  private send: IntegrationSend;
  private generation: number = 0;
  private listeners: Set<() => void> = new Set<() => void>();
  private state: ToolPermissionState = { loading: false, saving: false, error: '', effective: null };

  constructor(send: IntegrationSend) {
    this.send = send;
  }

  snapshot(): ToolPermissionState {
    return this.state;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  private publish(): void {
    for (const listener of this.listeners) listener();
  }

  async load(): Promise<boolean> {
    const generation = ++this.generation;
    this.state.loading = true;
    this.state.error = '';
    this.publish();
    try {
      const effective = decodeApprovalEffective(await this.send('approvalRules/effective', {}));
      if (effective === null) throw new Error('Could not load permissions');
      if (generation !== this.generation) return false;
      this.state.effective = effective;
      this.state.loading = false;
      this.publish();
      return true;
    } catch (error) {
      if (generation !== this.generation) return false;
      this.state.loading = false;
      this.state.error = error instanceof Error ? error.message : 'Could not load permissions';
      this.publish();
      return false;
    }
  }

  async change(key: string, permission: string): Promise<boolean> {
    const effective = this.state.effective;
    if (!key || effective === null || this.state.saving) return false;
    const request = appToolPermissionRequest(key, permission, effective.rules, effective.target);
    if (request === null) return true;
    this.state.saving = true;
    this.state.error = '';
    this.publish();
    try {
      await this.send(request.kind === 'set' ? 'approvalRules/set' : 'approvalRules/remove', request.input);
      this.state.saving = false;
      return await this.load();
    } catch (error) {
      this.state.saving = false;
      this.state.error = error instanceof Error ? error.message : 'Could not save permission';
      this.publish();
      return false;
    }
  }

  cancel(): void {
    this.generation += 1;
    this.state.loading = false;
    this.state.saving = false;
    this.publish();
  }
}
