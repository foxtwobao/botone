// B13: a link handed to the system share sheet, as mobile Share.share does for an invitation.
import type { common } from '@kit.AbilityKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { systemShare } from '@kit.ShareKit';
import { t } from '../../i18n/i18n';
import { safeModelAccountExternalUrl } from '../models/account/model-account-protocol';

let activeShare: systemShare.ShareController | null = null;

/** Opens the real system share sheet with the link. */
export async function shareLink(context: common.UIAbilityContext, url: string, title: string): Promise<void> {
  if (!safeModelAccountExternalUrl(url)) throw new Error(t('Could not share invite link'));
  const record: systemShare.SharedRecord = {
    utd: uniformTypeDescriptor.UniformDataType.HYPERLINK as string,
    content: url,
    title: title,
  };
  await showOrganizationShare(context, record);
}

/** Retain the controller until the sheet closes, including while another app receives a file. */
export async function showOrganizationShare(context: common.UIAbilityContext,
  record: systemShare.SharedRecord, cleanup?: () => void): Promise<void> {
  const controller = new systemShare.ShareController(new systemShare.SharedData(record));
  activeShare = controller;
  controller.on('dismiss', (): void => {
    cleanup?.();
    if (activeShare === controller) activeShare = null;
  });
  try {
    await controller.show(context, { selectionMode: systemShare.SelectionMode.SINGLE });
  } catch (err) {
    if (activeShare === controller) activeShare = null;
    throw err as Error;
  }
}
