// Where the voice choices live on this device (M7): the app's preferences file "rakazo.voice".
// Mobile keeps the device-voice choice in its secure store under DEVICE_VOICE_KEY and the bots'
// voices in a document file of its own; both are plain preferences here (neither is a secret).
import { preferences } from '@kit.ArkData';
import type { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import type { VoiceChoiceStore } from './device-voice';

const PREFS_NAME = 'rakazo.voice';
/** The bots' assigned device voices, one JSON object of botId → voice identifier. */
export const BOT_VOICES_KEY = 'rakazo.bot-voices';

let store: preferences.Preferences | null = null;

/** True when the file opened; false leaves the choices in their defaults and nothing saved. */
export async function initVoicePrefs(context: common.Context): Promise<boolean> {
  try {
    store = await preferences.getPreferences(context, PREFS_NAME);
    return true;
  } catch (err) {
    store = null;
    return false;
  }
}

/** The device-voice choice's key/value store over the preferences file. */
export const voiceChoiceStore: VoiceChoiceStore = {
  async get(key: string): Promise<string | null> {
    if (store === null) {
      throw new Error('Voice preferences are unavailable');
    }
    try {
      const value = await store.get(key, '');
      return typeof value === 'string' && value ? value as string : null;
    } catch (err) {
      // A read that fails reads as unset, so the caller's own default applies.
      hilog.warn(0, 'Voice', 'Could not read the voice choice');
      return null;
    }
  },
  async put(key: string, value: string): Promise<void> {
    if (store === null) {
      throw new Error('Voice preferences are unavailable');
    }
    try {
      await store.put(key, value);
      await store.flush();
    } catch (err) {
      // A failed save is a failure the caller sees, not a silent no-op.
      throw new Error('Could not save the voice choice');
    }
  },
  async 'delete'(key: string): Promise<void> {
    if (store === null) {
      throw new Error('Voice preferences are unavailable');
    }
    try {
      await store.delete(key);
      await store.flush();
    } catch (err) {
      // A failed delete is a failure the caller sees, not a silent no-op.
      throw new Error('Could not clear the voice choice');
    }
  },
};

/** The bots' assigned voices; an unreadable or empty file reads as none. */
export async function loadBotVoices(): Promise<Record<string, Object> | null> {
  if (store === null) {
    return null;
  }
  let stored: Object = '';
  try {
    stored = await store.get(BOT_VOICES_KEY, '');
  } catch (err) {
    // An unreadable file reads as none, as the signature promises.
    hilog.warn(0, 'Voice', 'Could not read the assigned voices');
    return null;
  }
  if (typeof stored !== 'string' || !stored) {
    return null;
  }
  const text = stored as string;
  let parsed: Object;
  try {
    parsed = JSON.parse(text);
  } catch (err) {
    return null;
  }
  if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
    return null;
  }
  const record = parsed as Record<string, Object>;
  const assignments: Record<string, Object> = {};
  for (const key of Object.keys(record)) {
    const value = record[key];
    if (typeof value === 'string' && value) {
      // Older builds stored automatic assignments as bare strings; keep them as such.
      assignments[key] = value as string;
    } else if (value !== null && typeof value === 'object' && !Array.isArray(value)) {
      const chosen = (value as Record<string, Object>)['chosen'];
      if (typeof chosen === 'string' && chosen) {
        const explicit: Record<string, Object> = {};
        explicit['chosen'] = chosen as string;
        assignments[key] = explicit;
      }
    }
  }
  return assignments;
}

/** Saves the bots' assigned voices; a failed save leaves what was last saved. */
export async function saveBotVoices(assignments: Record<string, Object>): Promise<void> {
  if (store === null) {
    return;
  }
  try {
    await store.put(BOT_VOICES_KEY, JSON.stringify(assignments));
    await store.flush();
  } catch (err) {
    // A failed save leaves what was last saved, as the line above says.
    hilog.warn(0, 'Voice', 'Could not save the assigned voices');
  }
}
