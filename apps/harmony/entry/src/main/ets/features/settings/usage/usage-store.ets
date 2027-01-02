// B10: what Settings shows about usage, plan allowances and billing (mobile account.tsx).
// A screen visit reads once and nothing polls; a read that fails simply leaves its rows out.
// Model names wait for the usage rows, because only a list with custom (compatible) models needs
// the saved connections.
import { rpc } from '../../../net/rpc';
import type { RpcContext } from '../../../net/rpc';
import { RpcError } from '../../../net/errors';
import { decodeModelCatalog } from '../../../contract/decode';
import type { ModelCatalogEntryView } from '../../../contract/decode';
import { decodeMediaModels, decodeModelCredentials } from '../../../contract/decode-models';
import type { MediaModelsView, ModelCredentialView } from '../../../contract/decode-models';
import {
  decodeBillingStatus,
  decodePlanLimits,
  decodeSpendingStatus,
  decodeUsageSummary,
} from '../../../contract/decode-settings';
import type {
  BillingPlanUsageView,
  BillingStatusView,
  PlanLimitsView,
  SpendingStatusView,
  UsageModelRowView,
  UsageSummaryView,
} from '../../../contract/decode-settings';
import { queryCache } from '../../../query/query-cache';
import { selectedSpaceId } from '../../../net/session';
import { t } from '../../../i18n/i18n';
import { OPENAI_COMPATIBLE_PROVIDER_ID } from '../../models/model-providers';
import { modelCreditsUsd } from './usage-rules';
import { referral } from './referral';
import { customUsageNames, usageModelCatalog, usageModelKey, usageModelLabels } from './usage-model-labels';

const EMPTY: Record<string, Object> = {};

/** A per-model usage row with the name Settings gives it. */
export interface UsageModelLineView {
  row: UsageModelRowView;
  label: string;
  providerLabel: string | null;
}

@ObservedV2
export class UsageStore {
  @Trace usage: UsageSummaryView | null = null;
  @Trace plans: PlanLimitsView[] = [];
  @Trace planUsage: BillingPlanUsageView | null = null;
  @Trace planEnding: boolean = false;
  @Trace creditsUsd: number | null = null;
  /** Only the usage view (`focus=usage`) lists single models. */
  @Trace models: UsageModelLineView[] = [];
  @Trace modelsNote: string = '';
  @Trace refreshing: string = '';
  @Trace refreshFailed: string = '';
  @Trace billing: BillingStatusView | null = null;
  @Trace spending: SpendingStatusView | null = null;
  private requestId: number = 0;

  async load(showModels: boolean): Promise<void> {
    const requestId: number = ++this.requestId;
    this.refreshing = '';
    this.refreshFailed = '';
    void this.readSummary(requestId, showModels);
    void this.readPlans(requestId);
    void this.readBilling(requestId);
    try {
      const spending = decodeSpendingStatus(await rpc('spendingLimit/get', EMPTY));
      if (requestId === this.requestId) {
        this.spending = spending;
      }
    } catch (err) {
      // The row stays out.
    }
  }

  private async readSummary(requestId: number, showModels: boolean): Promise<void> {
    try {
      const usage = decodeUsageSummary(await rpc('usage/summary', EMPTY));
      if (requestId !== this.requestId) {
        return;
      }
      this.usage = usage;
      if (showModels) {
        void this.readModels(requestId);
      }
    } catch (err) {
      // The rows stay out.
    }
  }

  /** Reads the allowances; a failed refresh keeps the last reading and answers false. */
  private async readPlans(requestId: number, refresh: boolean = false,
    credentialId: string = ''): Promise<boolean> {
    const input: Record<string, Object> = { 'includeUnavailable': true };
    if (refresh) {
      input['refresh'] = true;
      input['credentialId'] = credentialId;
    }
    try {
      const plans = decodePlanLimits(await rpc('usage/limits', input));
      if (plans === null) {
        throw new RpcError('Unexpected response from the server');
      }
      if (requestId === this.requestId) {
        this.plans = plans;
      }
      return true;
    } catch (err) {
      return false;
    }
  }

  private async readBilling(requestId: number): Promise<void> {
    try {
      const status = decodeBillingStatus(await rpc('billing/status', EMPTY));
      if (status === null || requestId !== this.requestId) {
        return;
      }
      this.billing = status;
      this.planUsage = status.planUsage;
      this.planEnding = status.cancelAtPeriodEnd;
      this.creditsUsd = status.planUsage !== null ? null : modelCreditsUsd(status);
      referral.remember(selectedSpaceId(), status.referral);
    } catch (err) {
      // The rows stay out.
    }
  }

  private async readModels(requestId: number): Promise<void> {
    const usage: UsageSummaryView | null = this.usage;
    if (usage === null) {
      return;
    }
    let chat: ModelCatalogEntryView[] | null = null;
    let media: MediaModelsView | null = null;
    let chatFailed: boolean = false;
    let mediaFailed: boolean = false;
    let credentials: ModelCredentialView[] | null = null;
    try {
      const cached: Object | null = await queryCache.read('models/list', EMPTY,
        (context: RpcContext): Promise<Object> => rpc('models/list', EMPTY, { context: context }));
      chat = decodeModelCatalog(cached);
    } catch (err) {
      chatFailed = true;
    }
    try {
      media = decodeMediaModels(await rpc('models/media', EMPTY));
    } catch (err) {
      mediaFailed = true;
    }
    const needsCredentials: boolean = usage.models.some((row): boolean => row.provider === OPENAI_COMPATIBLE_PROVIDER_ID);
    if (needsCredentials) {
      try {
        credentials = decodeModelCredentials(await rpc('models/credentials', EMPTY));
      } catch (err) {
        credentials = null;
      }
    }
    if (requestId !== this.requestId) {
      return;
    }
    const fallbackLabel: string = chatFailed || mediaFailed ? t('Model name unavailable')
      : chat !== null && media !== null ? t('Unlisted model') : t('Loading model name…');
    const customNames: Map<string, string> = customUsageNames(needsCredentials ? credentials : null);
    const labels = usageModelLabels(usage.models, usageModelCatalog(chat, media), fallbackLabel, customNames,
      t('All models'));
    this.models = usage.models.map((row): UsageModelLineView => {
      const label = labels.byKey.get(usageModelKey(row)) ?? labels.labelsFor(row);
      const line: UsageModelLineView = { row: row, label: label.label, providerLabel: label.providerLabel };
      return line;
    });
    const named: boolean = usage.models.some((row): boolean => {
      return (customNames.get(usageModelKey(row)) ?? row.model) !== row.model;
    });
    this.modelsNote = named ? t('Custom models use current names. Usage is grouped by model ID across servers.') : '';
  }

  /** Asks the provider for a fresh reading of one sign-in's allowance. */
  async refreshPlan(credentialId: string): Promise<void> {
    if (this.refreshing) {
      return;
    }
    const requestId: number = this.requestId;
    this.refreshing = credentialId;
    this.refreshFailed = '';
    const saved: boolean = await this.readPlans(requestId, true, credentialId);
    if (requestId === this.requestId) {
      this.refreshing = '';
      this.refreshFailed = saved ? '' : credentialId;
    }
  }
}

export const usageStore: UsageStore = new UsageStore();
