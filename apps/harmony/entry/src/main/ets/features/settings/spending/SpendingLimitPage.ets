// B10: the spending limit (mobile spending-limit.tsx): the most the account's bots may spend
// across every bot and Space, its currency and reset period, and the latest payments that count.
// A save answers with the status as stored, which replaces the one on screen.
import { appearance } from '../../../uikit/theme';
import { ActionButton, ErrorText, Field } from '../../../uikit/controls';
import { ModelMenuRow, ModelPageHeader, ModelSectionLabel, ModelSettingsRow } from '../../models/ui/model-controls';
import type { ModelMenuChoice } from '../../models/ui/model-controls';
import { currentLocale, t } from '../../../i18n/i18n';
import { formatActivityRelativeTime } from '../../../i18n/dates';
import { rpc } from '../../../net/rpc';
import { RpcError, errorText } from '../../../net/errors';
import {
  decodeSpendingPayments,
  decodeSpendingStatus,
} from '../../../contract/decode-settings';
import type {
  SpendingLimitView, SpendingPaymentView, SpendingStatusView,
} from '../../../contract/decode-settings';
import {
  SPENDING_CURRENCIES, formatMinorAmount, parseLimitInput, spendingPeriodLabel, spendingSpentSummary,
} from '../usage/usage-rules';
import { usageStore } from '../usage/usage-store';

const EMPTY: Record<string, Object> = {};

