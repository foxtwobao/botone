import { rpc, captureContext } from '../net/rpc';
import { errorText, RpcError } from '../net/errors';
import { currentScope, requestScope } from '../query/query-cache';
import { cachedArtifactById } from '../net/artifact-cache';
import { subscribeSpaceChange } from '../realtime/roster';
import { decodeArtifact, decodeArtifactVersions } from '../contract/decode-artifacts';
import type { ArtifactView } from '../contract/decode-artifacts';
import { selectedArtifactVersion } from '../features/artifacts/artifact-rules';
import { computeArtifactPreview } from '../features/artifacts/artifact-preview';
import type { ArtifactPreviewContent } from '../features/artifacts/artifact-preview';

@ObservedV2
export class ArtifactDetailStore {
  @Trace versions: ArtifactView[] = [];
  @Trace artifact: ArtifactView | null = null;
  @Trace preview: ArtifactPreviewContent | null = null;
  @Trace loading: boolean = false;
  @Trace error: string = '';
  @Trace unavailable: boolean = false;
  @Trace deleting: boolean = false;
  @Trace deleteError: string = '';
  @Trace deleted: boolean = false;
  private familyId: string = '';
  private requestedId: string = '';
  private requestedVersion: number = 0;
  private generation: number = 0;
  private offChanges: (() => void) | null = null;

  open(artifactId: string, version: number = 0, exact: boolean = false): void {
    if (this.familyId === artifactId && this.requestedVersion === version
      && this.requestedId === (exact ? artifactId : '')) return;
    this.familyId = artifactId;
    this.requestedId = exact ? artifactId : '';
    this.requestedVersion = version;
    this.versions = [];
    this.artifact = null;
    this.preview = null;
    this.error = '';
    this.deleted = false;
  }

  start(): void {
    if (this.offChanges !== null) return;
    this.offChanges = subscribeSpaceChange((kind: string): void => {
      if (kind === 'artifacts') void this.load();
    });
  }

  stop(): void {
    this.offChanges?.();
    this.offChanges = null;
    this.generation += 1;
  }

  async load(): Promise<void> {
    if (!this.familyId) return;
    const generation = ++this.generation;
    const scope = currentScope();
    this.loading = true;
    this.error = '';
    this.unavailable = false;
    try {
      const context = await captureContext();
      const body: Record<string, Object> = {};
      body['familyId'] = this.familyId;
      const value = await rpc('artifacts/listVersions', body, { context: context });
      if (generation !== this.generation) return;
      if (currentScope() !== scope || requestScope(context) !== scope) return;
      const versions = decodeArtifactVersions(value);
      if (versions === null) throw new RpcError('Unexpected response from the server');
      const selected = selectedArtifactVersion(versions, this.requestedId, this.requestedVersion);
      if (selected === null) throw new RpcError('This artifact is no longer available.', 404, 'NOT_FOUND');
      this.versions = versions;
      this.artifact = selected;
      await this.readContent(selected, generation, scope);
    } catch (err) {
      if (generation !== this.generation) return;
      this.presentError(err);
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  async selectVersion(id: string): Promise<void> {
    const selected = this.versions.find((item: ArtifactView): boolean => item.id === id);
    if (selected === undefined || selected.id === this.artifact?.id && this.preview !== null) return;
    const generation = ++this.generation;
    const scope = currentScope();
    this.requestedId = id;
    this.requestedVersion = 0;
    this.artifact = selected;
    this.preview = null;
    this.error = '';
    this.loading = true;
    try {
      await this.readContent(selected, generation, scope);
    } catch (err) {
      if (generation === this.generation) this.presentError(err);
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  private async readContent(selected: ArtifactView, generation: number, scope: string): Promise<void> {
    const context = this.hostContext;
    if (context === null) throw new RpcError('No file context');
    const downloaded = await cachedArtifactById(context, selected.id, selected.mimeType);
    if (generation !== this.generation || currentScope() !== scope) return;
    const artifact = decodeArtifact(downloaded.metadata);
    if (artifact === null || artifact.id !== selected.id) {
      throw new RpcError('Unexpected response from the server');
    }
    const preview = computeArtifactPreview(artifact, downloaded.path);
    if (generation !== this.generation || currentScope() !== scope) return;
    this.artifact = artifact;
    this.preview = preview;
  }

  /** Set by the page once; device tests provide the application context directly. */
  hostContext: Context | null = null;

  private presentError(error: Object | null): void {
    const rpcError = error instanceof RpcError ? error as RpcError : null;
    this.unavailable = rpcError !== null && (rpcError.status === 401 || rpcError.status === 403
      || rpcError.code === 'NOT_FOUND');
    this.error = errorText(rpcError ?? new RpcError(String(error)));
  }

  async remove(): Promise<boolean> {
    if (this.deleting || this.artifact === null) return false;
    this.deleting = true;
    this.deleteError = '';
    const id = this.artifact.id;
    try {
      const body: Record<string, Object> = {};
      body['artifactId'] = id;
      await rpc('artifacts/remove', body);
      this.deleted = true;
      this.generation += 1;
      return true;
    } catch (err) {
      this.deleteError = errorText(err instanceof RpcError ? err as RpcError : new RpcError(String(err)));
      return false;
    } finally {
      this.deleting = false;
    }
  }
}
