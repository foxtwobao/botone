// B10: Billing (mobile billing.tsx): the plan, the computer hours, the invite, the credits and
// the billing portal. Read-first; the plan changes are the server's own procedures, and a
// checkout or portal page is the provider's, opened in the browser. Store plans (managed by an
// app store) have no page here: the plan is only read again.
import type { common } from '@kit.AbilityKit';
import { appearance } from '../../../uikit/theme';
import { ActionButton, ErrorText } from '../../../uikit/controls';
import {
  ModelMenuRow, ModelPageHeader, ModelSectionLabel, ModelSecondaryText, ModelSettingsRow,
} from '../../models/ui/model-controls';
import type { ModelMenuChoice } from '../../models/ui/model-controls';
import { currentLocale, t } from '../../../i18n/i18n';
import { app } from '../../../app/app-state';
import { RpcError, errorText } from '../../../net/errors';
import { selectedSpaceId } from '../../../net/session';
import { foreground } from '../../../realtime/foreground';
import type { ThreadRoute } from '../../chat/thread-route';
import type {
  BillingStatusView, BillingTierView, ComputerUsageView,
} from '../../../contract/decode-settings';
import { webCheckout } from '../support/support-links';
import {
  DEFAULT_MONTHLY_CREDIT_AMOUNT, byokTrialRenewalOffered, byokYearlySwitchSavings,
  computerUsageDetails, currentPlan, formatBillingAmount, formatBillingDate, formatCredits,
  isCancelledTrial, isHeldCreditAmount, offeredCreditAmounts, ownKeySubscriptionCents, planEndsAt,
  planUsageLabel, subscribedTier, tierComputerDescription, tierPriceCents, usedUpKindNotices,
  usdToCredits,
} from '../usage/usage-rules';
import type { ComputerUsageRowView, UsedUpNoticeView } from '../usage/usage-rules';
import { referral } from '../usage/referral';
import { usageStore } from '../usage/usage-store';
import { shareLink } from './share-link';
import {
  billingRefresh, billingStatus, changeTier, computerUsage, endTrial as endBillingTrial, portalUrl,
  purchaseCreditsUrl, renewTrial, selectFunding, setMonthlyCredits, switchToYearly,
} from './billing-actions';

