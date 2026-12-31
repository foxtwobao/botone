import grok from './grok-core.generated';
import type { BatchResult, BotIdentity, ExportBundle, ExportGroup, GroupRequest, ImportedGroup, GrokImportItemResult, ResolvedGroup } from './grok-core.generated';

export interface ImportRow extends BotIdentity {
  content: string;
}

export interface ImportBundle {
  rows: ImportRow[];
  groups: ExportGroup[];
}

export interface ImportFile {
  path: string;
  content: string;
}

type BatchSend = (proc: string, body: Record<string, Object>) => Promise<GrokImportItemResult[]>;

export function importRows(bundle: ExportBundle): ImportBundle {
  const rows: ImportRow[] = [];
  const seen = new Set<string>();
  for (const bot of bundle.bots) {
    const content = grok.grokBotExportJson(bot);
    if (seen.has(content)) continue;
    seen.add(content);
    // Use short, unique local keys in ArkUI. Only core sees the export ids.
    rows.push({ id: String(rows.length), exportId: bot.exportId, name: bot.name, content: content });
  }
  if (rows.length === 0) throw new Error('not_export');
  return { rows: rows, groups: bundle.groups };
}

export function parseReply(text: string): ImportBundle {
  if (text.length > grok.GROK_BOT_REPLY_MAX_LENGTH) throw new Error('too_large');
  return importRows(grok.parseGrokBotBundle(text));
}

// Bound both input and retained output across every selected file, including group-only files.
export class ExportFiles {
  private bytes: number = 0;
  private textBytes: number = 0;
  private characters: number = 0;
  private documents: string[] = [];
  private groups: ExportGroup[] = [];

  reserve(size: number, zip: boolean): void {
    if (!Number.isSafeInteger(size) || size <= 0) throw new Error('unreadable');
    this.bytes += size;
    if (!zip) this.textBytes += size;
    if (this.bytes > grok.AGENT_IMPORT_ARCHIVE_LIMITS.archiveBytes ||
      this.textBytes > grok.GROK_BOT_REPLY_MAX_LENGTH * 4) throw new Error('too_large');
  }

  append(bundle: ExportBundle): void {
    for (const bot of bundle.bots) {
      const content = grok.grokBotExportJson(bot);
      this.characters += content.length + (this.documents.length ? 2 : 0);
      if (this.characters > grok.GROK_BOT_REPLY_MAX_LENGTH) throw new Error('too_large');
      this.documents.push(content);
    }
    this.groups.push(...bundle.groups);
    if (this.groups.length > grok.AGENT_IMPORT_MAX_BATCH) throw new Error('too_large');
  }

  finish(): ImportBundle {
    if (!this.documents.length) throw new Error('not_export');
    const bundle = grok.parseGrokBotBundle(this.documents.join('\n\n'));
    bundle.groups = grok.mergeGrokGroups(this.groups);
    return importRows(bundle);
  }
}

export function withinLimit(row: ImportRow): boolean {
  return row.content.length <= grok.GROK_BOT_EXPORT_MAX_LENGTH;
}

export function filesFor(row: ImportRow): ImportFile[] {
  if (!withinLimit(row)) throw new Error('too_large');
  return [{ path: grok.GROK_BOT_EXPORT_PATH, content: row.content }];
}

export function previewBody(row: ImportRow): Record<string, Object> {
  const body: Record<string, Object> = {};
  const skills: Record<string, string[]> = {};
  body['files'] = filesFor(row);
  body['includeSecrets'] = false;
  body['skillFiles'] = skills;
  return body;
}

export class ImportBatch {
  rows: ImportRow[] = [];
  groups: ExportGroup[] = [];
  unpicked: Set<string> = new Set<string>();
  omitted: Set<string> = new Set<string>();
  bots: Map<string, BotIdentity> = new Map<string, BotIdentity>();
  restored: Map<string, ImportedGroup> = new Map<string, ImportedGroup>();
  botErrors: Map<string, string> = new Map<string, string>();
  groupErrors: Map<string, string> = new Map<string, string>();
  private keys: Map<string, string> = new Map<string, string>();

  constructor(bundle: ImportBundle) {
    this.rows = bundle.rows;
    this.groups = bundle.groups;
  }

  keyFor(id: string, next: () => string): string {
    const known = this.keys.get(id);
    if (known) return known;
    const key = next();
    this.keys.set(id, key);
    return key;
  }

  picked(): ImportRow[] {
    return this.rows.filter((row: ImportRow): boolean => !this.bots.has(row.id) && !this.unpicked.has(row.id));
  }

  previewGroups(): ResolvedGroup[] {
    const available = new Map<string, BotIdentity>();
    for (const row of this.rows) {
      if (this.bots.has(row.id) || (!this.unpicked.has(row.id) && withinLimit(row))) available.set(row.id, row);
    }
    return grok.resolveGrokBotGroups(this.groups, this.rows, available, { bots: this.bots, groups: this.restored });
  }

  pickedGroups(): string[] {
    return this.previewGroups().filter((group: ResolvedGroup): boolean => group.status === 'ready' &&
      !this.omitted.has(group.key) && !this.restored.has(group.key)).map((group: ResolvedGroup): string => group.key);
  }

  async run(sent: ImportRow[], next: () => string, send: BatchSend): Promise<BatchResult> {
    let length = 0;
    for (const row of sent) {
      length += row.content.length;
      if (!withinLimit(row) || length > grok.AGENT_IMPORT_MAX_TOTAL_LENGTH) throw new Error('too_large');
    }
    if (sent.length > grok.AGENT_IMPORT_MAX_BATCH) throw new Error('too_large');
    const outcome = await grok.importBotBatch({
      sent: sent, path: grok.GROK_BOT_EXPORT_PATH, keyFor: (id: string): string => this.keyFor(id, next),
      groups: this.groups, bots: this.rows, createdBots: this.bots, existingCreatedGroups: this.restored,
      selectedGroupKeys: new Set<string>(this.pickedGroups()),
      importBots: (input: Record<string, Object>): Promise<GrokImportItemResult[]> => send('bots/importMany', input),
      importGroups: (groups: GroupRequest[]): Promise<GrokImportItemResult[]> => {
        const body: Record<string, Object> = {};
        body['groups'] = groups;
        return send('bots/importGroups', body);
      },
    });
    this.bots = outcome.createdBots;
    this.restored = outcome.createdGroups;
    return outcome;
  }
}
