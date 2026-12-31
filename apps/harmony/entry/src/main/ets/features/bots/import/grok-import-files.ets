import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import type { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { grokImportEngine, type GrokBundleView } from './grok-import-engine';

async function selectUris(context: common.UIAbilityContext): Promise<string[]> {
  try {
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 4;
    const uris = await new picker.DocumentViewPicker(context).select(options);
    return uris !== null && uris !== undefined ? uris : [];
  } catch (_err) {
    return [];
  }
}

function uriName(uri: string): string {
  try {
    return (new fileUri.FileUri(uri).name ?? '').toLowerCase();
  } catch (_err) {
    return '';
  }
}

async function readBundle(uri: string): Promise<GrokBundleView | null> {
  const name = uriName(uri);
  let file: fs.File | null = null;
  try {
    file = await fs.open(uri, fs.OpenMode.READ_ONLY);
    const stat = fs.statSync(uri);
    const length = stat.size ?? 0;
    if (length <= 0) {
      return null;
    }
    const buffer = new ArrayBuffer(length);
    fs.readSync(file.fd, buffer, { offset: 0, length: length });
    if (name.endsWith('.zip')) {
      const base64 = new util.Base64Helper().encodeToStringSync(new Uint8Array(buffer));
      return await grokImportEngine.readArchiveBase64(base64);
    }
    const text = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buffer));
    return await grokImportEngine.parseBundleText(text);
  } catch (_err) {
    return null;
  } finally {
    if (file !== null) {
      try {
        await fs.close(file);
      } catch (_err) {
        // The picker grant may already have expired; nothing is left to close.
      }
    }
  }
}

export async function pickGrokImportBundle(context: common.UIAbilityContext): Promise<GrokBundleView | null> {
  const uris = await selectUris(context);
  if (uris.length === 0) {
    return null;
  }
  for (const uri of uris) {
    const bundle = await readBundle(uri);
    if (bundle !== null && bundle.bots.length > 0) {
      return bundle;
    }
  }
  return null;
}
