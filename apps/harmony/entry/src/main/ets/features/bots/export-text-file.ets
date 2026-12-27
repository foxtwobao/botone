// Markdown and manifest exports are real temporary files handed to the system Save as dialog.
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import type { common } from '@kit.AbilityKit';
import { saveFile } from '../chat/attachment-viewer';
import { removeTemporaryFile } from '../../thread/attachment-files';
import { newClientNonce } from '../../thread/thread-send';

export async function exportTextFile(context: common.UIAbilityContext, fileName: string,
  content: string, mimeType: string, scope: string): Promise<boolean> {
  const directory = `${context.cacheDir}/bot-exports`;
  const extension = mimeType === 'application/json' ? '.json' : '.md';
  const path = `${directory}/${newClientNonce()}${extension}`;
  try {
    if (!await fs.access(directory)) await fs.mkdir(directory, true);
    const bytes = new util.TextEncoder().encodeInto(content);
    const file = await fs.open(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
    try {
      if (bytes.byteLength > 0
        && await fs.write(file.fd, bytes.buffer as ArrayBuffer, { length: bytes.byteLength }) !== bytes.byteLength) {
        throw new Error('Incomplete export');
      }
    } finally {
      await fs.close(file);
    }
    const saved = await saveFile(context, path, fileName, mimeType, scope);
    removeTemporaryFile(path);
    return saved;
  } catch (err) {
    removeTemporaryFile(path);
    throw err as Error;
  }
}
