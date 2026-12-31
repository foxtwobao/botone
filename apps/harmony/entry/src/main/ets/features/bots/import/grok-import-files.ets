import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import type { common } from '@kit.AbilityKit';
import { taskpool, util } from '@kit.ArkTS';
import grok from './grok-core.generated';
import { ExportFiles, parseReply } from './grok-import-engine';
import type { ImportBundle } from './grok-import-engine';

interface ReadResult {
  bundle?: ImportBundle;
  error?: string;
}

// Open only user-granted URIs. Never extract paths onto disk or pass data to a script engine.
@Concurrent
async function parseExport(uris: string[], reply: string): Promise<ReadResult> {
  try {
    if (!uris.length) return { bundle: parseReply(reply) };
    const files = new ExportFiles();
    for (const uri of uris) {
      const zip = new fileUri.FileUri(uri).name.toLowerCase().endsWith('.zip');
      const file = await fs.open(uri, fs.OpenMode.READ_ONLY);
      try {
        const size = (await fs.stat(file.fd)).size;
        files.reserve(size, zip);
        const buffer = new ArrayBuffer(size);
        const read = await fs.read(file.fd, buffer, { length: size });
        if (read !== size) throw new Error('unreadable');
        const bytes = new Uint8Array(buffer);
        if (zip) {
          files.append(grok.readGrokBotArchive(bytes, undefined, { requireBots: false }));
        } else {
          const text = util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(bytes);
          files.append(grok.parseGrokBotBundle(text, { requireBots: false }));
        }
      } finally {
        await fs.close(file);
      }
    }
    return { bundle: files.finish() };
  } catch (err) {
    const failure = err as Error;
    if (failure.name === 'AgentImportArchiveError') {
      return { error: (err as Record<string, Object>)['reason'] === 'too_large' ? 'archive_large' : 'unreadable' };
    }
    return { error: failure.message };
  }
}

export async function readGrokExport(context: common.UIAbilityContext, reply?: string): Promise<ImportBundle | null> {
  let uris: string[] = [];
  if (reply === undefined) {
    try {
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = grok.AGENT_IMPORT_MAX_BATCH;
      uris = await new picker.DocumentViewPicker(context).select(options);
      if (!uris.length) return null;
    } catch (err) {
      throw err as Error;
    }
  } else if (reply.length > grok.GROK_BOT_REPLY_MAX_LENGTH) throw new Error('too_large');
  try {
    const result = await taskpool.execute(parseExport, uris, reply ?? '') as ReadResult;
    if (!result.bundle) throw new Error(result.error ?? 'unreadable');
    return result.bundle;
  } catch (err) {
    throw err as Error;
  }
}
