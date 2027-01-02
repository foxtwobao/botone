// B10: the plan chooser (mobile paywall.tsx) for a build that opens the provider's checkout in
// the browser: the own-key plan by month or year, what a subscription adds and when the trial's
// plan begins. Plans an app store manages have no page here: nothing is bought in the app.
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../../uikit/controls';
import { ModelMenuRow, ModelPageHeader, ModelSectionLabel, ModelSettingsRow } from '../../models/ui/model-controls';
import type { ModelMenuChoice } from '../../models/ui/model-controls';
import { currentLocale, t } from '../../../i18n/i18n';
import { app } from '../../../app/app-state';
import { RpcError, errorText } from '../../../net/errors';
import { selectedSpaceId } from '../../../net/session';
import { foreground } from '../../../realtime/foreground';
import type { ThreadRoute } from '../../chat/thread-route';
import type { BillingStatusView } from '../../../contract/decode-settings';
import { SELF_HOST_URL, webCheckout } from '../support/support-links';
import {
  formatBillingAmount, ownKeySubscriptionCents, purchaseCompleted,
} from '../usage/usage-rules';
import { referral } from '../usage/referral';
import {
  billingRefresh, billingStatus, checkoutUrl, portalUrl, selectFunding,
} from './billing-actions';

const TERMS_URL = 'https://rakazo.com/terms/';

