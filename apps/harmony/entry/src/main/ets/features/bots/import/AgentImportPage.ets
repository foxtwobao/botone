import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { ActionButton, ErrorText, Field } from '../../../uikit/controls';
import { ModelPageHeader, ModelSettingsRow, ModelToggleRow } from '../../models/ui/model-controls';
import { putClipboard } from '../../chat/bubble-clipboard';
import { t } from '../../../i18n/i18n';
import { GrokImportParserHost } from './GrokImportParserHost';
import { grokImportEngine, type GrokBundleView } from './grok-import-engine';
import { pickGrokImportBundle } from './grok-import-files';
import { GROK_BOT_EXPORT_PATH } from '../../../contract/import-contract';
import { RpcError, errorText } from '../../../net/errors';
import { rpc } from '../../../net/rpc';
import { asRecord, readString } from '../../../contract/decode';
import type { ThreadRoute } from '../../chat/thread-route';
import { newClientNonce } from '../../../thread/thread-send';
import { rosterStore } from '../../../stores/roster-store';
import type { common } from '@kit.AbilityKit';

interface ImportBotRow {
  rowId: string;
  exportId: string;
  name: string;
  content: string;
  picked: boolean;
  createdBotId: string;
  createdName: string;
  reason: string;
}

interface ImportGroupRow {
  key: string;
  name: string;
  memberRefs: string[];
  picked: boolean;
  createdGroupId: string;
  memberNames: string;
  reason: string;
}

interface PlanItemView {
  id: string;
  group: string;
  title: string;
  detail: string;
  content: string;
  checked: boolean;
  disabled: boolean;
}

interface SkippedView {
  id: string;
  title: string;
  detail: string;
}

interface ImportFile {
  path: string;
  content: string;
}

interface ExportBotDocument {
  format: string;
  version: number;
  bots: Object[];
}

interface ManyAgent {
  importKey: string;
  files: ImportFile[];
}

interface GroupRequest {
  name: string;
  botIds: string[];
}

interface SelectedIds {
  instructions: string[];
  memory: string[];
  skills: string[];
  mcpServers: string[];
  routines: string[];
  workspaceFiles: string[];
}

function importBody(content: string): Record<string, Object> {
  const file: ImportFile = { path: GROK_BOT_EXPORT_PATH, content: content };
  const files: ImportFile[] = [file];
  const skillFiles: Record<string, Object> = {};
  const body: Record<string, Object> = {};
  body['files'] = files;
  body['includeSecrets'] = false;
  body['skillFiles'] = skillFiles;
  return body;
}

function normalizeKey(value: string): string {
  return value.trim().toLowerCase();
}