@ComponentV2
export struct BillingPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Local status: BillingStatusView | null = null;
  @Local loadError: string = '';
  @Local pending: boolean = false;
  @Local error: string = '';
  @Local showComputerUsage: boolean = false;
  @Local computer: ComputerUsageView | null = null;
  @Local computerFailed: boolean = false;
  @Local amount: number = DEFAULT_MONTHLY_CREDIT_AMOUNT;
  private generation: number = 0;
  /** A checkout or portal page is open in the browser; the plan is read again on return. */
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
    usageStore.billing = status;
    referral.remember(selectedSpaceId(), status.referral);
    const monthly: number | null = status.monthlyAmountCents;
    this.amount = monthly !== null && isHeldCreditAmount(monthly) ? monthly : DEFAULT_MONTHLY_CREDIT_AMOUNT;
  }

  private async load(): Promise<void> {
    const generation: number = ++this.generation;
    this.loadError = '';
    try {
      const status: BillingStatusView = await billingStatus();
      if (generation === this.generation) {
        this.adopt(status);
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
      // The last reading stays; the next visit reads again.
    }
  }

  /** One plan step: a server procedure or a page in the browser, under one busy state. */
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
        const refused: RpcError = err as RpcError;
        this.error = refused.status === 402 ? t('Your card was not charged') : errorText(refused, failure);
      } else if (err instanceof Error && (err as Error).message) {
        this.error = (err as Error).message;
      } else {
        this.error = failure;
      }
    } finally {
      this.pending = false;
    }
  }

  /** A plan write answers with the plan as stored. */
  private async change(work: () => Promise<BillingStatusView>): Promise<void> {
    await this.step(async (): Promise<void> => { this.adopt(await work()); }, t('Could not update billing'));
  }

  private confirm(title: string, message: string, actionLabel: string,
    work: () => Promise<BillingStatusView>): void {
    this.getUIContext().showAlertDialog({
      title: title,
      message: message,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        {
          value: actionLabel,
          fontColor: appearance.tokens().foreground,
          action: (): void => { void this.change(work); },
        },
      ],
    });
  }

  /** The provider's page opens in the browser; back in the app the plan is read again. */
  private async openBillingPage(url: string): Promise<void> {
    this.browserOpen = true;
    if (!(await app.openExternal(url))) {
      this.browserOpen = false;
      throw new Error(t('Could not open billing'));
    }
  }

  private canBuy(): boolean {
    return this.status !== null && this.status.canManage && webCheckout() && !this.status.storeManaged;
  }

  private usd(cents: number): string {
    return formatBillingAmount(cents, currentLocale());
  }

  private interval(): string {
    return this.status?.byokInterval ?? 'month';
  }

  private perPeriod(cents: number, interval: string): string {
    const values: Record<string, string | number> = { 'price': this.usd(cents) };
    return interval === 'year' ? t('{price} / year', values) : t('{price} / month', values);
  }

  private tier(): BillingTierView | null {
    const status: BillingStatusView | null = this.status;
    if (status === null || ownKeySubscriptionCents(status) === null) {
      return null;
    }
    return subscribedTier(status) ?? null;
  }

  private planDetail(): string {
    const ownKeyCents: number | null = this.status === null ? null : ownKeySubscriptionCents(this.status);
    return ownKeyCents === null ? '' : this.perPeriod(ownKeyCents, this.interval());
  }

  private planValue(): string {
    const status: BillingStatusView | null = this.status;
    if (status === null) {
      return '';
    }
    if (status.state === 'trialing' || status.byokFreeUntil !== null) {
      return t('Free trial');
    }
    const plan: string | null = currentPlan(status);
    if (plan === 'byok') {
      return t('Own key or subscription');
    }
    if (plan === 'credits') {
      return status.planUsage !== null ? t('AI included') : t('Rakazo credits');
    }
    return t('None');
  }

  private endTitle(): string {
    if (this.status?.cancelAtPeriodEnd) {
      return t('Ends');
    }
    return this.status?.state === 'trialing' ? 'Trial ends' : t('Free until');
  }

  private endTrialOffered(): boolean {
    const status: BillingStatusView | null = this.status;
    return status !== null && this.canBuy() && status.state === 'trialing' && !status.cancelAtPeriodEnd;
  }

  private computerFooter(): string {
    const status: BillingStatusView | null = this.status;
    if (status === null) {
      return '';
    }
    if (this.endTrialOffered()) {
      return t('Trials get fewer hours to prevent abuse.');
    }
    return isCancelledTrial(status) ? t('Cancelled trials have no computer hours.') : '';
  }

  private async toggleComputerUsage(): Promise<void> {
    this.showComputerUsage = !this.showComputerUsage;
    if (!this.showComputerUsage || this.status?.canManage !== true) {
      return;
    }
    this.computerFailed = false;
    try {
      this.computer = await computerUsage();
    } catch (err) {
      // The hours stay out; the message says why.
      this.computerFailed = true;
    }
  }

  private startPlanNow(): void {
    const ownKeyCents: number | null = this.status === null ? null : ownKeySubscriptionCents(this.status);
    const message: string = ownKeyCents !== null
      ? t('Your trial ends and your card is charged {price} today.', { 'price': this.usd(ownKeyCents) })
      : t('Your trial ends and your card is charged today.');
    this.confirm(t('Start your plan now?'), message, t('Start plan'), (): Promise<BillingStatusView> => endBillingTrial());
  }

  private switchYearly(): void {
    const annualCents: number | null = this.status?.byokAnnualPriceCents ?? null;
    if (annualCents === null) {
      return;
    }
    const message: string = this.status?.state === 'trialing'
      ? t('Your plan becomes {price} / year when your trial ends.', { 'price': this.usd(annualCents) })
      : t('Your card is charged {price} today, less the unused part of this month.', { 'price': this.usd(annualCents) });
    this.confirm(t('Switch to yearly?'), message, t('Switch'), (): Promise<BillingStatusView> => switchToYearly());
  }

  private changeTier(offer: BillingTierView): void {
    const status: BillingStatusView | null = this.status;
    if (status === null) {
      return;
    }
    const cents: number | null = tierPriceCents(offer, this.interval());
    const ownKeyCents: number | null = ownKeySubscriptionCents(status);
    const message: string = `${tierComputerDescription(offer, currentLocale())}\n\n${status.state === 'trialing'
      ? t('Your plan becomes {price} when your trial ends.', { 'price': this.perPeriod(cents ?? 0, this.interval()) })
      : cents !== null && ownKeyCents !== null && cents > ownKeyCents
        ? t('Your card is charged the prorated difference today.')
        : t('The unused difference is credited to your next invoice.')}`;
    this.confirm(t('Switch to {name}?', { 'name': offer.name }), message, t('Switch'),
      (): Promise<BillingStatusView> => changeTier(offer.tier));
  }

  private tierChoices(): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [];
    for (const offer of this.status?.byokTiers ?? []) {
      const cents: number | null = tierPriceCents(offer, this.interval());
      if (cents !== null) {
        choices.push({ key: offer.tier, label: `${offer.name}, ${this.perPeriod(cents, this.interval())}` });
      }
    }
    return choices;
  }

  /** Every plan a lapsed trial can renew on, month and year (mobile renewalChoices). */
  private renewalChoices(): ModelMenuChoice[] {
    const status: BillingStatusView | null = this.status;
    const choices: ModelMenuChoice[] = [];
    if (status === null || !this.canBuy() || !byokTrialRenewalOffered(status)) {
      return choices;
    }
    const kept: BillingTierView | undefined = subscribedTier(status);
    const keptCents: number | null = ownKeySubscriptionCents(status);
    for (const period of ['month', 'year']) {
      for (const offer of status.byokTiers) {
        const same: boolean = period === this.interval() && offer.tier === kept?.tier && keptCents !== null;
        const cents: number | null = same ? keptCents : tierPriceCents(offer, period);
        if (cents !== null) {
          choices.push({ key: `${period}:${offer.tier}`, label: `${offer.name}, ${this.perPeriod(cents, period)}` });
        }
      }
    }
    return choices;
  }

  private async renew(key: string): Promise<void> {
    const separator: number = key.indexOf(':');
    await this.change((): Promise<BillingStatusView> =>
      renewTrial(key.slice(separator + 1), key.slice(0, separator)));
  }

  private inviteDetail(): string {
    const rewards: number | undefined = this.status?.referral?.rewards;
    if (rewards === undefined || rewards === 0) {
      return '';
    }
    return rewards === 1 ? t('1 free month earned') : t('{count} free months earned', { 'count': rewards });
  }

  private recurring(): boolean {
    const status: BillingStatusView | null = this.status;
    return status !== null && status.monthlyAmountCents !== null
      && !['none', 'canceled', 'incomplete'].includes(status.state);
  }

  private showsCredits(): boolean {
    const status: BillingStatusView | null = this.status;
    return status !== null && (status.funding === 'credits' || (status.balanceUsd ?? 0) > 0 || status.canManage);
  }

  private creditsFooter(): string {
    const status: BillingStatusView | null = this.status;
    if (status === null) {
      return '';
    }
    if (status.planUsage !== null) {
      const values: Record<string, string | number> = {
        'date': formatBillingDate(status.planUsage.resetsAt, currentLocale()),
      };
      return status.cancelAtPeriodEnd ? t('Ends {date}', values) : t('Resets {date}', values);
    }
    return this.recurring() ? t('Monthly credits expire at renewal. Top-ups do not expire.') : '';
  }

  private creditChoices(): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [];
    const amounts: number[] = offeredCreditAmounts(this.status);
    if (!amounts.includes(this.amount)) {
      amounts.push(this.amount);
    }
    for (const value of amounts) {
      const usage: string = planUsageLabel(value, currentLocale());
      choices.push({
        key: String(value),
        label: usage ? t('{price}, {usage}', { 'price': this.usd(value), 'usage': usage }) : this.usd(value),
      });
    }
    return choices;
  }

  private topUpChoices(): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [];
    for (const value of offeredCreditAmounts(this.status)) {
      choices.push({ key: String(value), label: this.usd(value) });
    }
    return choices;
  }

  private async browser(work: () => Promise<string>): Promise<void> {
    await this.step(async (): Promise<void> => { await this.openBillingPage(await work()); },
      t('Could not open billing'));
  }

  private async saveMonthly(): Promise<void> {
    await this.step(async (): Promise<void> => {
      await setMonthlyCredits(this.amount);
      this.adopt(await billingRefresh());
    }, t('Could not update billing'));
  }

  private async useCredits(): Promise<void> {
    await this.step(async (): Promise<void> => {
      const url: string | null = await selectFunding('credits', this.interval());
      if (url !== null) {
        await this.openBillingPage(url);
        return;
      }
      const route: ThreadRoute = {
        botId: '', groupId: '', title: '', spaceId: selectedSpaceId() || undefined,
      };
      this.stack.replacePathByName('models', route);
    }, t('Could not update billing'));
  }

  private async shareInvite(): Promise<void> {
    const url: string | undefined = this.status?.referral?.url;
    if (url) {
      await shareLink(this.getUIContext().getHostContext() as common.UIAbilityContext, url, t('Invite friends'));
    }
  }

  build() {
    NavDestination() {
      Column() {
        ModelPageHeader({
          title: t('Billing'),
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
            if (this.status !== null) {
              Column() {
                ModelSettingsRow({
                  title: t('Plan'), detail: this.planDetail(), value: this.planValue(), interactive: false,
                })
                if (this.tier() !== null) {
                  ModelSettingsRow({
                    title: this.tier()!.name, detail: tierComputerDescription(this.tier()!, currentLocale()),
                    interactive: false,
                  })
                }
                if (planEndsAt(this.status!)) {
                  ModelSettingsRow({
                    title: this.endTitle(), interactive: false,
                    value: formatBillingDate(planEndsAt(this.status!)!, currentLocale()),
                  })
                } else if (this.status!.access && this.status!.currentPeriodEndsAt) {
                  ModelSettingsRow({
                    title: t('Renews'), interactive: false,
                    value: formatBillingDate(this.status!.currentPeriodEndsAt, currentLocale()),
                  })
                }
                if (this.canBuy() && byokYearlySwitchSavings(this.status!) !== null
                  && this.status!.byokAnnualPriceCents !== null) {
                  ModelSettingsRow({
                    title: t('Switch to yearly'),
                    value: `−${Math.round(byokYearlySwitchSavings(this.status!)!)}%`, chevron: true,
                    disabled: this.pending,
                    onTap: (): void => { this.switchYearly(); },
                  })
                }
                if (this.status!.canManage && !this.status!.storeManaged) {
                  ModelSettingsRow({
                    title: currentPlan(this.status!) && !this.status!.byokFreeUntil
                      ? t('Change plan') : t('Choose a plan'),
                    chevron: true,
                    onTap: (): void => {
                      const route: ThreadRoute = { botId: '', groupId: '', title: '', focus: 'dismissible' };
                      this.stack.pushPathByName('paywall', route);
                    },
                  })
                }
              }
              .width('100%')
              .backgroundColor(appearance.tokens().card)
              .borderRadius(12)

              if (this.status!.computerHoursLeft !== null
                && (this.status!.canManage || isCancelledTrial(this.status!))) {
                ModelSectionLabel({ label: t('Computers') })
                Column() {
                  if (this.status!.canManage) {
                    ModelSettingsRow({
                      title: this.status!.standardComputerHours ? t('Standard hours by computer')
                        : t('Hours by computer'),
                      chevron: true,
                      onTap: (): void => { void this.toggleComputerUsage(); },
                    })
                  }
                  if (this.showComputerUsage && this.computer !== null) {
                    ForEach(computerUsageDetails(this.computer, currentLocale(), this.computerFailed).rows,
                      (row: ComputerUsageRowView): void => {
                        ModelSettingsRow({ title: row.label, value: row.hours, interactive: false })
                      }, (row: ComputerUsageRowView): string => row.id)
                    if (computerUsageDetails(this.computer, currentLocale(), this.computerFailed).message) {
                      ModelSettingsRow({
                        title: computerUsageDetails(this.computer, currentLocale(), this.computerFailed).message,
                        interactive: false,
                      })
                    }
                  }
                  if (this.endTrialOffered()) {
                    ModelSettingsRow({
                      title: t('Start plan now'), chevron: true, disabled: this.pending,
                      onTap: (): void => { this.startPlanNow(); },
                    })
                  }
                  if (this.renewalChoices().length) {
                    ModelMenuRow({
                      label: t('Renew plan'), choices: this.renewalChoices(), selected: '', disabled: this.pending,
                      onSelect: (key: string): void => { void this.renew(key); },
                    })
                  } else if (isCancelledTrial(this.status!) && this.canBuy() && this.status!.hasCustomer) {
                    ModelSettingsRow({
                      title: t('Renew plan'), chevron: true, disabled: this.pending,
                      onTap: (): void => { void this.browser((): Promise<string> => portalUrl()); },
                    })
                  }
                }
                .width('100%')
                .backgroundColor(appearance.tokens().card)
                .borderRadius(12)
                if (this.computerFooter()) {
                  ModelSecondaryText({ text: this.computerFooter() })
                }
              }

              if (this.status!.referral !== null) {
                Column() {
                  ModelSettingsRow({
                    title: t('Invite friends'), detail: this.inviteDetail(), chevron: true,
                    onTap: (): void => { void this.shareInvite(); },
                  })
                }
                .width('100%')
                .backgroundColor(appearance.tokens().card)
                .borderRadius(12)
                ModelSecondaryText({ text: t('Get a free month for each friend who starts a trial.') })
              }

              if (this.showsCredits()) {
                ModelSectionLabel({
                  label: this.status!.planUsage !== null ? t('AI usage') : t('Credits'),
                })
                Column() {
                  if (this.status!.planUsage !== null) {
                    ModelSettingsRow({
                      title: t('Used this month'), interactive: false,
                      value: t('{percent}%', { 'percent': Math.round(this.status!.planUsage.usedPercent) }),
                    })
                    if (this.status!.planUsage.extraUsd) {
                      ModelSettingsRow({
                        title: t('Extra usage left'), interactive: false,
                        value: formatCredits(
                          this.status!.planUsage.extraCredits ?? usdToCredits(this.status!.planUsage.extraUsd!),
                          currentLocale()),
                      })
                    }
                  } else {
                    ModelSettingsRow({
                      title: t('Available credits'), interactive: false,
                      value: formatCredits(usdToCredits(this.status!.balanceUsd ?? 0), currentLocale()),
                    })
                  }
                  ForEach(usedUpKindNotices(this.status!, currentLocale(), this.canBuy()),
                    (notice: UsedUpNoticeView): void => {
                      ModelSettingsRow({ title: notice.label, detail: notice.text, interactive: false })
                    }, (notice: UsedUpNoticeView): string => notice.kind)
                  if (this.canBuy() && this.recurring()) {
                    ModelMenuRow({
                      label: t('Monthly plan'), value: this.usd(this.amount), choices: this.creditChoices(),
                      selected: String(this.amount), disabled: this.pending,
                      onSelect: (key: string): void => { this.amount = Number(key); },
                    })
                    if (this.amount !== this.status!.monthlyAmountCents) {
                      ModelSettingsRow({
                        title: this.amount > (this.status!.monthlyAmountCents ?? 0)
                          ? t('Upgrade now') : t('Downgrade at renewal'),
                        disabled: this.pending,
                        onTap: (): void => { void this.saveMonthly(); },
                      })
                    }
                  }
                  if (this.canBuy()) {
                    ModelMenuRow({
                      label: this.status!.planUsage !== null ? t('Add extra usage') : t('Add credits'),
                      choices: this.topUpChoices(), selected: '',
                      disabled: this.pending || !this.status!.creditPurchasesEnabled,
                      onSelect: (key: string): void => {
                        void this.browser((): Promise<string> => purchaseCreditsUrl(Number(key)));
                      },
                    })
                  }
                }
                .width('100%')
                .backgroundColor(appearance.tokens().card)
                .borderRadius(12)
                if (this.creditsFooter()) {
                  ModelSecondaryText({ text: this.creditsFooter() })
                }
                if (this.canBuy() && this.status!.funding === 'byok' && (this.status!.balanceUsd ?? 0) > 0) {
                  Column() {
                    ModelSettingsRow({
                      title: t('Use Rakazo credits'), chevron: true,
                      disabled: this.pending || !this.status!.creditPurchasesEnabled,
                      onTap: (): void => { void this.useCredits(); },
                    })
                  }
                  .width('100%')
                  .backgroundColor(appearance.tokens().card)
                  .borderRadius(12)
                }
              }

              if (this.status!.canManage && this.status!.hasCustomer) {
                Column() {
                  ModelSettingsRow({
                    title: t('Manage billing'), chevron: true, disabled: this.pending,
                    onTap: (): void => { void this.browser((): Promise<string> => portalUrl()); },
                  })
                }
                .width('100%')
                .backgroundColor(appearance.tokens().card)
                .borderRadius(12)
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
