import type { common } from '@kit.AbilityKit';
import { fileUri } from '@kit.CoreFileKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { artifactPreviewKind, attachmentExtensionForMimeType } from '../../thread/attachments';
import { t } from '../../i18n/i18n';

let activeShare: systemShare.ShareController | null = null;

/** Opens the real system share sheet; dismissal is not reported as a successful share. */
export async function shareArtifact(context: common.UIAbilityContext, path: string,
  name: string, mimeType: string): Promise<void> {
  let utd = uniformTypeDescriptor.UniformDataType.FILE as string;
  try {
    utd = uniformTypeDescriptor.getUniformDataTypeByMIMEType(mimeType.split(';')[0].trim());
  } catch (err) {
    // Unknown binary types share as generic files.
  }
  const record: systemShare.SharedRecord = {
    utd: utd, uri: fileUri.getUriFromPath(path), title: name,
  };
  const controller = new systemShare.ShareController(new systemShare.SharedData(record));
  activeShare = controller;
  controller.on('dismiss', (): void => {
    if (activeShare === controller) activeShare = null;
  });
  try {
    await controller.show(context, { selectionMode: systemShare.SelectionMode.SINGLE });
  } catch (err) {
    if (activeShare === controller) activeShare = null;
    throw new Error(t('Could not share this artifact'));
  }
}

/** System-confirmed photo/video save; false means the person dismissed the system dialog. */
export async function saveArtifactToPhotos(context: common.UIAbilityContext, path: string,
  mimeType: string): Promise<boolean> {
  const kind = artifactPreviewKind(mimeType);
  if (kind !== 'image' && kind !== 'video') throw new Error(t('No preview for this file type.'));
  try {
    const extension = attachmentExtensionForMimeType(mimeType).replace('.', '') || (kind === 'image' ? 'png' : 'mp4');
    const config: photoAccessHelper.PhotoCreationConfig = {
      fileNameExtension: extension,
      photoType: kind === 'image' ? photoAccessHelper.PhotoType.IMAGE : photoAccessHelper.PhotoType.VIDEO,
    };
    const photos = photoAccessHelper.getPhotoAccessHelper(context);
    const saved = await photos.showAssetsCreationDialog([fileUri.getUriFromPath(path)], [config]);
    return saved.length > 0;
  } catch (err) {
    throw new Error(t('Could not download this artifact'));
  }
}
