// B10: the version line and the store actions of the Settings footer (mobile platform/
// app-version.ts, store-update.ts and store-review.ts). A HAP has no OTA layer, so the update
// identity is always embedded; AppGallery Kit says whether a newer build is on the store, opens
// its page and shows its rating dialog. Each call can refuse (a device without the store service,
// a build that is not listed): the caller then shows no Update or rate action.
import { bundleManager } from '@kit.AbilityKit';
import type { common } from '@kit.AbilityKit';
import { commentManager, productViewManager, updateManager } from '@kit.AppGalleryKit';
import { OFFICIAL_BUNDLE_ID } from '../support/support-links';

function nonEmpty(value: string | null | undefined): string | null {
  const trimmed = typeof value === 'string' ? value.trim() : '';
  return trimmed ? trimmed : null;
}

/** Store version and build as `1.0.3 (10)`, or either part alone. */
export function formatNativeVersionLabel(version: string | null | undefined,
  build: string | null | undefined): string {
  const name = nonEmpty(version);
  const code = nonEmpty(build);
  if (name !== null && code !== null) {
    return `${name} (${code})`;
  }
  return name ?? code ?? '';
}

/** The installed bundle's name; empty when the system will not say. */
export async function installedBundleName(): Promise<string> {
  try {
    return (await bundleManager.getBundleInfoForSelf(0)).name;
  } catch (err) {
    // Without the name neither store action has an app to act on.
    return '';
  }
}

/** Whether AppGallery has a newer build of this app than the one running. */
export async function storeUpdateAvailable(context: common.UIAbilityContext | null): Promise<boolean> {
  if (context === null) {
    return false;
  }
  try {
    const result = await updateManager.checkAppUpdate(context);
    return result.updateAvailable === updateManager.UpdateAvailableCode.LATER_VERSION_EXIST;
  } catch (err) {
    // A device without the store service, or a build that is not listed, has no update to offer.
    return false;
  }
}

/** Opens this app's page in AppGallery; false when the page did not open. */
export async function openStoreListing(context: common.UIAbilityContext | null,
  bundleName: string): Promise<boolean> {
  if (context === null || !bundleName) {
    return false;
  }
  try {
    productViewManager.loadProduct(context, { parameters: { bundleName: bundleName } });
    return true;
  } catch (err) {
    return false;
  }
}

/** Whether this build has a store listing a review can be written on. */
export function canWriteReview(bundleName: string): boolean {
  return bundleName === OFFICIAL_BUNDLE_ID;
}

/** Shows the store's own rating dialog; the store decides whether it actually appears. */
export async function openWriteReview(context: common.UIAbilityContext | null): Promise<boolean> {
  if (context === null) {
    return false;
  }
  try {
    await commentManager.showCommentDialog(context);
    return true;
  } catch (err) {
    return false;
  }
}
