// B10: the Usage, AI usage / Credits, allowance and per-model groups of Settings (mobile
// account.tsx). Read-only except Refresh, which asks one sign-in's provider for a new reading.
import { appearance } from '../../../uikit/theme';
import { ModelSecondaryText, ModelSectionLabel, ModelSettingsRow } from '../../models/ui/model-controls';
import { currentLocale, t } from '../../../i18n/i18n';
import type { PlanLimitsView, PlanWindowView, UsageFigureView } from '../../../contract/decode-settings';
import {
  formatCredits,
  formatResetWait,
  planWindowRemainingPercent,
  usageCostText,
  usageTokensText,
  usdToCredits,
} from './usage-rules';
import { usageModelKey } from './usage-model-labels';
import type { UsageModelLineView } from './usage-store';
import { usageStore } from './usage-store';

function runsText(runs: number): string {
  return t('{0, plural, one {# run} other {# runs}}', { '0': runs });
}

function callsText(calls: number): string {
  return t('{0, plural, one {# call} other {# calls}}', { '0': calls });
}

function tokensText(figure: UsageFigureView): string {
  return t('{tokens} tokens', { 'tokens': usageTokensText(figure, currentLocale()) });
}

function periodLabel(period: string): string {
  return period === 'week' ? t('Weekly') : period === 'month' ? t('Monthly') : t('Session');
}

function resetDetail(iso: string | null): string {
  const reset: string = formatResetWait(iso, Date.now());
  return reset === '' ? '' : t('Resets in {reset}', { 'reset': reset });
}

/** One subscription sign-in's allowance as its provider last reported it, with its Refresh. */
@ComponentV2
struct PlanCard {
  @Param plan: PlanLimitsView = {
    credentialId: '', name: '', label: '', status: 'ok', windows: [],
  };

  build() {
    Column({ space: 16 }) {
      ModelSectionLabel({ label: this.plan.label === this.plan.name ? this.plan.name
        : `${this.plan.name} · ${this.plan.label}` })
      Column() {
        if (this.plan.windows.length) {
          ForEach(this.plan.windows, (window: PlanWindowView): void => {
            ModelSettingsRow({
              title: periodLabel(window.period), interactive: false,
              detail: resetDetail(window.resetsAt),
              value: t('{remaining}% left', { 'remaining': Math.round(planWindowRemainingPercent(window)) }),
            })
          }, (window: PlanWindowView): string => window.period)
        } else {
          ModelSettingsRow({ title: t('Allowance unavailable right now.'), interactive: false })
        }
        ModelSettingsRow({
          title: usageStore.refreshing === this.plan.credentialId ? t('Refreshing…') : t('Refresh'),
          disabled: usageStore.refreshing !== '',
          onTap: (): void => { void usageStore.refreshPlan(this.plan.credentialId); },
        })
      }
      .width('100%')
      .backgroundColor(appearance.tokens().card)
      .borderRadius(12)
      if (usageStore.refreshFailed === this.plan.credentialId) {
        ModelSecondaryText({ text: t('Could not refresh allowance.') })
      } else if (this.plan.status === 'stale') {
        ModelSecondaryText({ text: t('Showing last reading') })
      }
    }
    .width('100%')
  }
}

@ComponentV2
export struct UsageSections {
  /** The usage view (focus=usage) adds one row per model under the allowances. */
  @Param showModels: boolean = false;

  build() {
    Column({ space: 16 }) {
      if (usageStore.usage !== null || usageStore.planUsage !== null || usageStore.creditsUsd !== null) {
        Column() {
          if (usageStore.usage !== null) {
            ModelSettingsRow({
              title: t('Usage'), interactive: false,
              detail: `${runsText(usageStore.usage.runs)}, ${tokensText(usageStore.usage)}`,
              value: usageCostText(usageStore.usage, currentLocale()),
            })
          }
          if (usageStore.planUsage !== null) {
            ModelSettingsRow({
              title: t('AI usage'), interactive: false,
              detail: this.planReset() === '' ? ''
                : usageStore.planEnding ? t('Ends in {reset}', { 'reset': this.planReset() })
                : t('Resets in {reset}', { 'reset': this.planReset() }),
              value: t('{percent}% used', { 'percent': Math.round(usageStore.planUsage.usedPercent) }),
            })
          } else if (usageStore.creditsUsd !== null) {
            ModelSettingsRow({
              title: t('Credits'), interactive: false,
              value: t('{amount} left', {
                'amount': formatCredits(usdToCredits(usageStore.creditsUsd), currentLocale()),
              }),
            })
          }
        }
        .width('100%')
        .backgroundColor(appearance.tokens().card)
        .borderRadius(12)
        if (usageStore.usage !== null && (usageStore.usage.partial.includes('totalTokens')
          || usageStore.usage.partial.includes('costUsd'))) {
          ModelSecondaryText({ text: t('+ means some calls did not report this figure.') })
        }
      }
      ForEach(usageStore.plans, (plan: PlanLimitsView): void => {
        PlanCard({ plan: plan })
      }, (plan: PlanLimitsView): string => plan.credentialId)
      if (this.showModels && usageStore.models.length) {
        Column() {
          ForEach(usageStore.models, (line: UsageModelLineView): void => {
            ModelSettingsRow({
              title: line.label, interactive: false,
              detail: `${line.providerLabel !== null ? `${line.providerLabel}, ` : ''}` +
                `${callsText(line.row.modelCalls ?? 0)}, ${tokensText(line.row)}`,
              value: usageCostText(line.row, currentLocale()),
            })
          }, (line: UsageModelLineView): string => usageModelKey(line.row))
        }
        .width('100%')
        .backgroundColor(appearance.tokens().card)
        .borderRadius(12)
        if (usageStore.modelsNote) {
          ModelSecondaryText({ text: usageStore.modelsNote })
        }
      }
    }
    .width('100%')
  }

  private planReset(): string {
    return usageStore.planUsage === null ? '' : formatResetWait(usageStore.planUsage.resetsAt, Date.now());
  }
}
