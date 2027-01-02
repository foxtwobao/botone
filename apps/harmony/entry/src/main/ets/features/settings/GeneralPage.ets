// B10: General settings (mobile general.tsx): appearance, bot style, the server-admin notice,
// language, haptics, notifications, the inbox and chat preferences. A switch the server
// predates stays hidden; rows for pages HarmonyOS has no counterpart for (theme, app icon, AI
// data sharing) are left out. Account switches save at once and answer with the account.
import { appearance } from '../../uikit/theme';
import { ErrorText } from '../../uikit/controls';
import { ModelMenuRow, ModelPageHeader, ModelSectionLabel, ModelSettingsRow, ModelToggleRow } from '../models/ui/model-controls';
import type { ModelMenuChoice } from '../models/ui/model-controls';
import { t } from '../../i18n/i18n';
import { app } from '../../app/app-state';
import { RpcError, errorText } from '../../net/errors';
import { selectedSpaceId } from '../../net/session';
import { organizationStore } from '../../stores/organization-store';
import { composerModelPickerPreference } from '../../stores/composer-model-picker-preference';
import { putClipboard } from '../chat/bubble-clipboard';
import type { ThreadRoute } from '../chat/thread-route';
import type { AvatarGenerationView } from '../../contract/decode-settings';
import { devicePreferences } from './device/device-preferences';
import type { LiveNotificationSettings } from './device/device-preferences';
import { notificationsEnabled, openNotificationSettings, saveNotificationSettings } from './device/notifications';
import { chatPreferenceInput, updateAccountPreferences } from './account-preferences';
import { avatarSetLabel } from '../bots/bot-look-view';
import {
  AVATAR_SET_REQUEST, BOT_AVATAR_SETS, avatarGeneration, canCreateAvatarDesigner, createAvatarDesigner,
  newAvatarRequestId,
} from './avatar-designer';
import { serverAdminCopy } from './server-admin-copy';
import type { ServerAdminCopyView } from './server-admin-copy';
import { appLocaleLabel } from '../../i18n/ui-locale';
import { currentLocale } from '../../i18n/i18n';

