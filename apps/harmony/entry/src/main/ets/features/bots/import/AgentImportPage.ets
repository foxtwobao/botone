import type { common } from '@kit.AbilityKit';
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { ActionButton, ErrorText, Field } from '../../../uikit/controls';
import { ModelMenuRow, ModelPageHeader, ModelSectionLabel, ModelSettingsRow, ModelToggleRow } from '../../models/ui/model-controls';
import { putClipboard } from '../../chat/bubble-clipboard';
import { t } from '../../../i18n/i18n';
import { RpcError, errorText } from '../../../net/errors';
import { captureContext, rpc } from '../../../net/rpc';
import type { RpcContext } from '../../../net/rpc';
import { selectedSpaceId } from '../../../net/session';
import { contextIsCurrent, currentScope, queryCache } from '../../../query/query-cache';
import type { ThreadRoute } from '../../chat/thread-route';
import { newClientNonce } from '../../../thread/thread-send';
import { rosterStore } from '../../../stores/roster-store';
import grok from './grok-core.generated';
import type { BotIdentity, GroupFailure, GroupMember, ImportPlan, GrokImportItemResult, PlanItem, ResolvedGroup, SkippedItem } from './grok-core.generated';
import { ImportBatch, previewBody, withinLimit } from './grok-import-engine';
import type { ImportRow } from './grok-import-engine';
import { readGrokExport } from './grok-import-files';
import { agentImportSelection, agentImportUncheckedByDefault, disabledItem, instructionLength } from './agent-import-selection';
import { groupNote, importFailure, itemDetail, itemTitle, skipReason } from './import-labels';

interface BotChoice {
  row: ImportRow;
  title: string;
  picked: boolean;
  imported: boolean;
  error: string;
}

interface GroupChoice {
  key: string;
  title: string;
  detail: string;
  ready: boolean;
  picked: boolean;
  imported: boolean;
}

function failure(err: Error, fallback: string): string {
  if (err.message === grok.AGENT_IMPORT_NOT_FOUND) return importFailure('not_export', fallback);
  if (err instanceof RpcError) return importFailure(err.reason, errorText(err, fallback));
  return importFailure(err.message, fallback);
}

function itemError(result?: GrokImportItemResult): string {
  const reason = result?.error === grok.AGENT_IMPORT_NOT_FOUND ? 'not_export' : result?.data?.reason ?? '';
  return importFailure(reason, result?.error || t('Could not create bots'));
}

