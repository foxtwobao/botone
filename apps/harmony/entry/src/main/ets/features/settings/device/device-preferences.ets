// B10: the device-level switches of General: haptics, remote images, Enter to send and the
// notification categories. One preferences file under the keys the mobile app's SecureStore
// uses, so a choice reads the same on either client. A write that fails rejects to the caller,
// which keeps the in-memory choice until the next launch; nothing here waits on a timer.
import { preferences } from '@kit.ArkData';
import type { common } from '@kit.AbilityKit';
import { t } from '../../../i18n/i18n';

const PREFS_NAME = 'rakazo.device';
const HAPTICS_KEY = 'rakazo.haptics';
const REMOTE_IMAGES_KEY = 'rakazo.loadRemoteImages';
const ENTER_TO_SEND_KEY = 'rakazo.composerEnterToSend';
const STREAM_KEY = 'rakazo.responseStreaming';
const NOTIFICATIONS_KEY = 'rakazo.liveNotifications';

/** Which events notify while the app runs: the four categories the mobile app's switch rows name. */
export interface LiveNotificationSettings {
  liveConnection: boolean;
  messages: boolean;
  scheduledTasks: boolean;
  needsAttention: boolean;
}

export function defaultNotificationSettings(): LiveNotificationSettings {
  return { liveConnection: false, messages: true, scheduledTasks: true, needsAttention: true };
}

/** on | off. Absent and anything but an explicit "off" read as on (core normalizeRemoteImagesPreference). */
export function normalizeRemoteImagesPreference(raw: string | null): string {
  return raw === null || raw.trim().toLowerCase() === 'on' ? 'on' : 'off';
}

/** The stored categories; a damaged value reads as the defaults. */
export function parseNotificationSettings(raw: string): LiveNotificationSettings {
  const defaults = defaultNotificationSettings();
  if (!raw) {
    return defaults;
  }
  try {
    const value: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
    const keys: string[] = ['liveConnection', 'messages', 'scheduledTasks', 'needsAttention'];
    for (const key of keys) {
      if (typeof value[key] === 'boolean') {
        if (key === 'liveConnection') defaults.liveConnection = value[key] as boolean;
        if (key === 'messages') defaults.messages = value[key] as boolean;
        if (key === 'scheduledTasks') defaults.scheduledTasks = value[key] as boolean;
        if (key === 'needsAttention') defaults.needsAttention = value[key] as boolean;
      }
    }
  } catch (err) {
    // Not a stored setting this release wrote; the defaults stand.
  }
  return defaults;
}

@ObservedV2
export class DevicePreferences {
  @Trace haptics: boolean = true;
  /** Off until the stored choice is read: no remote image loads before then. */
  @Trace remoteImages: string = 'off';
  @Trace enterToSend: boolean = true;
  /** The device's fallback while the account leaves Stream replies to it (core default: off). */
  @Trace streamReplies: boolean = false;
  @Trace notifications: LiveNotificationSettings = defaultNotificationSettings();
  /** True once the stored choices were read; until then a switch shows its default and no haptic fires. */
  @Trace loaded: boolean = false;
  private store: preferences.Preferences | null = null;

  async init(context: common.Context): Promise<void> {
    try {
      this.store = await preferences.getPreferences(context, PREFS_NAME);
      this.haptics = (await this.store.get(HAPTICS_KEY, 'true')) !== 'false';
      this.remoteImages = normalizeRemoteImagesPreference(await this.text(REMOTE_IMAGES_KEY, 'on'));
      this.enterToSend = (await this.store.get(ENTER_TO_SEND_KEY, true)) !== false;
      this.streamReplies = (await this.text(STREAM_KEY, 'off')).trim().toLowerCase() === 'on';
      this.notifications = parseNotificationSettings(await this.text(NOTIFICATIONS_KEY, ''));
    } catch (err) {
      // Without a readable store the defaults apply for this launch.
    }
    this.remoteImages = normalizeRemoteImagesPreference(this.remoteImages);
    this.loaded = true;
  }

  /** The stored text, or the fallback when there is none or the store cannot say. */
  private async text(key: string, fallback: string): Promise<string> {
    const store: preferences.Preferences | null = this.store;
    if (store === null) {
      return fallback;
    }
    try {
      const value: preferences.ValueType = await store.get(key, fallback);
      return typeof value === 'string' ? value as string : fallback;
    } catch (err) {
      // One unreadable choice reads as unset; the others still load.
      return fallback;
    }
  }

  private async put(key: string, value: string): Promise<void> {
    const store: preferences.Preferences | null = this.store;
    if (store === null) {
      throw new Error(t('Could not save'));
    }
    try {
      await store.put(key, value);
      await store.flush();
    } catch (err) {
      // The choice applies until the next launch; the caller says it was not saved.
      throw new Error(t('Could not save'));
    }
  }

  async setHaptics(value: boolean): Promise<void> {
    this.haptics = value;
    await this.put(HAPTICS_KEY, String(value));
  }

  async setRemoteImages(value: boolean): Promise<void> {
    this.remoteImages = value ? 'on' : 'off';
    await this.put(REMOTE_IMAGES_KEY, this.remoteImages);
  }

  async setEnterToSend(value: boolean): Promise<void> {
    this.enterToSend = value;
    await this.put(ENTER_TO_SEND_KEY, String(value));
  }

  async setStreamReplies(value: boolean): Promise<void> {
    this.streamReplies = value;
    await this.put(STREAM_KEY, value ? 'on' : 'off');
  }

  async setNotifications(value: LiveNotificationSettings): Promise<void> {
    this.notifications = parseNotificationSettings(JSON.stringify(value));
    await this.put(NOTIFICATIONS_KEY, JSON.stringify(value));
  }
}

export const devicePreferences: DevicePreferences = new DevicePreferences();