@ComponentV2
export struct PaywallPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Local status: BillingStatusView | null = null;
  @Local loadError: string = '';
  @Local pending: boolean = false;
  @Local error: string = '';
  @Local interval: string = 'month';
  @Local started: boolean = false;
  private generation: number = 0;
  /** The plan before a checkout opened; it tells whether that checkout completed. */
  private before: BillingStatusView | null = null;
  private browserOpen: boolean = false;
  private offForeground: (() => void) | null = null;

  aboutToAppear(): void {
    void this.load();
    this.offForeground = foreground.subscribe((isForeground: boolean): void => {
      if (isForeground && this.browserOpen) {
        this.browserOpen = false;
        void this.readAgain();
      }
    });
  }

  aboutToDisappear(): void {
    this.generation += 1;
    this.offForeground?.();
    this.offForeground = null;
  }

  private adopt(status: BillingStatusView): void {
    this.status = status;
    referral.remember(selectedSpaceId(), status.referral);
    if (this.before !== null && purchaseCompleted(this.before, status)) {
      this.before = null;
      this.started = true;
    }
  }

  private async load(): Promise<void> {
    const generation: number = ++this.generation;
    this.loadError = '';
    try {
      const status: BillingStatusView = await billingStatus();
      if (generation === this.generation) {
        this.adopt(status);
        this.interval = status.byokInterval ?? 'month';
      }
    } catch (err) {
      if (generation === this.generation) {
        this.loadError = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not load billing'));
      }
    }
  }

  private async readAgain(): Promise<void> {
    try {
      this.adopt(await billingRefresh());
    } catch (err) {
      // The last reading stays.
    }
  }

  private async step(work: () => Promise<void>, failure: string): Promise<void> {
    if (this.pending) {
      return;
    }
    this.pending = true;
    this.error = '';
    try {
      await work();
    } catch (err) {
      if (err instanceof RpcError) {
        this.error = errorText(err as RpcError, failure);
      } else if (err instanceof Error && (err as Error).message) {
        this.error = (err as Error).message;
      } else {
        this.error = failure;
      }
    } finally {
      this.pending = false;
    }
  }

  private async openBillingPage(url: string): Promise<void> {
    this.browserOpen = true;
    if (!(await app.openExternal(url))) {
      this.browserOpen = false;
      throw new Error(t('Could not open billing'));
    }
  }

  private price(): number {
    const status: BillingStatusView | null = this.status;
    const cents: number | null = this.interval === 'year' ? status?.byokAnnualPriceCents ?? null
      : status?.byokPriceCents ?? null;
    return cents ?? 0;
  }

  private perPeriod(cents: number): string {
    const values: Record<string, string | number> = { 'price': formatBillingAmount(cents, currentLocale()) };
    return this.interval === 'year' ? t('{price} / year', values) : t('{price} / month', values);
  }

  private trialOffered(): boolean {
    const status: BillingStatusView | null = this.status;
    return status !== null && status.trialAvailable && status.state !== 'trialing' && status.trialDays > 0;
  }

  private current(): boolean {
    return this.status !== null && ownKeySubscriptionCents(this.status) !== null;
  }

  private periodChoices(): ModelMenuChoice[] {
    const annual: number | null = this.status?.byokAnnualPriceCents ?? null;
    const monthly: number | null = this.status?.byokPriceCents ?? null;
    const yearly: string = annual !== null && monthly
      ? t('Yearly −{percent}%', { 'percent': Math.round((1 - annual / (monthly * 12)) * 100) })
      : t('Yearly');
    const choices: ModelMenuChoice[] = [{ key: 'month', label: t('Monthly') }, { key: 'year', label: yearly }];
    return choices;
  }

  private offerLine(): string {
    const price: string = this.perPeriod(this.price());
    const days: number = this.status?.trialDays ?? 0;
    if (!this.trialOffered()) {
      return this.interval === 'year' ? t('{price} / year. Cancel anytime.', { 'price': price })
        : t('{price} / month. Cancel anytime.', { 'price': price });
    }
    return this.interval === 'year'
      ? t('{days} days free, then {price} / year. Cancel anytime.', { 'days': days, 'price': price })
      : t('{days} days free, then {price} / month. Cancel anytime.', { 'days': days, 'price': price });
  }

  /** The provider's checkout, or a switch to the own-key plan that needs no page. */
  private async choose(): Promise<void> {
    const before: BillingStatusView | null = this.status;
    if (before === null) {
      return;
    }
    await this.step(async (): Promise<void> => {
      const url: string | null = before.byokFreeUntil !== null
        ? await checkoutUrl(this.interval) : await selectFunding('byok', this.interval);
      if (url !== null) {
        this.before = before;
        await this.openBillingPage(url);
        return;
      }
      this.before = before;
      this.adopt(await billingRefresh());
    }, t('Could not open billing'));
  }

  private async restore(): Promise<void> {
    await this.step(async (): Promise<void> => { await this.openBillingPage(await portalUrl()); },
      t('Could not open billing'));
  }

  private async link(url: string): Promise<void> {
    await app.openExternal(url);
  }

  private modelsRoute(): ThreadRoute {
    const route: ThreadRoute = { botId: '', groupId: '', title: '' };
    return route;
  }

  private finish(connect: boolean): void {
    this.stack.pop();
    if (connect) {
      this.stack.pushPathByName('models', this.modelsRoute());
    }
  }

  build() {
    NavDestination() {
      Column() {
        ModelPageHeader({
          title: t('Plans'),
          onBack: (): void => { this.stack.pop(); },
        })
        Scroll() {
          Column({ space: 16 }) {
            if (this.status === null) {
              ErrorText({ message: this.loadError })
              if (this.loadError) {
                ActionButton({
                  label: t('Try again'), kind: 'secondary',
                  onTap: (): void => { void this.load(); },
                })
              }
            }
            if (this.started) {
              Text(this.status?.state === 'trialing' ? t('Your free trial has started') : t("You're all set"))
                .fontSize(typeScale.title.fontSize)
                .fontWeight(FontWeight.Bold)
                .fontColor(appearance.tokens().foreground)
                .textAlign(TextAlign.Center)
                .width('100%')
              ActionButton({
                label: this.status?.access === true ? t('Start using Rakazo') : t('Connect your AI'),
                kind: 'primary',
                onTap: (): void => { this.finish(this.status?.access !== true); },
              })
            } else if (this.status !== null) {
              Text(t('Put your bots to work'))
                .fontSize(typeScale.title.fontSize)
                .fontWeight(FontWeight.Bold)
                .fontColor(appearance.tokens().foreground)
                .width('100%')
              Column() {
                ModelMenuRow({
                  label: t('Billing period'), choices: this.periodChoices(), selected: this.interval,
                  disabled: this.pending,
                  onSelect: (key: string): void => { this.interval = key; },
                })
              }
              .width('100%')
              .backgroundColor(appearance.tokens().card)
              .borderRadius(12)
              Column({ space: 12 }) {
                Text(this.perPeriod(this.price()))
                  .fontSize(typeScale.headline.fontSize)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(appearance.tokens().foreground)
                Text(this.offerLine())
                  .fontSize(typeScale.body.fontSize)
                  .fontColor(appearance.tokens().mutedForeground)
                ActionButton({
                  label: this.status.byokFreeUntil !== null ? t('Continue')
                    : this.trialOffered() ? t('Start free trial on the web') : t('Subscribe on the web'),
                  kind: 'primary', busy: this.pending,
                  disabled: this.current() || !this.status.canManage || !webCheckout(),
                  onTap: (): void => { void this.choose(); },
                })
                if (this.current()) {
                  Text(t('Current plan'))
                    .fontSize(typeScale.secondary.fontSize)
                    .fontColor(appearance.tokens().mutedForeground)
                    .width('100%')
                    .textAlign(TextAlign.Center)
                }
              }
              .width('100%')
              .padding(16)
              .backgroundColor(appearance.tokens().card)
              .borderRadius(12)
              .alignItems(HorizontalAlign.Start)
              if (!this.status.canManage) {
                Text(t('Only the owner of this account can choose a plan.'))
                  .fontSize(typeScale.secondary.fontSize)
                  .fontColor(appearance.tokens().warning)
                  .width('100%')
              }
              if (this.trialOffered()) {
                ModelSectionLabel({ label: t('Trial') })
                Column() {
                  ModelSettingsRow({ title: t('Today'), detail: t('Full access, nothing to pay'), interactive: false })
                  ModelSettingsRow({
                    title: t('Day {days}', { 'days': this.status.trialDays }),
                    detail: t('{price} begins', { 'price': this.perPeriod(this.price()) }), interactive: false,
                  })
                }
                .width('100%')
                .backgroundColor(appearance.tokens().card)
                .borderRadius(12)
              }
              Column() {
                ModelSettingsRow({ title: t('Bots with their own computer'), interactive: false })
                ModelSettingsRow({ title: t("Routines that run while you're away"), interactive: false })
                ModelSettingsRow({ title: t('Web, desktop and mobile apps'), interactive: false })
              }
              .width('100%')
              .backgroundColor(appearance.tokens().card)
              .borderRadius(12)
              Row({ space: 16 }) {
                Text(t('Terms')).fontColor(appearance.tokens().link)
                  .onClick((): void => { void this.link(TERMS_URL); })
                Text(t('Self-hosting guide')).fontColor(appearance.tokens().link)
                  .onClick((): void => { void this.link(SELF_HOST_URL); })
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
              if (this.status.hasCustomer) {
                ActionButton({
                  label: t('Restore purchases'), kind: 'secondary', busy: this.pending,
                  onTap: (): void => { void this.restore(); },
                })
              }
            }
            ErrorText({ message: this.error })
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
  }
}
