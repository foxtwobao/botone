// Device fallback for the server account's nullable composerModelPicker preference (B10 owns its UI).
import { preferences } from '@kit.ArkData';
import type { common } from '@kit.AbilityKit';

const PREFS_NAME = 'rakazo.composer';
const PREF_KEY = 'rakazo.composerModelPicker';

@ObservedV2
export class ComposerModelPickerPreference {
  @Trace value: boolean = false;
  private store: preferences.Preferences | null = null;

  async init(context: common.Context): Promise<void> {
    try {
      this.store = await preferences.getPreferences(context, PREFS_NAME);
      const stored = await this.store.get(PREF_KEY, false);
      this.value = stored === true;
    } catch (err) {
      this.value = false;
    }
  }

  async set(value: boolean): Promise<void> {
    this.value = value;
    if (this.store === null) return;
    try {
      await this.store.put(PREF_KEY, value);
      await this.store.flush();
    } catch (err) {
      // The in-memory choice still applies until the next launch.
    }
  }
}

export const composerModelPickerPreference: ComposerModelPickerPreference =
  new ComposerModelPickerPreference();
