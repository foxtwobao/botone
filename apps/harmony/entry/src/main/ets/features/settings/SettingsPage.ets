// SettingsPage (design §7.2 M4, B10): the signed-in account's settings, grouped as upstream's
// account screen: the account, the core settings, the organization and server, the voice, the
// shortcuts, usage and allowances, the support links, and sign-out as the one destructive action.
// Read-first: rows are calm summaries, usage is re-read on each visit, and nothing polls. A row
// exists only where its page exists on HarmonyOS. Copy reuses catalog msgids; the locale names are
// product data (each language in its own name, the same in every locale).
import { bundleManager } from '@kit.AbilityKit';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { appearance } from '../../uikit/theme';
import { t, currentLocale } from '../../i18n/i18n';
import { app } from '../../app/app-state';
import { signOut } from '../../net/auth';
import { errorText, RpcError } from '../../net/errors';
import { currentApiBase } from '../../net/server-store';
import { displaySavedServer } from '../../net/endpoint';
import { selectedSpaceId } from '../../net/session';
import { spaceStore } from '../../stores/space-store';
import { outbox } from '../../outbox/outbox';
import { ModelSettingsRow } from '../models/ui/model-controls';
import type { ThreadRoute } from '../chat/thread-route';
import { OrganizationRow } from '../organizations/OrganizationRow';
import { ApprovalRows } from './ApprovalRows';
import { refreshAccount } from './account-preferences';
import { parseLabs } from './labs-rules';
import { UsageSections } from './usage/UsageSections';
import { spendingLimitSummary } from './usage/usage-rules';
import { usageStore } from './usage/usage-store';
import {
  canWriteReview, formatNativeVersionLabel, installedBundleName, openStoreListing, openWriteReview,
  storeUpdateAvailable,
} from './support/app-update';
import {
  CHANGELOG_URL, FEEDBACK_ISSUE_URL, PRIORITY_SUPPORT_URL, SELF_HOST_URL, SUPPORT_EMAIL,
  SUPPORTER_URL, selfHosted,
} from './support/support-links';

@ComponentV2
export struct SettingsPage {
  @Param stack: NavPathStack = new NavPathStack();
  /** `usage` opens on the usage view, which also lists single models. */
  @Param focus: string = '';
  @Local signingOut: boolean = false;
  @Local error: string = '';
  @Local version: string = '';
  @Local bundleName: string = '';
  @Local storeUpdate: boolean = false;
  /** Counts this screen's visits, so rows re-read what another page may have changed. */
  @Local visit: number = 0;

  aboutToAppear(): void {
    void this.loadAbout();
    void refreshAccount().catch((): void => {});
    void usageStore.load(this.focus === 'usage');
  }

  private async loadAbout(): Promise<void> {
    try {
      const info = await bundleManager.getBundleInfoForSelf(0);
      this.version = formatNativeVersionLabel(info.versionName, String(info.versionCode));
    } catch (err) {
      this.version = '';
    }
    this.bundleName = await installedBundleName();
    this.storeUpdate = await storeUpdateAvailable(app.abilityContext());
  }

  private async doSignOut(): Promise<void> {
    if (this.signingOut) {
      return;
    }
    if (outbox.hasUnsent()) {
      // Unsent messages die with the session; the one destructive surprise gets one confirm (B3).
      this.getUIContext().showAlertDialog({
        title: t('Unsent messages'),
        message: t('Signing out deletes unsent messages.'),
        autoCancel: true,
        alignment: DialogAlignment.Center,
        buttons: [
          {
            value: t('Cancel'),
            fontColor: appearance.tokens().mutedForeground,
            action: (): void => {},
          },
          {
            value: t('Sign out anyway'),
            fontColor: appearance.tokens().destructive,
            action: (): void => {
              void this.signOutNow();
            },
          },
        ],
      });
      return;
    }
    await this.signOutNow();
  }

  private async signOutNow(): Promise<void> {
    if (this.signingOut) {
      return;
    }
    this.signingOut = true;
    this.error = '';
    try {
      await signOut();
      // The session phase swap only replaces the root screen; this pushed destination must go or
      // it stays on top of the sign-in page (verified on device).
      this.stack.clear();
    } catch (err) {
      const rpcError = err instanceof RpcError ? err as RpcError : null;
      this.error = rpcError !== null ? errorText(rpcError)
        : err instanceof Error ? (err as Error).message : t('Could not continue');
    } finally {
      this.signingOut = false;
    }
  }

  private open(name: string, inSpace: boolean = false): void {
    const route: ThreadRoute = {
      botId: '', groupId: '', title: '', spaceId: inSpace ? selectedSpaceId() || undefined : undefined,
    };
    this.stack.pushPathByName(name, route);
  }

