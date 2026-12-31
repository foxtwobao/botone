// When the server deleted the old Space but a normal switch could not land the replacement on
// disk, adopt the fallback Space the delete answer named and report durable only after storage
// matches memory.
import { setSelectedSpace } from './session';
import { saveSelectedSpace, clearSelectedSpace } from './space-selection';
import { spaceStore } from '../stores/space-store';

export async function adoptDeletedSpaceFallback(spaceId: string): Promise<boolean> {
  setSelectedSpace(spaceId);
  spaceStore.noteSelection(spaceId);
  try {
    await saveSelectedSpace(spaceId);
    return true;
  } catch (err) {
    setSelectedSpace('');
    spaceStore.noteSelection('');
    try {
      await clearSelectedSpace();
    } catch (clearErr) {
      return false;
    }
    return false;
  }
}
