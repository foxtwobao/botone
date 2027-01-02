// B10: a Space's invite link (mobile lib/billing/referral.ts). Spaces can belong to different
// organizations, each with its own link, so links are kept per Space and the selected Space's is
// the one shown. Null when the deployment does not bill or referrals are off: the gift is hidden.
import type { BillingReferralView } from '../../../contract/decode-settings';
import { selectedSpaceId } from '../../../net/session';

@ObservedV2
export class ReferralStore {
  @Trace version: number = 0;
  private links: Map<string, BillingReferralView | null> = new Map();

  /** Keeps a Space's link from a billing status fetched for it. */
  remember(spaceId: string | null, next: BillingReferralView | null): void {
    if (!spaceId) {
      return;
    }
    this.links.set(spaceId, next);
    this.version += 1;
  }

  /** Forgets every link, when the account changes. */
  forget(): void {
    this.links.clear();
    this.version += 1;
  }

  current(): BillingReferralView | null {
    const space: string = selectedSpaceId();
    if (!space || !this.links.has(space)) {
      return null;
    }
    return this.links.get(space) ?? null;
  }
}

export const referral: ReferralStore = new ReferralStore();
