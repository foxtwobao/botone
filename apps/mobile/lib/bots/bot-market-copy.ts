import { t } from "@lingui/core/macro";
import type { MarketplaceBot } from "@rakazo/contracts";

/** The market categories a user can read, in the app language. */
export function marketplaceCategoryLabels(): Record<MarketplaceBot["category"], string> {
  return {
    personal: t`Personal`,
    engineering: t`Engineering`,
    sales: t`Sales`,
    operations: t`Operations`,
  };
}