  /** First-party links are the app's own, so they open without the untrusted-site prompt. */
  private openUrl(address: string): void {
    void app.openExternal(address);
  }

  private sendFeedback(): void {
    if (app.me === null) {
      return;
    }
    if (app.me.billingEnabled === true) {
      this.stack.pushPathByName('feedback', null);
      return;
    }
    // A self-hosted server takes no feedback: the project's issue tracker and support mail do.
    this.getUIContext().showAlertDialog({
      title: t('Send feedback'),
      message: t('Open a GitHub issue or email {email}.', { 'email': SUPPORT_EMAIL }),
      autoCancel: true,
      alignment: DialogAlignment.Center,
      buttons: [
        {
          value: t('Open a GitHub issue'),
          fontColor: appearance.tokens().foreground,
          action: (): void => { this.openUrl(FEEDBACK_ISSUE_URL); },
        },
        {
          value: t('Email us'),
          fontColor: appearance.tokens().foreground,
          action: (): void => {
            void app.openExternal(`mailto:${SUPPORT_EMAIL}`).then((opened: boolean): void => {
              if (!opened) {
                this.getUIContext().showAlertDialog({
                  title: t('Email us'), message: SUPPORT_EMAIL, autoCancel: true,
                  alignment: DialogAlignment.Center,
                });
              }
            });
          },
        },
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
      ],
    });
  }

