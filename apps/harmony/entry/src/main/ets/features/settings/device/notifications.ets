// B10: the notification controls of General on Notification Kit (mobile lib/notifications/
// live-notifications.ts). Turning on the live working status asks the system for the notification
// permission first, and the system's own notification page is where a refusal is undone. The
// saved categories are what B21's notification service reads; nothing is posted from here.
import { notificationManager } from '@kit.NotificationKit';
import type { common } from '@kit.AbilityKit';
import { t } from '../../../i18n/i18n';
import { devicePreferences } from './device-preferences';
import type { LiveNotificationSettings } from './device-preferences';

/** Whether the system lets this app show notifications. */
export function notificationsEnabled(): boolean {
  try {
    return notificationManager.isNotificationEnabledSync();
  } catch (err) {
    // A system that cannot say answers no: the row then offers its settings page.
    return false;
  }
}

/** Saves the categories; a live working status needs the permission, so it is asked first. */
export async function saveNotificationSettings(value: LiveNotificationSettings,
  context: common.UIAbilityContext | null): Promise<void> {
  if (value.liveConnection && !notificationsEnabled()) {
    if (context === null) {
      throw new Error(t('Notifications are blocked.'));
    }
    try {
      await notificationManager.requestEnableNotification(context);
    } catch (err) {
      // The person declined the system dialog, or the system refused.
      throw new Error(t('Notifications are blocked.'));
    }
  }
  await devicePreferences.setNotifications(value);
}

/** Opens this app's page in the system's notification settings. */
export async function openNotificationSettings(context: common.UIAbilityContext | null): Promise<void> {
  if (context === null) {
    return;
  }
  try {
    await notificationManager.openNotificationSettings(context);
  } catch (err) {
    // A device without that page keeps its switches; the copy stays saved.
  }
}