@ComponentV2
export struct SpendingLimitPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Local status: SpendingStatusView | null = null;
  @Local payments: SpendingPaymentView[] = [];
  @Local loadError: string = '';
  @Local saving: boolean = false;
  @Local error: string = '';
  /** The Amount row turns into its editor while a limit is being typed. */
  @Local editing: boolean = false;
  @Local draft: string = '';
  private requestId: number = 0;

  aboutToAppear(): void {
    void this.load();
  }

  private async load(): Promise<void> {
    const requestId: number = ++this.requestId;
    this.loadError = '';
    try {
      const status = decodeSpendingStatus(await rpc('spendingLimit/get', EMPTY));
      if (status === null) {
        throw new RpcError('Unexpected response from the server');
      }
      if (requestId === this.requestId) {
        this.status = status;
        usageStore.spending = status;
      }
    } catch (err) {
      if (requestId === this.requestId) {
        this.loadError = errorText(err instanceof RpcError ? err as RpcError : null);
      }
    }
    try {
      const payments = decodeSpendingPayments(await rpc('spendingLimit/payments', EMPTY));
      if (requestId === this.requestId) {
        this.payments = payments ?? [];
      }
    } catch (err) {
      // The list stays out.
    }
  }

  /** Saves the limit, or removes it with null; false when the server refused. */
  private async save(next: SpendingLimitView | null): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.error = '';
    try {
      const input: Record<string, Object | null> = { 'limit': next };
      const status = decodeSpendingStatus(await rpc('spendingLimit/set', input));
      if (status === null) {
        throw new RpcError('Unexpected response from the server');
      }
      this.status = status;
      usageStore.spending = status;
      this.editing = false;
    } catch (err) {
      this.error = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not save that preference'));
    } finally {
      this.saving = false;
    }
  }

  private askAmount(): void {
    const limit: SpendingLimitView | null | undefined = this.status?.limit;
    this.draft = limit ? String(limit.amount / 100) : '';
    this.error = '';
    this.editing = true;
  }

  private saveAmount(): void {
    const amount: number | null = parseLimitInput(this.draft);
    if (amount === null) {
      this.error = t('Enter an amount');
      return;
    }
    const limit: SpendingLimitView | null | undefined = this.status?.limit;
    const next: SpendingLimitView = {
      amount: amount, currency: limit?.currency ?? 'usd', period: limit?.period ?? 'month',
    };
    void this.save(next);
  }

  private periodChoices(): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [];
    for (const period of ['day', 'week', 'month', 'none']) {
      choices.push({ key: period, label: spendingPeriodLabel(period) });
    }
    return choices;
  }

  private currencyChoices(): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [];
    for (const currency of SPENDING_CURRENCIES) {
      choices.push({ key: currency, label: currency.toUpperCase() });
    }
    return choices;
  }

  private money(amount: number, currency: string): string {
    return formatMinorAmount(amount, currency, currentLocale());
  }

  /** The same limit with one field replaced. */
  private limitWith(key: string, value: string): SpendingLimitView {
    const limit: SpendingLimitView = this.status?.limit
      ?? { amount: 0, currency: 'usd', period: 'month' };
    const next: SpendingLimitView = { amount: limit.amount, currency: limit.currency, period: limit.period };
    if (key === 'currency') {
      next.currency = value;
    }
    if (key === 'period') {
      next.period = value;
    }
    return next;
  }

  build() {
    NavDestination() {
      Column() {
        ModelPageHeader({
          title: t('Spending limit'),
          onBack: (): void => { this.stack.pop(); },
        })
        Scroll() {
          Column({ space: 16 }) {
            if (this.status !== null) {
              Column() {
                if (this.editing) {
                  Column({ space: 12 }) {
                    Field({
                      label: t('Amount'), value: this.draft, decimal: true,
                      onChange: (value: string): void => { this.draft = value; },
                      onSubmit: (): void => { this.saveAmount(); },
                    })
                    Row({ space: 12 }) {
                      ActionButton({
                        label: t('Cancel'), kind: 'secondary', disabled: this.saving,
                        onTap: (): void => { this.editing = false; this.error = ''; },
                      })
                      ActionButton({
                        label: t('Save'), kind: 'primary', busy: this.saving,
                        onTap: (): void => { this.saveAmount(); },
                      })
                    }
                    .width('100%')
                  }
                  .width('100%')
                  .padding({ left: 16, right: 16, top: 12, bottom: 16 })
                } else {
                  ModelSettingsRow({
                    title: t('Amount'), chevron: true, disabled: this.saving,
                    value: this.status.limit ? this.money(this.status.limit.amount, this.status.limit.currency)
                      : t('None'),
                    detail: this.status.limit
                      ? spendingSpentSummary(currentLocale(), this.status.spent, this.status.limit.currency,
                        this.status.limit.period) : '',
                    onTap: (): void => { this.askAmount(); },
                  })
                }
                if (this.status.limit) {
                  ModelMenuRow({
                    label: t('Currency'), value: this.status.limit.currency.toUpperCase(),
                    choices: this.currencyChoices(), selected: this.status.limit.currency, disabled: this.saving,
                    onSelect: (key: string): void => { void this.save(this.limitWith('currency', key)); },
                  })
                  ModelMenuRow({
                    label: t('Resets'), value: spendingPeriodLabel(this.status.limit.period),
                    choices: this.periodChoices(), selected: this.status.limit.period, disabled: this.saving,
                    onSelect: (key: string): void => { void this.save(this.limitWith('period', key)); },
                  })
                }
              }
              .width('100%')
              .backgroundColor(appearance.tokens().card)
              .borderRadius(12)
              if (this.status.limit) {
                Column() {
                  ModelSettingsRow({
                    title: t('Remove'), destructive: true, disabled: this.saving,
                    onTap: (): void => { void this.save(null); },
                  })
                }
                .width('100%')
                .backgroundColor(appearance.tokens().card)
                .borderRadius(12)
              }
            }
            ErrorText({ message: this.loadError })
            ErrorText({ message: this.error })
            if (this.status !== null && this.payments.length) {
              ModelSectionLabel({ label: t('Recent payments') })
              Column() {
                ForEach(this.payments, (payment: SpendingPaymentView): void => {
                  ModelSettingsRow({
                    title: payment.site, interactive: false,
                    detail: [payment.botName ?? '', formatActivityRelativeTime(payment.createdAt, Date.now())]
                      .filter((part: string): boolean => part !== '').join(' · '),
                    value: this.money(payment.amount, payment.currency),
                  })
                }, (payment: SpendingPaymentView): string => payment.id)
              }
              .width('100%')
              .backgroundColor(appearance.tokens().card)
              .borderRadius(12)
            }
            if (this.loadError) {
              ActionButton({
                label: t('Retry'), kind: 'secondary',
                onTap: (): void => { void this.load(); },
              })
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
  }
}