  private supportRakazo(): void {
    this.getUIContext().showAlertDialog({
      title: t('Support Rakazo'),
      message: t('Rakazo is free to self-host. If you\'d like to support it, '
        + 'subscribers can email support@rakazo.com for help.'),
      autoCancel: true,
      alignment: DialogAlignment.Center,
      buttons: [
        {
          value: t('Support for $25 / month'), fontColor: appearance.tokens().foreground,
          action: (): void => { this.openUrl(SUPPORTER_URL); },
        },
        {
          value: t('Priority support for $100 / month'), fontColor: appearance.tokens().foreground,
          action: (): void => { this.openUrl(PRIORITY_SUPPORT_URL); },
        },
        { value: t('Not now'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
      ],
    });
  }

  private async update(): Promise<void> {
    this.error = '';
    if (!(await openStoreListing(app.abilityContext(), this.bundleName))) {
      this.error = t('Could not open the store');
    }
  }

  private spendingValue(): string {
    const limit = usageStore.spending?.limit;
    return limit === null || limit === undefined ? t('None')
      : spendingLimitSummary(currentLocale(), limit.amount, limit.currency, limit.period);
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 20 }) {
          Text(t('Settings'))
            .fontSize(typeScale.title.fontSize)
            .fontWeight(FontWeight.Bold)
            .fontColor(appearance.tokens().foreground)
            .alignSelf(ItemAlign.Start)

          if (app.updateRequired) {
            Text(t('Update required'))
              .fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().warning)
              .alignSelf(ItemAlign.Start)
          }

          if (app.meLoading) {
            Row({ space: 10 }) {
              LoadingProgress().width(24).height(24).color(appearance.tokens().foreground)
              Text(t('Loading…'))
                .fontSize(typeScale.secondary.fontSize)
                .fontColor(appearance.tokens().mutedForeground)
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .padding(30)
          } else if (app.meError) {
            ErrorText({ message: app.meError })
            ActionButton({
              label: t('Retry'),
              kind: 'secondary',
              onTap: (): void => {
                void app.loadMe();
              },
            })
          } else if (app.me !== null) {
            // Identity: the account by name, no raw ids.
            Column({ space: 4 }) {
              Text(app.me.name || app.me.email)
                .fontSize(typeScale.headline.fontSize)
                .fontWeight(FontWeight.Medium)
                .fontColor(appearance.tokens().foreground)
              if (app.me.name) {
                Text(app.me.email)
                  .fontSize(typeScale.secondary.fontSize)
                  .fontColor(appearance.tokens().mutedForeground)
              }
            }
            .width('100%')
            .padding(16)
            .backgroundColor(appearance.tokens().card)
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)

            // Core settings. Vault, Wallet and This phone have no page on HarmonyOS.
            Column() {
              ModelSettingsRow({ title: t('General'), chevron: true, onTap: (): void => { this.open('general'); } })
              ModelSettingsRow({ title: t('Models'), chevron: true, onTap: (): void => { this.open('models'); } })
              ApprovalRows({ stack: this.stack, visit: this.visit })
              if (usageStore.spending?.shown) {
                ModelSettingsRow({
                  title: t('Spending limit'), value: this.spendingValue(), chevron: true,
                  onTap: (): void => { this.open('spendingLimit'); },
                })
              }
              ModelSettingsRow({ title: t('Computers'), chevron: true, onTap: (): void => { this.open('computers'); } })
            }
            .width('100%')
            .backgroundColor(appearance.tokens().card)
            .borderRadius(12)

            Column() {
              OrganizationRow({ stack: this.stack })
              if (spaceStore.currentName || app.spaceName) {
                ModelSettingsRow({
                  title: t('Space'), value: spaceStore.currentName || app.spaceName, interactive: false,
                })
              }
              ModelSettingsRow({
                title: t('Server'), value: displaySavedServer(app.serverBase || currentApiBase()), chevron: true,
                onTap: (): void => { this.stack.pushPathByName('server', null); },
              })
            }
            .width('100%')
            .backgroundColor(appearance.tokens().card)
            .borderRadius(12)

            Column() {
              ModelSettingsRow({ title: t('Voice'), chevron: true, onTap: (): void => { this.stack.pushPathByName('voice', null); } })
            }
            .width('100%')
            .backgroundColor(appearance.tokens().card)
            .borderRadius(12)

            // Shortcuts to what the account owns; Tasks and Lists are listed as the inbox menu has them.
            Column() {
              ModelSettingsRow({ title: t('Integrations'), chevron: true, onTap: (): void => { this.open('integrations', true); } })
              ModelSettingsRow({ title: t('Skills'), chevron: true, onTap: (): void => { this.open('skills', true); } })
              ModelSettingsRow({ title: t('Bot templates'), chevron: true, onTap: (): void => { this.open('botTemplates'); } })
              ModelSettingsRow({ title: t('Artifacts'), chevron: true, onTap: (): void => { this.open('artifacts'); } })
              ModelSettingsRow({
                title: t('Pages shared with you'), chevron: true,
                onTap: (): void => { this.stack.pushPathByName('sharedPages', null); },
              })
              ModelSettingsRow({ title: t('Pages'), chevron: true, onTap: (): void => { this.open('pages', true); } })
              ModelSettingsRow({ title: t('Tasks'), chevron: true, onTap: (): void => { this.stack.pushPathByName('board', null); } })
              ModelSettingsRow({ title: t('Lists'), chevron: true, onTap: (): void => { this.stack.pushPathByName('collections', null); } })
            }
            .width('100%')
            .backgroundColor(appearance.tokens().card)
            .borderRadius(12)

            UsageSections({ showModels: this.focus === 'usage' })

            if (parseLabs(app.me.labsAvailable).length) {
              Column() {
                ModelSettingsRow({ title: t('Labs'), chevron: true, onTap: (): void => { this.open('labs'); } })
              }
              .width('100%')
              .backgroundColor(appearance.tokens().card)
              .borderRadius(12)
            }

            Column() {
              ModelSettingsRow({ title: t('Changelog'), chevron: true, onTap: (): void => { this.openUrl(CHANGELOG_URL); } })
              ModelSettingsRow({
                title: t('Send feedback'), chevron: app.me.billingEnabled === true,
                onTap: (): void => { this.sendFeedback(); },
              })
              if (selfHosted()) {
                ModelSettingsRow({
                  title: t('Self-hosting guide'), chevron: true,
                  onTap: (): void => { this.openUrl(`${SELF_HOST_URL}/#configure-and-operate`); },
                })
                ModelSettingsRow({ title: t('Support Rakazo'), chevron: true, onTap: (): void => { this.supportRakazo(); } })
              }
              if (canWriteReview(this.bundleName)) {
                ModelSettingsRow({
                  title: t('Rate Rakazo'), chevron: true,
                  onTap: (): void => { void openWriteReview(app.abilityContext()); },
                })
              }
            }
            .width('100%')
            .backgroundColor(appearance.tokens().card)
            .borderRadius(12)

            ErrorText({ message: this.error })
            ActionButton({
              label: t('Sign out'),
              kind: 'destructive',
              busy: this.signingOut,
              onTap: (): void => {
                void this.doSignOut();
              },
            })

            // About: the embedded version, and the store's page when a newer build is there.
            Column({ space: 12 }) {
              if (this.version) {
                Text(this.version)
                  .fontSize(13)
                  .fontColor(appearance.tokens().mutedForeground)
                  .textAlign(TextAlign.Center)
              }
              Text(t('Embedded'))
                .fontSize(13)
                .fontColor(appearance.tokens().mutedForeground)
                .textAlign(TextAlign.Center)
              if (app.updateRequired || this.storeUpdate) {
                ActionButton({
                  label: t('Update'), kind: 'secondary',
                  onTap: (): void => { void this.update(); },
                })
              }
            }
            .width('100%')
            .padding({ top: 8, bottom: 8 })
            .alignItems(HorizontalAlign.Center)
          }
        }
        .width('100%')
        .padding(20)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(appearance.tokens().background)
      .scrollBar(BarState.Off)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
    .onShown((): void => { this.visit += 1; })
  }
}
