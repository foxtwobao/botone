// Native header name/value editor. Saved values arrive as names only and display a mask placeholder.
import { Field } from '../../../uikit/controls';
import { t } from '../../../i18n/i18n';
import type { ModelHeaderRow } from '../connection/header-rows';
import { savedHeaderPlaceholder } from '../connection/header-rows';
import { ModelSectionLabel, ModelSettingsRow } from './model-controls';

@ComponentV2
export struct HeaderRowsEditor {
  @Param rows: ModelHeaderRow[] = [];
  @Param savedNames: string[] = [];
  @Param endpointMatches: boolean = false;
  @Param disabled: boolean = false;
  @Event onChange: (rows: ModelHeaderRow[]) => void = (_rows: ModelHeaderRow[]): void => {};

  private update(index: number, name: string | null, value: string | null): void {
    const rows = this.rows.map((row: ModelHeaderRow, itemIndex: number): ModelHeaderRow => {
      if (itemIndex !== index) return { name: row.name, value: row.value };
      return { name: name ?? row.name, value: value ?? row.value };
    });
    this.onChange(rows);
  }

  build() {
    Column({ space: 12 }) {
      if (this.rows.length > 0) {
        ModelSectionLabel({ label: t('Headers') })
      }
      ForEach(this.rows, (row: ModelHeaderRow, index: number): void => {
        Column({ space: 8 }) {
          Field({ label: t('Header name'), placeholder: t('Header name'), value: row.name,
            disabled: this.disabled, maxLength: 256,
            onChange: (name: string): void => { this.update(index, name, null); } })
          Field({ label: t('Header value'),
            placeholder: savedHeaderPlaceholder(row, this.savedNames, this.endpointMatches)
              ? '••••••••' : t('Header value'),
            value: row.value, secure: true, disabled: this.disabled, maxLength: 1024,
            onChange: (value: string): void => { this.update(index, null, value); } })
          ModelSettingsRow({ title: t('Remove header'), destructive: true, disabled: this.disabled,
            onTap: (): void => {
              this.onChange(this.rows.filter((_entry: ModelHeaderRow, itemIndex: number): boolean =>
                itemIndex !== index));
            } })
        }
        .width('100%')
        .clip(true)
        .borderRadius(12)
      }, (_row: ModelHeaderRow, index: number): string => String(index))
      ModelSettingsRow({ title: t('Add header'), tinted: true,
        disabled: this.disabled || this.rows.length >= 8,
        onTap: (): void => {
          this.onChange([...this.rows, { name: '', value: '' }]);
        } })
    }
    .width('100%')
  }
}
