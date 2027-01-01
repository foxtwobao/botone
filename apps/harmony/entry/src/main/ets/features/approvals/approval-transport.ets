// The real settings RPC transport. A Space id pins every call in one request context, including
// the override check, without changing the app's globally selected Space.
import { captureContext, rpc } from '../../net/rpc';
import type { RpcContext } from '../../net/rpc';
import { RpcError } from '../../net/errors';
import { t } from '../../i18n/i18n';
import { decodeApprovalRule, decodeApprovalRules, decodeAutoReview } from '../../contract/decode-approvals';
import type { ApprovalRuleView, AutoReviewView } from '../../contract/decode-approvals';
import { decodeStringList } from '../../contract/decode-models';
import { approvalRuleSetInput, autoReviewSetInput } from './approval-rules';
import type { ApprovalLoad, ApprovalTransport } from './approval-controller';

function decodeFailure(): RpcError {
  return new RpcError(t('Something went wrong. Try again.'));
}

async function contextFor(spaceId: string): Promise<RpcContext> {
  return captureContext(spaceId || null);
}

export const approvalTransport: ApprovalTransport = {
  load: async (scope: string, spaceId: string): Promise<ApprovalLoad> => {
    const context = await contextFor(spaceId);
    if (scope === 'space') {
      const overrides = decodeStringList(await rpc('spaceSettings/overrides', {}, { context: context }));
      if (overrides === null) throw decodeFailure();
      if (!overrides.includes('confirmations')) {
        return { settings: null, rules: [], followingAccount: true };
      }
    }
    const input: Record<string, Object> = {};
    input['scope'] = scope;
    const values = await Promise.all([
      rpc('autoReview/get', input, { context: context }),
      rpc('approvalRules/list', input, { context: context }),
    ]);
    const settings = decodeAutoReview(values[0]);
    const rules = decodeApprovalRules(values[1]);
    if (settings === null || rules === null) throw decodeFailure();
    return { settings: settings, rules: rules, followingAccount: false };
  },
  setMode: async (scope: string, spaceId: string, mode: string, awayMode: string): Promise<AutoReviewView> => {
    const context = await contextFor(spaceId);
    const settings = decodeAutoReview(await rpc('autoReview/set', autoReviewSetInput(scope, mode, awayMode),
      { context: context }));
    if (settings === null) throw decodeFailure();
    return settings;
  },
  setRule: async (scope: string, spaceId: string, effect: string, matchKind: string,
    matchValue: string): Promise<ApprovalRuleView> => {
    const context = await contextFor(spaceId);
    const rule = decodeApprovalRule(await rpc('approvalRules/set',
      approvalRuleSetInput(scope, effect, matchKind, matchValue), { context: context }));
    if (rule === null) throw decodeFailure();
    return rule;
  },
  removeRule: async (scope: string, spaceId: string, id: string): Promise<void> => {
    const context = await contextFor(spaceId);
    const input: Record<string, Object> = {};
    input['scope'] = scope;
    input['id'] = id;
    await rpc('approvalRules/remove', input, { context: context });
  },
};
