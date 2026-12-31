// Once an organization is gone the normal switcher's rollback would restore a deleted Space.
// Verify the replacement before publishing it and keep a failed recovery separate from deletion.
import { decodeSpaceNavigation, decodeSpaceSummaries } from '../contract/decode';
import { spaceStore } from '../stores/space-store';
import { RpcError } from './errors';
import { captureContext, rpc } from './rpc';
import { currentSessionGeneration, currentSpaceSelectionGeneration, selectedSpaceId, setSelectedSpace } from './session';
import { removeStoredSpace, saveSelectedSpace } from './space-selection';

export class DeletedSpaceFallback {
  private session: number = currentSessionGeneration();
  private target: string;

  constructor(target: string) {
    this.target = target;
  }

  private owns(claim: number): boolean {
    return this.session === currentSessionGeneration() && claim === currentSpaceSelectionGeneration();
  }

  async recover(): Promise<boolean> {
    if (this.session !== currentSessionGeneration()) return false;
    // With no selection a retry asks the server for its current default, never the refused id.
    if (selectedSpaceId() !== this.target) setSelectedSpace(this.target);
    const claim = currentSpaceSelectionGeneration();
    let value: Object;
    try {
      if (this.target) {
        const context = await captureContext(this.target);
        if (!this.owns(claim)) return false;
        value = await rpc('spaces/list', {}, { context: context });
      } else {
        value = await rpc('spaces/list', {});
      }
    } catch (err) {
      if (this.owns(claim) && err instanceof RpcError && (err as RpcError).status === 401) {
        await this.refused();
      }
      return false;
    }
    if (!this.owns(claim)) return false;
    const navigation = decodeSpaceNavigation(value);
    if (navigation === null) return false;
    if (this.target && navigation.currentId !== this.target) {
      await this.refused();
      return false;
    }
    this.target = navigation.currentId;
    if (selectedSpaceId() !== this.target) setSelectedSpace(this.target);
    const selection = currentSpaceSelectionGeneration();
    try {
      await saveSelectedSpace(this.target);
    } catch (err) {
      if (!this.owns(selection)) return false;
      try {
        await removeStoredSpace();
        if (!this.owns(selection)) return false;
        await saveSelectedSpace(this.target);
      } catch (storageError) {
        return false;
      }
    }
    if (!this.owns(selection)) return false;
    spaceStore.updateFromNavigation(navigation, decodeSpaceSummaries(value));
    return true;
  }

  private async refused(): Promise<void> {
    this.target = '';
    setSelectedSpace('');
    await removeStoredSpace();
  }
}
