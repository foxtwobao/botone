import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText, Field } from '../../uikit/controls';
import { ModelMenuChoice, ModelMenuRow, ModelPageHeader, ModelSettingsRow, ModelToggleRow } from '../models/ui/model-controls';
import { t } from '../../i18n/i18n';
import { CollectionsStore, type CollectionView } from './collections-store';
import { collectionRecordTitle, formatFieldValue, type CollectionFieldOptionView, type CollectionFieldView, type CollectionRecordView } from './record-format-rules';
import {
  buildRecordSubmitValues, createRecordDraft, defaultCollectionFields, editableRecordFields,
  isRecordDraftValid, updateRecordDraft,
} from './record-draft-rules';
import type { RecordDraftView } from './record-draft-rules';
import { AskBotSheet } from './workspace-session';

interface CollectionRecordRowView {
  id: string;
  title: string;
  secondary: string;
}

@ComponentV2
export struct CollectionsPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param collectionId: string = '';
  @Local listName: string = '';
  @Local withStatus: boolean = true;
  @Local showNewList: boolean = false;
  @Local editingRecordId: string = '';
  @Local editingOpen: boolean = false;
  @Local draft: RecordDraftView = { values: {}, dirty: new Set<string>() };
  @Local store: CollectionsStore = new CollectionsStore();
  private editingListId: string = '';

  aboutToAppear(): void {
    this.store.start(this.collectionId, (): void => { this.closeSheet(); });
  }

  aboutToDisappear(): void {
    this.store.session.stop();
  }

  private closeSheet(): void {
    this.showNewList = false;
    this.listName = '';
    this.withStatus = true;
    this.editingOpen = false;
    this.editingRecordId = '';
    this.editingListId = '';
    this.store.save.reset();
  }

  private currentCollection(): CollectionView | null {
    return this.store.activeCollection();
  }

  private canAsk(): boolean {
    const collection = this.currentCollection();
    return !!collection && this.store.session.targets(!!collection.memberUserId).length > 0;
  }

  private openAsk(row?: CollectionRecordRowView): void {
    const list = this.currentCollection();
    if (!list) return;
    const text = row ? [t('List'), list.name, row.title, row.secondary].filter((item: string): boolean => !!item).join(' · ') + '\n' :
      t('Add records to the "{0}" list: ', { '0': list.name });
    this.store.session.ask(this.stack, text, !!list.memberUserId);
  }

  private beginRecord(recordId: string = ''): void {
    const collection = this.currentCollection();
    if (collection === null) {
      return;
    }
    const source = recordId
      ? this.store.records.find((row) => row.id === recordId)?.values
      : null;
    if (this.store.save.pending || (recordId && !source)) return;
    this.store.save.reset();
    this.editingListId = collection.id;
    this.draft = createRecordDraft(collection.fields, source ?? null);
    this.editingRecordId = recordId;
    this.editingOpen = true;
  }

  private async createList(): Promise<void> {
    if (!this.listName.trim()) {
      return;
    }
    const fields = defaultCollectionFields(
      t('Title'), t('Status'), t('Open'), t('In progress'), t('Done'), t('Notes'), this.withStatus,
    );
    const input: Record<string, Object> = {};
    input['kind'] = 'createList';
    input['name'] = this.listName.trim();
    input['fields'] = fields;
    if (await this.store.save.run(input)) this.closeSheet();
  }

  private canSaveRecord(): boolean {
    const list = this.currentCollection();
    return !!list && list.id === this.editingListId && isRecordDraftValid(list.fields, this.draft) &&
      (!this.editingRecordId || this.draft.dirty.size > 0);
  }

  private async saveRecord(): Promise<void> {
    const collection = this.currentCollection();
    if (collection === null || !this.canSaveRecord()) {
      return;
    }
    const input: Record<string, Object> = {};
    input['kind'] = 'saveRecord';
    input['collectionId'] = collection.id;
    input['values'] = buildRecordSubmitValues(collection.fields, this.draft, this.editingRecordId.length > 0);
    if (this.editingRecordId) {
      input['recordId'] = this.editingRecordId;
    }
    const ok = await this.store.save.run(input);
    if (ok) this.closeSheet();
  }

  private async togglePin(): Promise<void> {
    const collection = this.currentCollection();
    if (collection === null) {
      return;
    }
    const input: Record<string, Object> = {};
    input['kind'] = collection.pinned ? 'unpin' : 'pin';
    input['collectionId'] = collection.id;
    await this.store.save.run(input);
  }

  private confirmDeleteList(): void {
    const collection = this.currentCollection();
    if (collection === null || collection.kind === 'calendar') {
      return;
    }
    this.getUIContext().showAlertDialog({
      title: t('Delete list?'),
      message: t('This removes the list and its records.'),
      autoCancel: true,
      buttons: [
        { value: t('Cancel'), action: (): void => {} },
        {
          value: t('Delete'),
          fontColor: appearance.tokens().destructive,
          action: (): void => { void this.deleteList(collection.id); },
        },
      ],
    });
  }

  private async deleteList(id: string): Promise<void> {
    const input: Record<string, Object> = {};
    if (id !== this.store.activeCollectionId) return;
    input['kind'] = 'archiveList';
    input['collectionId'] = id;
    await this.store.save.run(input);
  }

  private confirmDeleteRecord(): void {
    const collection = this.currentCollection();
    if (collection === null || !this.editingRecordId) {
      return;
    }
    const recordId = this.editingRecordId;
    this.getUIContext().showAlertDialog({
      title: t('Delete record?'),
      message: t('This removes the record from this list.'),
      autoCancel: true,
      buttons: [
        { value: t('Cancel'), action: (): void => {} },
        {
          value: t('Delete'),
          fontColor: appearance.tokens().destructive,
          action: (): void => { void this.deleteRecord(collection.id, recordId); },
        },
      ],
    });
  }

  private async deleteRecord(collectionId: string, recordId: string): Promise<void> {
    const input: Record<string, Object> = {};
    if (collectionId !== this.store.activeCollectionId || recordId !== this.editingRecordId) return;
    input['kind'] = 'archiveRecord';
    input['collectionId'] = collectionId;
    input['recordId'] = recordId;
    const ok = await this.store.save.run(input);
    if (ok) this.closeSheet();
  }

  private recordRows(): CollectionRecordRowView[] {
    const collection = this.currentCollection();
    const rows: CollectionRecordRowView[] = [];
    if (collection === null) {
      return rows;
    }
    const summaryField = collection.fields.find((field) => !field.primary && field.type !== 'relation');
    for (const record of this.store.records) {
      const secondary = summaryField
        ? formatFieldValue(summaryField, record.values[summaryField.id] as Object, t('Yes'), t('No'))
        : '';
      const wrapped: CollectionRecordView = { values: record.values };
      rows.push({
        id: record.id,
        title: collectionRecordTitle(collection.fields, wrapped, t('Untitled')),
        secondary: secondary,
      });
    }
    return rows;
  }

  private editableFieldRows(): CollectionFieldView[] {
    return editableRecordFields(this.currentCollection()?.fields ?? []);
  }

  private fieldText(fieldId: string): string {
    const raw = this.draft.values[fieldId];
    return raw === undefined || raw === null ? '' : String(raw);
  }

  private boolValue(fieldId: string): boolean {
    return this.draft.values[fieldId] === true;
  }

  private selectedOptionIds(fieldId: string): string[] {
    const raw = this.draft.values[fieldId];
    if (Array.isArray(raw)) {
      const ids: string[] = [];
      for (const item of raw as Object[]) {
        ids.push(String(item));
      }
      return ids;
    }
    return [];
  }

  private optionSelected(fieldId: string, optionId: string): boolean {
    return this.selectedOptionIds(fieldId).includes(optionId);
  }

  private selectChoices(field: CollectionFieldView): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [];
    if (field.required !== true) {
      choices.push({ key: '', label: t('None') });
    }
    const options: CollectionFieldOptionView[] = field.options !== undefined ? field.options : [];
    for (const option of options) {
      choices.push({ key: option.id, label: option.label });
    }
    return choices;
  }

  private selectValue(field: CollectionFieldView): string {
    const raw = this.draft.values[field.id];
    const id = raw === undefined || raw === null ? '' : String(raw);
    const options: CollectionFieldOptionView[] = field.options !== undefined ? field.options : [];
    for (const option of options) {
      if (option.id === id) {
        return option.label;
      }
    }
    return t('Select');
  }

  private setField(fieldId: string, value: Object): void {
    this.draft = updateRecordDraft(this.draft, fieldId, value);
  }

  private toggleOption(field: CollectionFieldView, optionId: string, checked: boolean): void {
    const current = this.selectedOptionIds(field.id);
    const next: string[] = [];
    for (const id of current) {
      if (id !== optionId) {
        next.push(id);
      }
    }
    if (checked) {
      next.push(optionId);
    }
    this.setField(field.id, next);
  }

  private pickDate(fieldId: string): void {
    const raw = this.draft.values[fieldId];
    const dayText = typeof raw === 'string' && raw.length === 10 ? `${raw}T12:00:00` : '';
    const selected = dayText && Number.isFinite(Date.parse(dayText)) ? new Date(dayText) : new Date();
    this.getUIContext().showDatePickerDialog({
      start: new Date(1900, 0, 1),
      end: new Date(2100, 11, 31),
      selected: selected,
      onDateAccept: (value: Date): void => {
        const month = String(value.getMonth() + 1).padStart(2, '0');
        const day = String(value.getDate()).padStart(2, '0');
        this.setField(fieldId, `${value.getFullYear()}-${month}-${day}`);
      },
    });
  }

  @Builder
  listMenu() {
    Menu() {
      ForEach(this.store.collections, (entry: CollectionView): void => {
        MenuItem({ content: entry.name })
          .selected(entry.id === this.store.activeCollectionId)
          .contentFontColor(appearance.tokens().foreground)
          .onClick((): void => {
            this.store.select(entry.id);
          })
      }, (entry: CollectionView): string => entry.id)
      MenuItem({ content: t('New list') })
        .contentFontColor(appearance.tokens().foreground)
        .onClick((): void => { this.store.save.reset(); this.showNewList = true; })
      if (this.currentCollection() !== null) {
        MenuItem({ content: this.currentCollection()!.pinned ? t('Unpin from sidebar') : t('Pin to sidebar') })
          .contentFontColor(appearance.tokens().foreground)
          .onClick((): void => { void this.togglePin(); })
        if (this.currentCollection()!.kind !== 'calendar') {
          MenuItem({ content: t('Delete list') })
            .contentFontColor(appearance.tokens().destructive)
            .onClick((): void => { this.confirmDeleteList(); })
        }
      }
    }
  }

  private inputType(field: CollectionFieldView): InputType {
    if (field.type === 'number') return InputType.NUMBER_DECIMAL;
    if (field.type === 'phone') return InputType.PhoneNumber;
    if (field.type === 'email') return InputType.Email;
    if (field.type === 'url') return InputType.URL;
    return InputType.Normal;
  }

  @Builder
  fieldEditor(field: CollectionFieldView) {
    if (field.type === 'boolean') {
      ModelToggleRow({
        label: field.name,
        value: this.boolValue(field.id),
        onChange: (value: boolean): void => { this.setField(field.id, value); },
      })
    } else if (field.type === 'select' && field.options !== undefined && field.options.length > 0) {
      ModelMenuRow({
        label: field.name,
        value: this.selectValue(field),
        choices: this.selectChoices(field),
        selected: this.fieldText(field.id),
        onSelect: (key: string): void => { this.setField(field.id, key); },
      })
    } else if (field.type === 'multi_select' && field.options !== undefined && field.options.length > 0) {
      Text(field.name)
        .fontSize(typeScale.secondary.fontSize)
        .fontColor(appearance.tokens().mutedForeground)
        .width('100%')
      ForEach(field.options, (option: CollectionFieldOptionView) => {
        ModelToggleRow({
          label: option.label,
          value: this.optionSelected(field.id, option.id),
          onChange: (value: boolean): void => { this.toggleOption(field, option.id, value); },
        })
      }, (option: CollectionFieldOptionView): string => option.id)
    } else if (field.type === 'date') {
      ModelSettingsRow({
        title: field.name,
        value: this.fieldText(field.id) || t('Set date'),
        onTap: (): void => { this.pickDate(field.id); },
      })
      if (!field.required && this.fieldText(field.id)) {
        ModelSettingsRow({ title: t('Clear {0}', { '0': field.name }), tinted: true,
          onTap: (): void => { this.setField(field.id, ''); } })
      }
    } else {
      Text(field.name).fontSize(typeScale.secondary.fontSize).fontColor(appearance.tokens().mutedForeground).width('100%')
      TextInput({ text: this.fieldText(field.id), placeholder: field.name })
        .type(this.inputType(field)).height(48).accessibilityText(field.name)
        .onChange((value: string): void => { this.setField(field.id, value); })
    }
  }

  @Builder
  editorSheet() {
    Scroll() {
      Column({ space: 12 }) {
        ModelPageHeader({ title: this.showNewList ? t('New list') : this.editingRecordId ? t('Edit record') : t('New record'),
          onBack: (): void => { if (!this.store.save.pending) this.closeSheet(); } })
        if (this.showNewList) {
          Field({ label: t('Name'), value: this.listName, maxLength: 120,
            onChange: (value: string): void => { this.listName = value; } })
          ModelToggleRow({ label: t('Include status field'), value: this.withStatus,
            onChange: (value: boolean): void => { this.withStatus = value; } })
          ActionButton({ label: t('Create'), busy: this.store.save.pending, disabled: !this.listName.trim(),
            onTap: (): void => { void this.createList(); } })
        } else if (this.editingOpen) {
          ForEach(this.editableFieldRows(), (field: CollectionFieldView) => {
            this.fieldEditor(field)
          })
          ActionButton({ label: t('Save'), busy: this.store.save.pending, disabled: !this.canSaveRecord(),
            onTap: (): void => { void this.saveRecord(); } })
          if (this.editingRecordId) {
            ActionButton({ label: t('Delete record'), kind: 'destructive', disabled: this.store.save.pending,
              onTap: (): void => { this.confirmDeleteRecord(); } })
          }
        }
        ErrorText({ message: this.store.save.error })
        ActionButton({ label: t('Cancel'), kind: 'secondary', disabled: this.store.save.pending,
          onTap: (): void => { this.closeSheet(); } })
      }.padding(20).enabled(!this.store.save.pending).width('100%')
    }.align(Alignment.Top)
  }

  @Builder
  askSheet() {
    AskBotSheet({ session: this.store.session, stack: this.stack })
  }

  @Builder
  recordMenu(row: CollectionRecordRowView) {
    Menu() {
      MenuItem({ content: t('Edit record') }).onClick((): void => { this.beginRecord(row.id); })
      MenuItem({ content: t('Ask a bot') }).onClick((): void => { this.openAsk(row); })
    }
  }

  @Builder
  recordList() {
    if (this.store.recordsLoading && !this.store.records.length) {
      LoadingProgress().width(44).height(44)
    } else if (!this.store.records.length && !this.store.recordError) {
      Text(t('No records yet')).fontColor(appearance.tokens().mutedForeground).padding(16)
      ActionButton({ label: t('New record'), onTap: (): void => { this.beginRecord(); } })
    } else {
      ForEach(this.recordRows(), (row: CollectionRecordRowView) => {
        Row() {
          ModelSettingsRow({ title: row.title, detail: row.secondary, chevron: true,
            onTap: (): void => { this.beginRecord(row.id); } }).layoutWeight(1)
          if (this.canAsk()) {
            Text('⋯').width(44).height(44).textAlign(TextAlign.Center).fontColor(appearance.tokens().foreground)
              .accessibilityText(t('More')).bindMenu(this.recordMenu(row))
          }
        }.width('100%')
      })
    }
    if (this.canAsk()) {
      ActionButton({ label: t('Ask a bot'), kind: 'secondary', onTap: (): void => { this.openAsk(); } })
    }
  }

  build() {
    NavDestination() {
      Column({ space: 12 }) {
        ModelPageHeader({ title: this.currentCollection()?.name ?? t('Lists'), actionLabel: t('New record'),
          actionEnabled: this.currentCollection() !== null && !this.store.save.pending,
          onBack: (): void => { if (!this.store.save.pending) this.stack.pop(); },
          onAction: (): void => { this.beginRecord(); } })
          .bindSheet(this.showNewList || this.editingOpen, this.editorSheet(), {
            height: this.showNewList ? SheetSize.MEDIUM : SheetSize.LARGE, showClose: false,
            onWillDismiss: (action: DismissSheetAction): void => {
              if (!this.store.save.pending) { this.closeSheet(); action.dismiss(); }
            } })
        if (this.store.collections.length) {
          ModelSettingsRow({ title: t('List options'), value: this.currentCollection()?.name ?? '',
            chevron: true, interactive: false }).enabled(!this.store.save.pending).bindMenu(this.listMenu)
        }
        if (this.store.error || this.store.recordError) {
          ErrorText({ message: this.store.error || this.store.recordError })
          ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.store.reload(); } })
        }
        if (!this.showNewList && !this.editingOpen && this.store.save.error) {
          ErrorText({ message: this.store.save.error })
        }
        if (this.store.session.botError) {
          ErrorText({ message: this.store.session.botError })
          ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.store.session.loadBots(); } })
        }
        if (this.store.loading && !this.store.collections.length) {
          LoadingProgress().width(44).height(44)
        } else if (!this.store.collections.length && !this.store.error) {
          Text(t('No lists yet')).fontSize(typeScale.body.fontSize).fontColor(appearance.tokens().mutedForeground).padding(24)
          ActionButton({ label: t('New list'), onTap: (): void => { this.store.save.reset(); this.showNewList = true; } })
        } else if (this.currentCollection()) {
          Scroll() {
            Column({ space: 10 }) {
              this.recordList()
            }.width('100%')
          }.layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
        }
      }
      .padding({ left: 20, right: 20, top: 12, bottom: 20 }).height('100%').width('100%')
      .bindSheet(this.store.session.choosing, this.askSheet(), { height: SheetSize.MEDIUM, showClose: false,
        onWillDismiss: (action: DismissSheetAction): void => { this.store.session.dismiss(); action.dismiss(); } })
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