@ComponentV2
export struct AgentImportPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Local error: string = '';
  @Local copied: boolean = false;
  @Local pasteOpen: boolean = false;
  @Local reply: string = '';
  @Local busy: boolean = false;
  @Local bots: BotChoice[] = [];
  @Local groups: GroupChoice[] = [];
  @Local plan: ImportPlan | null = null;
  @Local name: string = '';
  @Local unchecked: Set<string> = new Set<string>();
  @Local destinations: Record<string, string> = {};
  @Local expanded: string = '';
  private scope: string = '';
  private timer: number = -1;
  private batch: ImportBatch = new ImportBatch({ rows: [], groups: [] });
  private reviewing: ImportRow | null = null;

  aboutToAppear(): void {
    this.scope = currentScope();
  }

  aboutToDisappear(): void {
    this.scope = '';
    clearTimeout(this.timer);
  }

  private active(): boolean {
    return this.scope === currentScope();
  }

  private async copyPrompt(): Promise<void> {
    const ok = await putClipboard(grok.GROK_BOT_EXPORT_PROMPT);
    if (!this.active()) return;
    this.copied = ok;
    this.error = ok ? '' : t('Something went wrong. Try again.');
    clearTimeout(this.timer);
    if (ok) this.timer = setTimeout((): void => { this.copied = false; }, 2000);
  }

  private groupChoice(group: ResolvedGroup): GroupChoice {
    const created = this.batch.restored.get(group.key);
    const members = created ? created.members.map((member: GroupMember): string => member.name) :
      group.importedBotIds.map((id: string): string => this.batch.bots.get(id)?.name ??
        this.batch.rows.find((row: ImportRow): boolean => row.id === id)?.name ?? '');
    const note = this.batch.groupErrors.get(group.key) ?? groupNote(group);
    const ready = group.status === 'ready';
    return {
      key: group.key, title: group.name, ready: ready, imported: created !== undefined,
      picked: ready && !this.batch.omitted.has(group.key),
      detail: [members.join(', '), note].filter((part: string): boolean => part.length > 0).join('\n'),
    };
  }

  private refreshChoices(): void {
    this.bots = this.batch.rows.map((row: ImportRow): BotChoice => ({
      row: row, title: this.batch.bots.get(row.id)?.name ?? (row.name || t('Grok Bot')),
      imported: this.batch.bots.has(row.id), picked: !this.batch.unpicked.has(row.id),
      error: this.batch.botErrors.get(row.id) ?? '',
    }));
    this.groups = this.batch.previewGroups().map((group: ResolvedGroup): GroupChoice => this.groupChoice(group));
  }

  private pick(set: Set<string>, key: string, on: boolean): void {
    if (this.busy) return;
    if (on) set.delete(key);
    else set.add(key);
    this.refreshChoices();
  }

  private async preview(row: ImportRow): Promise<void> {
    const context = await captureContext();
    if (!this.active() || !contextIsCurrent(context)) return;
    const plan = await rpc('bots/importPreview', previewBody(row), { context: context }) as ImportPlan;
    if (!this.active() || !contextIsCurrent(context)) return;
    this.reviewing = row;
    this.name = plan.suggestedName;
    this.expanded = '';
    this.destinations = {};
    this.unchecked = new Set<string>(agentImportUncheckedByDefault(plan));
    this.plan = plan;
  }

  private async load(row?: ImportRow, reply?: string): Promise<void> {
    if (this.busy || !this.active()) return;
    this.busy = true;
    this.error = '';
    try {
      if (row) {
        await this.preview(row);
        return;
      }
      const bundle = await readGrokExport(this.getUIContext().getHostContext() as common.UIAbilityContext, reply);
      if (!bundle || !this.active()) return;
      this.batch = new ImportBatch(bundle);
      this.refreshChoices();
      if (bundle.rows.length === 1 && !bundle.groups.length) await this.preview(bundle.rows[0]);
      this.reply = '';
      this.pasteOpen = false;
    } catch (err) {
      if (this.active()) this.error = failure(err as Error, t('Could not read these files'));
    } finally {
      this.busy = false;
    }
  }

  private closeReview(): void {
    this.reviewing = null;
    this.plan = null;
    this.error = '';
    if (this.bots.length === 1 && !this.groups.length) this.chooseAnother();
  }

  private chooseAnother(): void {
    this.error = '';
    this.batch = new ImportBatch({ rows: [], groups: [] });
    this.refreshChoices();
  }

  private openBot(bot: BotIdentity): void {
    if (!this.active()) return;
    const route: ThreadRoute = {
      botId: bot.id, groupId: '', title: bot.name, name: bot.name, spaceId: selectedSpaceId(),
    };
    this.stack.clear();
    this.stack.pushPathByName('chat', route);
  }

  private firstCreated(): BotIdentity | undefined {
    for (const row of this.batch.rows) {
      const bot = this.batch.bots.get(row.id);
      if (bot) return bot;
    }
    return undefined;
  }

  private tooLong(): boolean {
    return this.plan !== null && instructionLength(this.plan, this.unchecked) > grok.BOT_INSTRUCTIONS_MAX_LENGTH;
  }

  private async saveOne(context: RpcContext, plan: ImportPlan, row: ImportRow): Promise<BotIdentity | undefined> {
    const body = previewBody(row);
    body['importKey'] = this.batch.keyFor(row.id, newClientNonce);
    body['name'] = this.name.trim();
    body['description'] = plan.suggestedDescription.trim().slice(0, grok.BOT_DESCRIPTION_MAX_LENGTH);
    body['computerMode'] = 'team';
    body['selection'] = agentImportSelection(plan, this.unchecked, plan.model?.status === 'ready', this.destinations);
    const bot = await rpc('bots/importCreate', body, { context: context }) as BotIdentity;
    if (!this.active() || !contextIsCurrent(context)) return undefined;
    this.batch.bots.set(row.id, bot);
    this.batch.botErrors.delete(row.id);
    if (this.batch.rows.length === this.batch.bots.size && this.batch.groups.length === this.batch.restored.size) {
      return bot;
    }
    this.closeReview();
    return undefined;
  }

  private async saveBatch(context: RpcContext): Promise<BotIdentity | undefined> {
    const picked = this.batch.picked();
    const sent = picked.filter(withinLimit);
    for (const row of picked) {
      if (!withinLimit(row)) this.batch.botErrors.set(row.id, t('This export is too large to import.'));
    }
    const outcome = await this.batch.run(sent, newClientNonce,
      async (proc: string, body: Record<string, Object>): Promise<GrokImportItemResult[]> => {
        if (!this.active() || !contextIsCurrent(context)) throw new Error('cancelled');
        return await rpc(proc, body, { context: context }) as GrokImportItemResult[];
      });
    if (!this.active() || !contextIsCurrent(context)) return undefined;
    outcome.botResults.forEach((result: GrokImportItemResult, index: number): void => {
      const id = sent[index].id;
      if (result.bot) this.batch.botErrors.delete(id);
      else this.batch.botErrors.set(id, itemError(result));
    });
    for (const key of outcome.createdGroups.keys()) this.batch.groupErrors.delete(key);
    outcome.failedGroups.forEach((failed: GroupFailure, key: string): void => {
      const message = failed.kind === 'too_few' ? t('Needs at least 2 imported bots.') :
        failed.kind === 'too_many' ? t('Groups can have at most 10 bots.') : itemError(failed.result);
      this.batch.groupErrors.set(key, message);
    });
    if (outcome.kind === 'interrupted') {
      this.error = outcome.error ? failure(outcome.error, t('Could not create bots')) : t('Could not create bots');
      return undefined;
    }
    if (outcome.hadPartialGroup || this.batch.botErrors.size || this.batch.groupErrors.size) return undefined;
    return this.firstCreated();
  }

  private async save(): Promise<void> {
    if (this.busy || !this.active() || (this.plan && (!this.name.trim() || this.tooLong()))) return;
    this.busy = true;
    this.error = '';
    try {
      const context = await captureContext();
      if (!this.active() || !contextIsCurrent(context)) return;
      const open = this.plan && this.reviewing ? await this.saveOne(context, this.plan, this.reviewing) :
        await this.saveBatch(context);
      if (!this.active() || !contextIsCurrent(context)) return;
      this.refreshChoices();
      if (this.batch.bots.size) {
        queryCache.invalidate('bots/list');
        await rosterStore.load();
      }
      if (open && contextIsCurrent(context)) this.openBot(open);
    } catch (err) {
      if (this.active()) this.error = failure(err as Error, this.plan ? t('Could not create bot') : t('Could not create bots'));
    } finally {
      this.busy = false;
    }
  }

  private checkItem(id: string, on: boolean): void {
    const unchecked = new Set<string>(this.unchecked);
    if (on) unchecked.delete(id);
    else unchecked.add(id);
    this.unchecked = unchecked;
  }

  private destination(id: string, value: string): void {
    const destinations: Record<string, string> = {};
    for (const key of Object.keys(this.destinations)) destinations[key] = this.destinations[key];
    destinations[id] = value;
    this.destinations = destinations;
  }

  @Builder
  section(label: string, items: PlanItem[], memory: boolean = false, routine: boolean = false) {
    if (items.length) {
      ModelSectionLabel({ label: label })
      ForEach(items, (item: PlanItem) => {
        ModelToggleRow({ label: itemTitle(item), detail: itemDetail(item, routine),
          value: !disabledItem(item) && !this.unchecked.has(item.id), disabled: this.busy || disabledItem(item),
          onChange: (on: boolean): void => { this.checkItem(item.id, on); } })
        if (memory && !this.unchecked.has(item.id)) {
          ModelMenuRow({ label: t('Memory destination'), selected: this.destinations[item.id] ?? 'bot',
            value: this.destinations[item.id] === 'space' ? t('Shared memory') : t('Bot memory'),
            choices: [{ key: 'bot', label: t('Bot memory') }, { key: 'space', label: t('Shared memory') }],
            disabled: this.busy, onSelect: (value: string): void => { this.destination(item.id, value); } })
        }
        if (item.content) {
          ModelSettingsRow({ title: this.expanded === item.id ? t('Hide preview') : t('Preview'),
            tinted: true, onTap: (): void => { this.expanded = this.expanded === item.id ? '' : item.id; } })
          if (this.expanded === item.id) {
            Text(item.content).fontSize(typeScale.secondary.fontSize).fontColor(appearance.tokens().foreground)
              .width('100%').padding(16).backgroundColor(appearance.tokens().card)
          }
        }
      }, (item: PlanItem): string => item.id)
    }
  }

  @Builder
  review(plan: ImportPlan) {
    Field({ label: t('Name'), placeholder: t('Name this bot'), value: this.name, disabled: this.busy,
      maxLength: grok.BOT_NAME_MAX_LENGTH, onChange: (text: string): void => { this.name = text; } })
    this.section(t('Instructions'), plan.instructions)
    if (this.tooLong()) {
      ErrorText({ message: t('Instructions are too long. Untick some files.') })
    }
    this.section(t('Memory'), plan.memory, true)
    this.section(t('Skills'), plan.skills)
    this.section(t('MCP servers'), plan.mcpServers)
    this.section(t('Routines'), plan.routines, false, true)
    this.section(t('Workspace files'), plan.workspaceFiles ?? [])
    if (plan.model) {
      ModelSectionLabel({ label: t('Model') })
      ModelToggleRow({ label: plan.model.title, disabled: this.busy || plan.model.status !== 'ready',
        detail: plan.model.status === 'needs_key' ? t('Connect this model\'s provider first.') : '',
        value: plan.model.status === 'ready' && !this.unchecked.has(plan.model.id),
        onChange: (on: boolean): void => { if (plan.model) this.checkItem(plan.model.id, on); } })
    }
    this.section(t('API keys'), plan.apiKeys)
    this.section(t('Other'), plan.leftovers)
    if (plan.skipped.length) {
      ModelSectionLabel({ label: t('Not imported') })
      ForEach(plan.skipped, (entry: SkippedItem) => {
        ModelSettingsRow({ title: entry.path, detail: skipReason(entry, plan.source), interactive: false })
      })
    }
    ActionButton({ label: this.busy ? t('Creating…') : t('Create'), busy: this.busy,
      disabled: !this.name.trim() || this.tooLong(), onTap: (): void => { void this.save(); } })
    ActionButton({ label: this.groups.length || this.bots.length > 1 ? t('Back to list') : t('Choose another file'),
      kind: 'secondary', disabled: this.busy, onTap: (): void => { this.closeReview(); } })
  }

  private batchLabel(): string {
    if (this.busy) return t('Importing…');
    const count = this.bots.filter((bot: BotChoice): boolean => !bot.imported && bot.picked).length;
    if (count) return t('Import ({pickedBotsCount})', { 'pickedBotsCount': String(count) });
    const groups = this.groups.filter((group: GroupChoice): boolean => !group.imported && group.picked).length;
    return groups ? t('Restore groups ({pickedGroupsCount})', { 'pickedGroupsCount': String(groups) }) : '';
  }

  @Builder
  batchList() {
    ModelSectionLabel({ label: t('Bots') })
    ForEach(this.bots, (bot: BotChoice) => {
      if (bot.imported) {
        ModelSettingsRow({ title: bot.title, value: t('Imported'), interactive: false })
      } else {
        ModelToggleRow({ label: bot.title, detail: bot.error, value: bot.picked, disabled: this.busy,
          onChange: (on: boolean): void => { this.pick(this.batch.unpicked, bot.row.id, on); } })
        ModelSettingsRow({ title: t('Review {0}', { '0': bot.title }), chevron: true, disabled: this.busy,
          onTap: (): void => { void this.load(bot.row); } })
      }
    }, (bot: BotChoice): string => `${bot.row.id}:${bot.picked}:${bot.imported}:${bot.error}`)
    if (this.groups.length) {
      ModelSectionLabel({ label: t('Groups') })
      ForEach(this.groups, (group: GroupChoice) => {
        if (group.imported) {
          ModelSettingsRow({ title: group.title, detail: group.detail, value: t('Imported'), interactive: false })
        } else {
          ModelToggleRow({ label: group.title, detail: group.detail, value: group.picked,
            disabled: this.busy || !group.ready,
            onChange: (on: boolean): void => { this.pick(this.batch.omitted, group.key, on); } })
        }
      }, (group: GroupChoice): string => `${group.key}:${group.imported}:${group.picked}:${group.detail}`)
    }
    if (this.batchLabel()) {
      ActionButton({ label: this.batchLabel(), busy: this.busy, onTap: (): void => { void this.save(); } })
    }
    if (this.bots.some((bot: BotChoice): boolean => bot.imported)) {
      ActionButton({ label: t('Done'), kind: 'secondary', disabled: this.busy, onTap: (): void => {
        const bot = this.firstCreated();
        if (bot) this.openBot(bot);
      } })
    }
    ActionButton({ label: t('Choose another file'), kind: 'secondary', disabled: this.busy,
      onTap: (): void => { this.chooseAnother(); } })
  }

  @Builder
  sourcePicker() {
    ModelSectionLabel({ label: t('Grok Bot') })
    ModelSettingsRow({ title: this.copied ? t('Prompt copied') : t('Copy export prompt'), disabled: this.busy,
      onTap: (): void => { void this.copyPrompt(); } })
    ModelSettingsRow({ title: t('Choose .zip or export file'), chevron: true, disabled: this.busy,
      onTap: (): void => { void this.load(); } })
    ModelSettingsRow({ title: t('Paste reply'), disabled: this.busy,
      onTap: (): void => { this.pasteOpen = !this.pasteOpen; } })
    if (this.pasteOpen) {
      TextArea({ text: this.reply, placeholder: t('Paste the reply') })
        .height(164).width('100%').accessibilityText(t('Paste the reply')).enabled(!this.busy)
        .maxLength(grok.GROK_BOT_REPLY_MAX_LENGTH + 1).onChange((text: string): void => { this.reply = text; })
      ActionButton({ label: this.busy ? t('Loading…') : t('Continue'), busy: this.busy,
        disabled: !this.reply.trim(), onTap: (): void => { void this.load(undefined, this.reply); } })
    } else if (this.busy) {
      LoadingProgress().width(44).height(44).accessibilityText(t('Loading…'))
    }
  }

  build() {
    NavDestination() {
      Column() {
        ModelPageHeader({ title: t('Import an agent'), onBack: (): void => { if (!this.busy) this.stack.pop(); } })
        Scroll() {
          Column({ space: 12 }) {
            if (this.plan) {
              this.review(this.plan)
            } else if (this.bots.length) {
              this.batchList()
            } else {
              this.sourcePicker()
            }
            ErrorText({ message: this.error })
          }.width('100%').padding(20)
        }.layoutWeight(1)
      }
    }
    .hideTitleBar(true)
    .onBackPressed((): boolean => this.busy)
    .backgroundColor(appearance.tokens().background)
  }
}
