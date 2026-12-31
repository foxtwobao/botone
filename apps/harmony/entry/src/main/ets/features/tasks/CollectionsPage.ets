import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText, Field } from '../../uikit/controls';
import { ModelMenuChoice, ModelMenuRow, ModelPageHeader, ModelSettingsRow, ModelToggleRow } from '../models/ui/model-controls';
import { t } from '../../i18n/i18n';
import { collectionsStore, type CollectionView } from './collections-store';
import { collectionRecordTitle, formatFieldValue, type CollectionFieldOptionView, type CollectionFieldView, type CollectionRecordView } from './record-format-rules';
import {
  buildRecordSubmitValues, createRecordDraft, defaultCollectionFields, editableRecordFields,
  isRecordDraftValid, updateRecordDraft,
} from './record-draft-rules';
import type { RecordDraftView } from './record-draft-rules';
import type { ThreadRoute } from '../chat/thread-route';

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
  private shown: boolean = false;

  aboutToAppear(): void {
    this.shown = true;
    collectionsStore.start();
    void collectionsStore.loadLists().then((): void => {
      if (this.collectionId) {
        collectionsStore.activeCollectionId = this.collectionId;
        void collectionsStore.loadRecords();
      }
    });
  }

  aboutToDisappear(): void {
    this.shown = false;
    collectionsStore.stop();
  }

  private currentCollection(): CollectionView | null {
    return collectionsStore.activeCollection();
  }

  private collectionChoices(): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [];
    for (const entry of collectionsStore.collections) {
      choices.push({ key: entry.id, label: entry.name });
    }
    return choices;
  }

  private openAsk(collection: CollectionView): void {
    const route: ThreadRoute = {
      botId: '',
      groupId: '',
      title: '',
      share: { text: t('Add records to the "{0}" list: ', { '0': collection.name }), files: [] },
    };
    this.stack.pushPathByName('chat', route);
  }

  private beginRecord(recordId: string = ''): void {
    const collection = this.currentCollection();
    if (collection === null) {
      return;
    }
    const source = recordId
      ? collectionsStore.records.find((row) => row.id === recordId)?.values
      : null;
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
    this.showNewList = false;
    this.listName = '';
    await collectionsStore.save.run(input);
  }

  private async saveRecord(): Promise<void> {
    const collection = this.currentCollection();
    if (collection === null || !isRecordDraftValid(collection.fields, this.draft)) {
      return;
    }
    const input: Record<string, Object> = {};
    input['kind'] = 'saveRecord';
    input['collectionId'] = collection.id;
    input['values'] = buildRecordSubmitValues(collection.fields, this.draft, this.editingRecordId.length > 0);
    if (this.editingRecordId) {
      input['recordId'] = this.editingRecordId;
    }
    const ok = await collectionsStore.save.run(input);
    if (ok) {
      this.editingOpen = false;
      this.editingRecordId = '';
    }
  }

  private async togglePin(): Promise<void> {
    const collection = this.currentCollection();
    if (collection === null) {
      return;
    }
    const input: Record<string, Object> = {};
    input['kind'] = collection.pinned ? 'unpin' : 'pin';
    input['collectionId'] = collection.id;
    await collectionsStore.save.run(input);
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
    input['kind'] = 'archiveList';
    input['collectionId'] = id;
    collectionsStore.activeCollectionId = '';
    await collectionsStore.save.run(input);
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
    input['kind'] = 'archiveRecord';
    input['collectionId'] = collectionId;
    input['recordId'] = recordId;
    const ok = await collectionsStore.save.run(input);
    if (ok) {
      this.editingOpen = false;
      this.editingRecordId = '';
    }
  }

  private recordRows(): CollectionRecordRowView[] {
    const collection = this.currentCollection();
    const rows: CollectionRecordRowView[] = [];
    if (collection === null) {
      return rows;
    }
    const summaryField = collection.fields.find((field) => !field.primary && field.type !== 'relation');
    for (const record of collectionsStore.records) {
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
    const selected = dayText ? new Date(dayText) : new Date();
    this.getUIContext().showDatePickerDialog({
      start: new Date(2000, 0, 1),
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
      ForEach(collectionsStore.collections, (entry: CollectionView): void => {
        MenuItem({ content: entry.name })
          .selected(entry.id === collectionsStore.activeCollectionId)
          .contentFontColor(appearance.tokens().foreground)
          .onClick((): void => {
            collectionsStore.activeCollectionId = entry.id;
            void collectionsStore.loadRecords();
          })
      }, (entry: CollectionView): string => entry.id)
      MenuItem({ content: t('New list') })
        .contentFontColor(appearance.tokens().foreground)
        .onClick((): void => { this.showNewList = true; })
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
    } else {
      Field({
        label: field.name,
        value: this.fieldText(field.id),
        onChange: (value: string): void => { this.setField(field.id, value); },
      })
    }
  }

  build() {
    NavDestination() {
      Column({ space: 12 }) {
        ModelPageHeader({
          title: this.currentCollection()?.name ?? t('Lists'),
          actionLabel: t('New record'),
          actionEnabled: this.currentCollection() !== null,
          onBack: (): void => { if (!collectionsStore.save.pending) this.stack.pop(); },
          onAction: (): void => { this.beginRecord(''); },
        })
        if (collectionsStore.collections.length > 0) {
          ModelSettingsRow({
            title: t('List options'),
            value: this.currentCollection()?.name ?? '',
            chevron: true,
            interactive: false,
          })
            .clip(true)
            .borderRadius(12)
            .bindMenu(this.listMenu)
        }
        if (collectionsStore.loading && collectionsStore.collections.length === 0) {
          LoadingProgress().width(28).height(28).color(appearance.tokens().foreground)
        } else if (collectionsStore.error && collectionsStore.collections.length === 0) {
          ErrorText({ message: collectionsStore.error })
          ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void collectionsStore.reload(); } })
        } else if (collectionsStore.collections.length === 0) {
          Text(t('No lists yet'))
            .fontSize(typeScale.body.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .padding(24)
          ActionButton({ label: t('New list'), onTap: (): void => { this.showNewList = true; } })
        } else {
          Scroll() {
            Column({ space: 10 }) {
              ForEach(this.recordRows(), (row: CollectionRecordRowView) => {
                ModelSettingsRow({
                  title: row.title,
                  detail: row.secondary,
                  chevron: true,
                  onTap: (): void => { this.beginRecord(row.id); },
                })
              }, (row: CollectionRecordRowView): string => row.id)
              if (collectionsStore.records.length === 0 && !collectionsStore.recordsLoading) {
                Text(t('No records yet'))
                  .fontColor(appearance.tokens().mutedForeground)
                  .padding(16)
                ActionButton({ label: t('New record'), onTap: (): void => { this.beginRecord(''); } })
              }
              if (this.currentCollection() !== null) {
                ActionButton({
                  label: t('Ask a bot'),
                  kind: 'secondary',
                  onTap: (): void => {
                    const collection = this.currentCollection();
                    if (collection !== null) {
                      this.openAsk(collection);
                    }
                  },
                })
              }
            }
            .width('100%')
          }
          .layoutWeight(1)
          .scrollBar(BarState.Off)
        }
        if (this.showNewList) {
          Column({ space: 8 }) {
            Field({ label: t('Name'), value: this.listName, onChange: (value: string): void => { this.listName = value; } })
            ModelToggleRow({ label: t('Include status field'), value: this.withStatus,
              onChange: (value: boolean): void => { this.withStatus = value; } })
            ActionButton({ label: t('Create'), busy: collectionsStore.save.pending,
              onTap: (): void => { void this.createList(); } })
            ActionButton({ label: t('Cancel'), kind: 'secondary',
              onTap: (): void => { this.showNewList = false; } })
          }
          .padding(12)
          .backgroundColor(appearance.tokens().card)
          .borderRadius(12)
        }
        if (this.editingOpen) {
          Scroll() {
            Column({ space: 8 }) {
              ForEach(this.editableFieldRows(), (field: CollectionFieldView) => {
                this.fieldEditor(field)
              }, (field: CollectionFieldView): string => field.id)
              ActionButton({ label: t('Save'), busy: collectionsStore.save.pending,
                onTap: (): void => { void this.saveRecord(); } })
              if (this.editingRecordId) {
                ActionButton({ label: t('Delete record'), kind: 'destructive',
                  disabled: collectionsStore.save.pending,
                  onTap: (): void => { this.confirmDeleteRecord(); } })
              }
              ActionButton({ label: t('Cancel'), kind: 'secondary',
                onTap: (): void => { this.editingOpen = false; this.editingRecordId = ''; } })
            }
            .padding(12)
            .backgroundColor(appearance.tokens().card)
            .borderRadius(12)
          }
          .constraintSize({ maxHeight: '55%' })
        }
      }
      .padding({ left: 20, right: 20, top: 12, bottom: 20 })
      .backgroundColor(appearance.tokens().background)
      .height('100%')
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