@ComponentV2
export struct AgentImportPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Local error: string = '';
  @Local copied: boolean = false;
  @Local pasteOpen: boolean = false;
  @Local reply: string = '';
  @Local reading: boolean = false;
  @Local saving: boolean = false;
  @Local rows: ImportBotRow[] = [];
  @Local groups: ImportGroupRow[] = [];
  @Local plan: Record<string, Object> | null = null;
  @Local planItems: PlanItemView[] = [];
  @Local skipped: SkippedView[] = [];
  @Local expandedItem: string = '';
  @Local reviewContent: string = '';
  @Local reviewRowId: string = '';
  @Local botName: string = '';
  private importKeys: Map<string, string> = new Map<string, string>();

  private hostContext(): common.UIAbilityContext | null {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private keyFor(rowId: string): string {
    const known = this.importKeys.get(rowId);
    if (known !== undefined) {
      return known;
    }
    const key = newClientNonce();
    this.importKeys.set(rowId, key);
    return key;
  }

  private resetBatch(): void {
    this.importKeys.clear();
    this.rows = [];
    this.groups = [];
    this.plan = null;
    this.planItems = [];
    this.skipped = [];
    this.reviewRowId = '';
    this.reviewContent = '';
    this.expandedItem = '';
  }

  private async copyPrompt(): Promise<void> {
    const prompt = await grokImportEngine.exportPrompt();
    if (await putClipboard(prompt)) {
      this.copied = true;
    }
  }

  private rowFromBot(raw: Object): ImportBotRow {
    const bot = asRecord(raw);
    const name = bot !== null ? (readString(bot, 'name') ?? '') : '';
    const exportId = bot !== null ? (readString(bot, 'exportId') ?? '') : '';
    const wrapped: Object[] = [raw];
    const document: ExportBotDocument = { format: 'grok-bot-export', version: 1, bots: wrapped };
    const content = JSON.stringify(document);
    return {
      rowId: name.length > 0 ? `${exportId || name}:${content.length}` : `bot:${content.length}`,
      exportId: exportId,
      name: name,
      content: content,
      picked: true,
      createdBotId: '',
      createdName: '',
      reason: '',
    };
  }

  private loadBundle(bundle: GrokBundleView): void {
    this.resetBatch();
    const rows: ImportBotRow[] = [];
    for (const raw of bundle.bots) {
      rows.push(this.rowFromBot(raw));
    }
    const groups: ImportGroupRow[] = [];
    for (const raw of bundle.groups) {
      const group = asRecord(raw);
      if (group === null) {
        continue;
      }
      const name = readString(group, 'name') ?? '';
      if (!name) {
        continue;
      }
      const exportId = readString(group, 'exportId') ?? '';
      const members = group['members'] as string[] | undefined;
      const memberRefs: string[] = members !== undefined ? members : [];
      const key = exportId.length > 0 ? `id:${exportId}` : `group:${groups.length}:${name.toLowerCase()}`;
      groups.push({
        key: key,
        name: name,
        memberRefs: memberRefs,
        picked: true,
        createdGroupId: '',
        memberNames: '',
        reason: '',
      });
    }
    this.rows = rows;
    this.groups = groups;
    if (rows.length === 1 && groups.length === 0) {
      void this.openReview(rows[0]!);
    }
  }

  private async pickFiles(): Promise<void> {
    const context = this.hostContext();
    if (context === null) {
      return;
    }
    this.error = '';
    this.reading = true;
    try {
      const bundle = await pickGrokImportBundle(context);
      if (bundle !== null && bundle.bots.length > 0) {
        this.loadBundle(bundle);
      } else {
        this.error = t('That isn\'t a Grok Bot export. Choose the .zip or paste the Bot\'s whole reply.');
      }
    } catch (_err) {
      this.error = t('Could not read these files');
    } finally {
      this.reading = false;
    }
  }

  private async continuePaste(): Promise<void> {
    this.error = '';
    this.reading = true;
    try {
      const bundle = await grokImportEngine.parseBundleText(this.reply);
      if (bundle.bots.length === 0) {
        this.error = t('That isn\'t a Grok Bot export. Paste the Bot\'s whole reply.');
      } else {
        this.loadBundle(bundle);
      }
    } catch (err) {
      const message = err instanceof Error ? (err as Error).message : '';
      this.error = message.includes('cut_off')
        ? t('The reply looks cut off. Ask the Bot for the rest, then paste both.')
        : message.includes('too_large')
          ? t('This export is too large to import.')
          : t('Could not read these files');
    } finally {
      this.reading = false;
    }
  }

  private pushItems(plan: Record<string, Object>, key: string, group: string, listKey: string,
    titleKey: string, detailKey: string, disabled: boolean): void {
    const list = plan[listKey] as Object[] | undefined;
    if (list === undefined) {
      return;
    }
    for (const raw of list) {
      const item = raw as Record<string, Object>;
      const id = String(item['id'] ?? '');
      if (!id) {
        continue;
      }
      let title = String(item[titleKey] ?? '');
      const savedAs = String(item['name'] ?? '');
      if (titleKey === 'title' && savedAs && savedAs !== title) {
        title = t('{title}, saved as {savedAs}', { 'title': title, 'savedAs': savedAs });
      }
      const detail = detailKey.length > 0 ? String(item[detailKey] ?? '') : '';
      const containsKey = item['containsKey'] === true;
      const finalDetail = containsKey ? t('Looks like it contains a key') : detail;
      const warnings = item['warnings'] as string[] | undefined;
      const unsafe = disabled
        || (warnings !== undefined && (warnings.includes('runs_code') || warnings.includes('bundled_files')));
      const stock = item['stock'] === true;
      const checked = !unsafe && !stock && !containsKey;
      const view: PlanItemView = {
        id: id,
        group: group,
        title: title,
        detail: finalDetail,
        content: String(item['content'] ?? ''),
        checked: checked,
        disabled: unsafe,
      };
      this.planItems.push(view);
    }
  }

  private async openReview(row: ImportBotRow): Promise<void> {
    this.error = '';
    this.saving = true;
    try {
      const output = await rpc('bots/importPreview', importBody(row.content));
      const plan = asRecord(output);
      if (plan === null) {
        throw new Error('Invalid preview');
      }
      const items: PlanItemView[] = [];
      this.planItems = items;
      this.pushItems(plan, 'instructions', 'instructions', 'instructions', 'title', '', false);
      this.pushItems(plan, 'memory', 'memory', 'memory', 'title', '', false);
      this.pushItems(plan, 'skills', 'skills', 'skills', 'title', 'description', false);
      this.pushItems(plan, 'mcpServers', 'mcpServers', 'mcpServers', 'title', '', false);
      this.pushItems(plan, 'routines', 'routines', 'routines', 'title', '', false);
      this.pushItems(plan, 'workspaceFiles', 'workspaceFiles', 'workspaceFiles', 'title', '', false);
      const skippedRows = plan['skipped'] as Object[] | undefined;
      const skipped: SkippedView[] = [];
      if (skippedRows !== undefined) {
        for (const raw of skippedRows) {
          const entry = asRecord(raw);
          if (entry !== null) {
            skipped.push({
              id: readString(entry, 'path') ?? '',
              title: readString(entry, 'path') ?? '',
              detail: readString(entry, 'reason') ?? '',
            });
          }
        }
      }
      this.plan = plan;
      this.skipped = skipped;
      this.reviewContent = row.content;
      this.reviewRowId = row.rowId;
      this.botName = readString(plan, 'suggestedName') ?? '';
      this.expandedItem = '';
    } catch (err) {
      this.error = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not read these files'));
    } finally {
      this.saving = false;
    }
  }

  private toggleItem(id: string, checked: boolean): void {
    const items: PlanItemView[] = [];
    for (const item of this.planItems) {
      const next: PlanItemView = {
        id: item.id, group: item.group, title: item.title, detail: item.detail,
        content: item.content, checked: item.id === id ? checked : item.checked, disabled: item.disabled,
      };
      items.push(next);
    }
    this.planItems = items;
  }

  private selectedIds(): SelectedIds {
    const picked: SelectedIds = {
      instructions: [], memory: [], skills: [], mcpServers: [], routines: [], workspaceFiles: [],
    };
    for (const item of this.planItems) {
      if (!item.checked || item.disabled) {
        continue;
      }
      if (item.group === 'instructions') {
        picked.instructions.push(item.id);
      } else if (item.group === 'memory') {
        picked.memory.push(item.id);
      } else if (item.group === 'skills') {
        picked.skills.push(item.id);
      } else if (item.group === 'mcpServers') {
        picked.mcpServers.push(item.id);
      } else if (item.group === 'routines') {
        picked.routines.push(item.id);
      } else if (item.group === 'workspaceFiles') {
        picked.workspaceFiles.push(item.id);
      }
    }
    return picked;
  }

  private selectionBody(): Record<string, Object> {
    const picked = this.selectedIds();
    const memory: Record<string, Object>[] = [];
    for (const id of picked.memory) {
      const entry: Record<string, Object> = {};
      entry['id'] = id;
      entry['destination'] = 'bot';
      memory.push(entry);
    }
    const selection: Record<string, Object> = {};
    selection['instructions'] = picked.instructions;
    selection['memory'] = memory;
    selection['skills'] = picked.skills;
    selection['model'] = false;
    selection['mcpServers'] = picked.mcpServers;
    selection['routines'] = picked.routines;
    selection['apiKeys'] = [] as string[];
    selection['leftovers'] = [] as string[];
    selection['workspaceFiles'] = picked.workspaceFiles;
    return selection;
  }

  private openBot(botId: string, name: string): void {
    const route: ThreadRoute = { botId: botId, groupId: '', title: name };
    this.stack.clear();
    this.stack.pushPathByName('chat', route);
  }

  private async createBot(): Promise<void> {
    if (this.plan === null || !this.botName.trim() || this.saving) {
      return;
    }
    this.error = '';
    this.saving = true;
    try {
      const body = importBody(this.reviewContent);
      body['importKey'] = this.keyFor(this.reviewRowId);
      body['name'] = this.botName.trim();
      body['description'] = readString(this.plan, 'suggestedDescription') ?? '';
      body['computerMode'] = 'team';
      body['selection'] = this.selectionBody();
      const output = await rpc('bots/importCreate', body);
      const bot = asRecord(output);
      const botId = bot !== null ? (readString(bot, 'id') ?? '') : '';
      if (botId) {
        await rosterStore.load();
        const createdName = bot !== null ? (readString(bot, 'name') ?? this.botName.trim()) : this.botName.trim();
        this.openBot(botId, createdName);
      }
    } catch (err) {
      this.error = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not create bot'));
    } finally {
      this.saving = false;
    }
  }

  private toggleRow(rowId: string, checked: boolean): void {
    const rows: ImportBotRow[] = [];
    for (const row of this.rows) {
      rows.push({
        rowId: row.rowId, exportId: row.exportId, name: row.name, content: row.content,
        picked: row.rowId === rowId ? checked : row.picked,
        createdBotId: row.createdBotId, createdName: row.createdName, reason: row.reason,
      });
    }
    this.rows = rows;
  }

  private toggleGroup(key: string, checked: boolean): void {
    const groups: ImportGroupRow[] = [];
    for (const group of this.groups) {
      groups.push({
        key: group.key, name: group.name, memberRefs: group.memberRefs,
        picked: group.key === key ? checked : group.picked,
        createdGroupId: group.createdGroupId, memberNames: group.memberNames, reason: group.reason,
      });
    }
    this.groups = groups;
  }

  private pickedCount(): number {
    let count = 0;
    for (const row of this.rows) {
      if (row.picked && !row.createdBotId) {
        count += 1;
      }
    }
    return count;
  }

  private groupMemberRows(group: ImportGroupRow): ImportBotRow[] {
    const matched: ImportBotRow[] = [];
    for (const ref of group.memberRefs) {
      for (const row of this.rows) {
        const match = row.exportId.length > 0 && row.exportId === ref
          ? true
          : normalizeKey(row.name) === normalizeKey(ref);
        if (match && !matched.includes(row)) {
          matched.push(row);
        }
      }
    }
    return matched;
  }

  private groupNote(group: ImportGroupRow): string {
    const members = this.groupMemberRows(group);
    const imported: string[] = [];
    for (const row of members) {
      if (row.createdBotId) {
        imported.push(row.createdName || row.name);
      }
    }
    const names = group.memberNames.length > 0 ? group.memberNames : imported.join(', ');
    if (group.reason.length > 0) {
      return group.reason;
    }
    if (imported.length > 0 && imported.length < 2) {
      return t('Needs at least 2 imported bots.');
    }
    if (imported.length > 10) {
      return t('Groups can have at most 10 bots.');
    }
    return names;
  }

  private async importSelected(): Promise<void> {
    if (this.saving) {
      return;
    }
    this.error = '';
    this.saving = true;
    try {
      const sent: ImportBotRow[] = [];
      for (const row of this.rows) {
        if (row.picked && !row.createdBotId) {
          sent.push(row);
        }
      }
      const agents: ManyAgent[] = [];
      for (const row of sent) {
        const file: ImportFile = { path: GROK_BOT_EXPORT_PATH, content: row.content };
        const files: ImportFile[] = [file];
        agents.push({ importKey: this.keyFor(row.rowId), files: files });
      }
      let results: Object = [] as string[];
      if (sent.length > 0) {
        const agentsBody: Record<string, Object> = {};
        agentsBody['agents'] = agents;
        results = await rpc('bots/importMany', agentsBody);
      }
      const resultList = Array.isArray(results) ? results as Object[] : [];
      const updated: ImportBotRow[] = [];
      for (const row of this.rows) {
        const index = sent.indexOf(row);
        if (index < 0) {
          updated.push(row);
          continue;
        }
        const raw = resultList[index];
        const entry = raw !== undefined ? asRecord(raw) : null;
        const bot = entry !== null ? asRecord(entry['bot'] as Object) : null;
        if (bot !== null) {
          const botId = readString(bot, 'id') ?? '';
          updated.push({
            rowId: row.rowId, exportId: row.exportId, name: row.name, content: row.content,
            picked: row.picked, createdBotId: botId,
            createdName: readString(bot, 'name') ?? row.name, reason: '',
          });
        } else {
          const reason = entry !== null ? (readString(entry, 'error') ?? t('Could not create bots')) : t('Could not create bots');
          updated.push({
            rowId: row.rowId, exportId: row.exportId, name: row.name, content: row.content,
            picked: row.picked, createdBotId: '', createdName: '', reason: reason,
          });
        }
      }
      this.rows = updated;
      await this.restoreGroups();
      await rosterStore.load();
    } catch (err) {
      this.error = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not create bots'));
    } finally {
      this.saving = false;
    }
  }

  private async restoreGroups(): Promise<void> {
    const requests: GroupRequest[] = [];
    const targets: ImportGroupRow[] = [];
    for (const group of this.groups) {
      if (!group.picked || group.createdGroupId) {
        continue;
      }
      const members = this.groupMemberRows(group);
      const botIds: string[] = [];
      for (const row of members) {
        if (row.createdBotId && !botIds.includes(row.createdBotId)) {
          botIds.push(row.createdBotId);
        }
      }
      if (botIds.length < 2) {
        const note: ImportGroupRow = {
          key: group.key, name: group.name, memberRefs: group.memberRefs, picked: group.picked,
          createdGroupId: '', memberNames: group.memberNames, reason: t('Needs at least 2 imported bots.'),
        };
        this.replaceGroup(note);
        continue;
      }
      if (botIds.length > 10) {
        const note: ImportGroupRow = {
          key: group.key, name: group.name, memberRefs: group.memberRefs, picked: group.picked,
          createdGroupId: '', memberNames: group.memberNames, reason: t('Groups can have at most 10 bots.'),
        };
        this.replaceGroup(note);
        continue;
      }
      requests.push({ name: group.name, botIds: botIds });
      targets.push(group);
    }
    if (requests.length === 0) {
      return;
    }
    const body: Record<string, Object> = {};
    body['groups'] = requests;
    const results = await rpc('bots/importGroups', body);
    const list = Array.isArray(results) ? results as Object[] : [];
    for (let index = 0; index < targets.length; index += 1) {
      const group = targets[index]!;
      const entry = list[index] !== undefined ? asRecord(list[index]!) : null;
      const created = entry !== null ? asRecord(entry['group'] as Object) : null;
      if (created !== null) {
        const members = created['members'] as Object[] | undefined;
        const names: string[] = [];
        if (members !== undefined) {
          for (const raw of members) {
            const member = asRecord(raw);
            const name = member !== null ? readString(member, 'name') : null;
            if (name !== null) {
              names.push(name);
            }
          }
        }
        this.replaceGroup({
          key: group.key, name: group.name, memberRefs: group.memberRefs, picked: group.picked,
          createdGroupId: readString(created, 'id') ?? group.key, memberNames: names.join(', '), reason: '',
        });
      } else {
        this.replaceGroup({
          key: group.key, name: group.name, memberRefs: group.memberRefs, picked: group.picked,
          createdGroupId: '', memberNames: group.memberNames,
          reason: entry !== null ? (readString(entry, 'error') ?? t('Could not create bots')) : t('Could not create bots'),
        });
      }
    }
  }

  private replaceGroup(next: ImportGroupRow): void {
    const groups: ImportGroupRow[] = [];
    for (const group of this.groups) {
      groups.push(group.key === next.key ? next : group);
    }
    this.groups = groups;
  }

  private firstCreated(): ImportBotRow | null {
    for (const row of this.rows) {
      if (row.createdBotId) {
        return row;
      }
    }
    return null;
  }

  private planGroupItems(group: string): PlanItemView[] {
    return this.planItems.filter((item: PlanItemView): boolean => item.group === group);
  }

  private importedFirst(): void {
    const first = this.firstCreated();
    if (first !== null) {
      this.openBot(first.createdBotId, first.createdName || first.name);
    }
  }

  private canCreatePlan(): boolean {
    return this.plan !== null && this.botName.trim().length > 0 && !this.saving && !this.reading;
  }

  private importLabel(): string {
    if (this.saving) {
      return t('Importing…');
    }
    const picked = this.pickedCount();
    if (picked > 0) {
      return String(picked);
    }
    return '';
  }

  @Builder
  planSection(group: string, label: string) {
    if (this.planGroupItems(group).length > 0) {
      Text(t(label))
        .fontSize(typeScale.secondary.fontSize)
        .fontColor(appearance.tokens().mutedForeground)
        .width('100%')
      ForEach(this.planGroupItems(group), (item: PlanItemView) => {
        ModelToggleRow({
          label: item.title,
          value: item.checked,
          disabled: item.disabled || this.saving,
          onChange: (value: boolean): void => { this.toggleItem(item.id, value); },
        })
        if (item.detail) {
          Text(item.detail)
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .width('100%')
        }
        ModelSettingsRow({
          title: this.expandedItem === item.id ? t('Hide preview') : t('Preview'),
          chevron: this.expandedItem !== item.id,
          onTap: (): void => { this.expandedItem = this.expandedItem === item.id ? '' : item.id; },
        })
        if (this.expandedItem === item.id) {
          Text(item.content)
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().foreground)
            .width('100%')
            .padding(12)
            .backgroundColor(appearance.tokens().card)
            .borderRadius(10)
        }
      }, (item: PlanItemView): string => item.id)
    }
  }

  build() {
    NavDestination() {
      Stack() {
        Column({ space: 12 }) {
          ModelPageHeader({ title: t('Import an agent'), onBack: (): void => { this.stack.pop(); } })
          if (this.error) {
            ErrorText({ message: this.error })
          }
          Scroll() {
            Column({ space: 12 }) {
              if (this.plan !== null) {
                Field({ label: t('Name'), value: this.botName,
                  onChange: (value: string): void => { this.botName = value; } })
                this.planSection('instructions', 'Instructions')
                this.planSection('memory', 'Memory')
                this.planSection('skills', 'Skills')
                this.planSection('mcpServers', 'MCP servers')
                this.planSection('routines', 'Routines')
                this.planSection('workspaceFiles', 'Workspace files')
                if (this.skipped.length > 0) {
                  Text(t('Not imported'))
                    .fontSize(typeScale.secondary.fontSize)
                    .fontColor(appearance.tokens().mutedForeground)
                    .width('100%')
                  ForEach(this.skipped, (entry: SkippedView) => {
                    ModelSettingsRow({ title: entry.title, detail: entry.detail, interactive: false })
                  }, (entry: SkippedView): string => entry.id)
                }
                ActionButton({
                  label: this.saving ? t('Creating…') : t('Create'),
                  disabled: !this.canCreatePlan(),
                  onTap: (): void => { void this.createBot(); },
                })
                if (this.rows.length > 1) {
                  ActionButton({ label: t('Back to list'), kind: 'secondary',
                    onTap: (): void => { this.plan = null; } })
                }
              } else if (this.rows.length > 0) {
                Text(t('Bots'))
                  .fontSize(typeScale.secondary.fontSize)
                  .fontColor(appearance.tokens().mutedForeground)
                  .width('100%')
                ForEach(this.rows, (row: ImportBotRow) => {
                  if (row.createdBotId) {
                    ModelSettingsRow({ title: row.name, value: t('Imported'), interactive: false })
                  } else {
                    ModelToggleRow({
                      label: row.name,
                      detail: row.reason,
                      value: row.picked,
                      disabled: this.saving,
                      onChange: (value: boolean): void => { this.toggleRow(row.rowId, value); },
                    })
                    ModelSettingsRow({ title: t('Review {0}', { '0': row.name }), chevron: true,
                      disabled: this.saving,
                      onTap: (): void => { void this.openReview(row); } })
                  }
                }, (row: ImportBotRow): string => row.rowId)
                if (this.groups.length > 0) {
                  Text(t('Groups'))
                    .fontSize(typeScale.secondary.fontSize)
                    .fontColor(appearance.tokens().mutedForeground)
                    .width('100%')
                  ForEach(this.groups, (group: ImportGroupRow) => {
                    if (group.createdGroupId) {
                      ModelSettingsRow({ title: group.name, detail: this.groupNote(group),
                        value: t('Imported'), interactive: false })
                    } else {
                      ModelToggleRow({
                        label: group.name,
                        detail: this.groupNote(group),
                        value: group.picked,
                        disabled: this.saving,
                        onChange: (value: boolean): void => { this.toggleGroup(group.key, value); },
                      })
                    }
                  }, (group: ImportGroupRow): string => group.key)
                }
                if (this.pickedCount() > 0) {
                  ActionButton({
                    label: t('Import ({pickedBotsCount})', { 'pickedBotsCount': this.importLabel() }),
                    busy: this.saving,
                    onTap: (): void => { void this.importSelected(); },
                  })
                }
                if (this.firstCreated() !== null) {
                  ActionButton({ label: t('Done'), kind: this.pickedCount() > 0 ? 'secondary' : 'primary',
                    onTap: (): void => { this.importedFirst(); } })
                }
                ActionButton({
                  label: t('Choose another file'),
                  kind: 'secondary',
                  disabled: this.saving,
                  onTap: (): void => {
                    this.resetBatch();
                    this.error = '';
                  },
                })
              } else {
                ModelSettingsRow({
                  title: this.copied ? t('Prompt copied') : t('Copy export prompt'),
                  onTap: (): void => { void this.copyPrompt(); },
                })
                ModelSettingsRow({ title: t('Choose .zip or export file'), chevron: true,
                  disabled: this.reading,
                  onTap: (): void => { void this.pickFiles(); } })
                ModelSettingsRow({ title: t('Paste reply'), chevron: true,
                  disabled: this.reading,
                  onTap: (): void => { this.pasteOpen = !this.pasteOpen; } })
                if (this.pasteOpen) {
                  Field({ label: t('Paste the reply'), value: this.reply,
                    onChange: (value: string): void => { this.reply = value; } })
                  ActionButton({
                    label: this.reading ? t('Loading…') : t('Continue'),
                    disabled: !this.reply.trim() || this.reading,
                    onTap: (): void => { void this.continuePaste(); },
                  })
                }
              }
            }
            .width('100%')
          }
          .layoutWeight(1)
          .scrollBar(BarState.Off)
        }
        .padding(20)
        GrokImportParserHost()
      }
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