@ComponentV2
export struct GeneralPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Local saving: boolean = false;
  @Local error: string = '';
  @Local generation: AvatarGenerationView | null = null;
  /** Kept until a designer bot exists: a retried request must not create a second one. */
  @Local requestId: string = newAvatarRequestId();
  @Local notificationsAllowed: boolean = true;

  aboutToAppear(): void {
    void this.loadGeneration();
    this.readPermission();
  }

  private async loadGeneration(): Promise<void> {
    try {
      this.generation = await avatarGeneration();
    } catch (err) {
      // Without the answer "Custom…" stays out; the saved styles still work.
      this.generation = null;
    }
  }

  private readPermission(): void {
    this.notificationsAllowed = notificationsEnabled();
  }

  /** The server's own words for a refusal, the message of a local failure, else the fallback. */
  private fail(err: Object | null, fallback: string): void {
    if (err instanceof RpcError) {
      this.error = errorText(err as RpcError, fallback);
    } else if (err instanceof Error && (err as Error).message) {
      this.error = (err as Error).message;
    } else {
      this.error = fallback;
    }
  }

  private async save(input: Record<string, Object>, fallback: string): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.error = '';
    try {
      await updateAccountPreferences(input);
    } catch (err) {
      this.fail(err as Object, fallback);
    } finally {
      this.saving = false;
    }
  }

  private async setHaptics(value: boolean): Promise<void> {
    this.error = '';
    try {
      await devicePreferences.setHaptics(value);
    } catch (err) {
      this.fail(err as Object, t('Could not save'));
    }
  }

  private async setDevice(save: () => Promise<void>): Promise<void> {
    this.error = '';
    try {
      await save();
    } catch (err) {
      this.fail(err as Object, t('Could not save'));
    }
  }

  private async updateNotifications(next: LiveNotificationSettings): Promise<void> {
    this.error = '';
    try {
      await saveNotificationSettings(next, app.abilityContext());
    } catch (err) {
      this.fail(err as Object, t('Could not update notifications'));
    }
    this.readPermission();
  }

  private async openNotificationSettings(): Promise<void> {
    await openNotificationSettings(app.abilityContext());
  }

  private async startDesigner(): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.error = '';
    try {
      const designer = await createAvatarDesigner(this.requestId);
      this.requestId = newAvatarRequestId();
      const route: ThreadRoute = {
        botId: designer.id, groupId: '', title: designer.name, spaceId: selectedSpaceId() || undefined,
        share: { text: t(AVATAR_SET_REQUEST), files: [] },
      };
      this.stack.pushPathByName('chat', route);
    } catch (err) {
      this.fail(err as Object, t("Couldn't start generating avatars"));
    } finally {
      this.saving = false;
    }
  }

  private appearanceChoices(): ModelMenuChoice[] {
    return [
      { key: 'system', label: t('System') }, { key: 'light', label: t('Light') },
      { key: 'dark', label: t('Dark') },
    ];
  }

  private botStyleChoices(): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [];
    for (const set of BOT_AVATAR_SETS) {
      choices.push({ key: set, label: avatarSetLabel(set) });
    }
    if (canCreateAvatarDesigner(this.generation)) {
      choices.push({ key: 'custom', label: t('Custom…') });
    }
    return choices;
  }

  private showAdmin(copy: ServerAdminCopyView): void {
    if (!copy.command) {
      return;
    }
    this.getUIContext().showAlertDialog({
      title: copy.action,
      message: `${copy.instructions}\n\n${copy.command}`,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        {
          value: t('Copy command'),
          fontColor: appearance.tokens().foreground,
          action: (): void => {
            void putClipboard(copy.command).then((copied: boolean): void => {
              if (!copied) {
                this.error = t("Couldn't copy command");
              }
            });
          },
        },
      ],
    });
  }

  build() {
    NavDestination() {
      Column() {
        ModelPageHeader({
          title: t('General'),
          onBack: (): void => { this.stack.pop(); },
        })
        Scroll() {
          Column({ space: 16 }) {
            if (app.me !== null) {
              ModelSectionLabel({ label: t('Appearance') })
              Column() {
                ModelMenuRow({
                  label: t('Appearance'), value: this.appearanceLabel(), choices: this.appearanceChoices(),
                  selected: appearance.preference,
                  onSelect: (key: string): void => { void appearance.setPreference(key); },
                })
              }
              .width('100%')
              .backgroundColor(appearance.tokens().card)
              .borderRadius(12)

              Column() {
                ModelMenuRow({
                  label: t('Bot style'), value: avatarSetLabel(app.me.botAvatarSet ?? 'organic'),
                  choices: this.botStyleChoices(), selected: app.me.botAvatarSet ?? 'organic',
                  disabled: this.saving,
                  onSelect: (key: string): void => {
                    if (key === 'custom') {
                      void this.startDesigner();
                    } else {
                      const input: Record<string, Object> = { 'botAvatarSet': key };
                      void this.save(input, t("Couldn't update bot style"));
                    }
                  },
                })
              }
              .width('100%')
              .backgroundColor(appearance.tokens().card)
              .borderRadius(12)

              if (app.me.serverAdminSetup !== undefined) {
                Column() {
                  ModelSettingsRow({
                    title: this.admin().title, detail: this.admin().detail, value: this.admin().action,
                    chevron: this.admin().command !== '', interactive: this.admin().command !== '',
                    onTap: (): void => { this.showAdmin(this.admin()); },
                  })
                }
                .width('100%')
                .backgroundColor(appearance.tokens().card)
                .borderRadius(12)
              }

              Column() {
                ModelSettingsRow({
                  title: t('Language'), value: this.languageLabel(), chevron: true,
                  onTap: (): void => { this.stack.pushPathByName('language', null); },
                })
                ModelToggleRow({
                  label: t('Haptics'), value: devicePreferences.haptics,
                  disabled: !devicePreferences.loaded,
                  onChange: (value: boolean): void => { void this.setHaptics(value); },
                })
              }
              .width('100%')
              .backgroundColor(appearance.tokens().card)
              .borderRadius(12)

              ModelSectionLabel({ label: t('Notifications') })
              Column() {
                if (!this.notificationsAllowed) {
                  ModelSettingsRow({
                    title: t('Notifications'), detail: t('Notifications are blocked.'), chevron: true,
                    onTap: (): void => { void this.openNotificationSettings(); },
                  })
                }
                ModelToggleRow({
                  label: t('Live working status'), value: devicePreferences.notifications.liveConnection,
                  disabled: !devicePreferences.loaded,
                  onChange: (value: boolean): void => {
                    void this.updateNotifications(this.notificationsWith('liveConnection', value));
                  },
                })
                ModelToggleRow({
                  label: t('Agent messages'), detail: t('Replies and completed work'),
                  value: devicePreferences.notifications.messages, disabled: !devicePreferences.loaded,
                  onChange: (value: boolean): void => {
                    void this.updateNotifications(this.notificationsWith('messages', value));
                  },
                })
                ModelToggleRow({
                  label: t('Scheduled tasks'), value: devicePreferences.notifications.scheduledTasks,
                  disabled: !devicePreferences.loaded,
                  onChange: (value: boolean): void => {
                    void this.updateNotifications(this.notificationsWith('scheduledTasks', value));
                  },
                })
                ModelToggleRow({
                  label: t('Needs attention'), detail: t('Questions, approvals, takeover'),
                  value: devicePreferences.notifications.needsAttention, disabled: !devicePreferences.loaded,
                  onChange: (value: boolean): void => {
                    void this.updateNotifications(this.notificationsWith('needsAttention', value));
                  },
                })
                if (app.me.chatPreferences?.notificationSounds !== undefined) {
                  ModelToggleRow({
                    label: t('Notification sounds'), value: app.me.chatPreferences.notificationSounds === true,
                    disabled: this.saving,
                    onChange: (value: boolean): void => {
                      void this.save(chatPreferenceInput('notificationSounds', value), t('Could not save'));
                    },
                  })
                }
                ModelSettingsRow({
                  title: t('Notification settings'), chevron: true,
                  onTap: (): void => { void this.openNotificationSettings(); },
                })
              }
              .width('100%')
              .backgroundColor(appearance.tokens().card)
              .borderRadius(12)

              if ((organizationStore.list?.organizations.length ?? 0) > 1
                && app.me.chatPreferences?.unifiedInbox !== undefined) {
                ModelSectionLabel({ label: t('Inbox') })
                Column() {
                  ModelToggleRow({
                    label: t('Unified inbox'), value: app.me.chatPreferences.unifiedInbox === true,
                    disabled: this.saving,
                    onChange: (value: boolean): void => {
                      void this.save(chatPreferenceInput('unifiedInbox', value), t('Could not save'));
                    },
                  })
                }
                .width('100%')
                .backgroundColor(appearance.tokens().card)
                .borderRadius(12)
              }

              Column() {
                if (app.me.chatPreferences?.shortReplies !== undefined) {
                  ModelToggleRow({
                    label: t('Short replies in new chats'), value: app.me.chatPreferences.shortReplies === true,
                    disabled: this.saving,
                    onChange: (value: boolean): void => {
                      void this.save(chatPreferenceInput('shortReplies', value), t('Could not save'));
                    },
                  })
                }
                ModelToggleRow({
                  label: t('Stream replies'),
                  value: app.me.chatPreferences?.streamReplies ?? devicePreferences.streamReplies,
                  disabled: this.saving,
                  onChange: (value: boolean): void => { void this.setStreamReplies(value); },
                })
                ModelToggleRow({
                  label: t('Model picker in chat'),
                  value: app.me.chatPreferences?.composerModelPicker ?? composerModelPickerPreference.value,
                  disabled: this.saving,
                  onChange: (value: boolean): void => { void this.setModelPicker(value); },
                })
                ModelToggleRow({
                  label: t('Send with Enter'), detail: t('Hardware keyboard'), value: devicePreferences.enterToSend,
                  onChange: (value: boolean): void => {
                    void this.setDevice((): Promise<void> => devicePreferences.setEnterToSend(value));
                  },
                })
                ModelToggleRow({
                  label: t('Load web images automatically'), value: devicePreferences.remoteImages === 'on',
                  onChange: (value: boolean): void => {
                    void this.setDevice((): Promise<void> => devicePreferences.setRemoteImages(value));
                  },
                })
                if (app.me.chatPreferences?.openLinksWithoutPrompt !== undefined) {
                  ModelToggleRow({
                    label: t('Open links without asking'),
                    detail: t('A link from a bot can lead somewhere other than it shows.'),
                    value: app.me.chatPreferences.openLinksWithoutPrompt === true,
                    disabled: this.saving,
                    onChange: (value: boolean): void => {
                      void this.save(chatPreferenceInput('openLinksWithoutPrompt', value), t('Could not save'));
                    },
                  })
                }
                ModelSettingsRow({
                  title: t('Import an agent'), chevron: true,
                  onTap: (): void => { this.stack.pushPathByName('agentImport', null); },
                })
              }
              .width('100%')
              .backgroundColor(appearance.tokens().card)
              .borderRadius(12)

              ErrorText({ message: this.error })
            }
          }
          .width('100%')
          .padding({ left: 20, right: 20, bottom: 24 })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
    // Back from the system's notification page: the blocked row follows the new answer.
    .onShown((): void => { this.readPermission(); })
  }

  private appearanceLabel(): string {
    const pref: string = appearance.preference;
    return pref === 'light' ? t('Light') : pref === 'dark' ? t('Dark') : t('System');
  }

  private languageLabel(): string {
    return appLocaleLabel(currentLocale());
  }

  private admin(): ServerAdminCopyView {
    const setup = app.me?.serverAdminSetup;
    return setup === undefined
      ? serverAdminCopy({ role: 'member' }, '') : serverAdminCopy(setup, app.me?.email ?? '');
  }

  private notificationsWith(key: string, value: boolean): LiveNotificationSettings {
    const current: LiveNotificationSettings = devicePreferences.notifications;
    const next: LiveNotificationSettings = {
      liveConnection: current.liveConnection, messages: current.messages,
      scheduledTasks: current.scheduledTasks, needsAttention: current.needsAttention,
    };
    if (key === 'liveConnection') {
      next.liveConnection = value;
    }
    if (key === 'messages') {
      next.messages = value;
    }
    if (key === 'scheduledTasks') {
      next.scheduledTasks = value;
    }
    if (key === 'needsAttention') {
      next.needsAttention = value;
    }
    return next;
  }

  /** The account's choice when it made one; otherwise this device's, as upstream does. */
  private async setStreamReplies(value: boolean): Promise<void> {
    if (app.me?.chatPreferences?.streamReplies !== null
      && app.me?.chatPreferences?.streamReplies !== undefined) {
      await this.save(chatPreferenceInput('streamReplies', value), t('Could not save'));
      return;
    }
    await this.setDevice((): Promise<void> => devicePreferences.setStreamReplies(value));
  }

  private async setModelPicker(value: boolean): Promise<void> {
    if (app.me?.chatPreferences?.composerModelPicker !== null
      && app.me?.chatPreferences?.composerModelPicker !== undefined) {
      await this.save(chatPreferenceInput('composerModelPicker', value), t('Could not save'));
      return;
    }
    await this.setDevice((): Promise<void> => composerModelPickerPreference.set(value));
  }
}
