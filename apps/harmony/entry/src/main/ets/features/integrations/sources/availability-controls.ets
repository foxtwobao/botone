// Native Space and bot pickers for source creation and availability changes.
import { appearance } from '../../../uikit/theme';
import { t } from '../../../i18n/i18n';
import type { AvailabilityView, NamedChoiceView } from '../../../contract/decode-integrations';
import { ModelMenuRow, ModelSettingsRow } from '../../models/ui/model-controls';
import type { ModelMenuChoice } from '../../models/ui/model-controls';

@ComponentV2
export struct NamedMultiPicker {
  @Param label: string = '';
  @Param allLabel: string = '';
  @Param choices: NamedChoiceView[] = [];
  @Param selectedIds: string[] = [];
  @Param all: boolean = true;
  @Param requiredId: string = '';
  @Param disabled: boolean = false;
  @Event onAll: () => void = (): void => {};
  @Event onToggle: (id: string) => void = (_id: string): void => {};

  private summary(): string {
    if (this.all) return this.allLabel;
    const names = this.choices.filter((choice: NamedChoiceView): boolean => this.selectedIds.includes(choice.id))
      .map((choice: NamedChoiceView): string => choice.name);
    return names.length ? names.join(', ') : t('No bots');
  }

  @Builder
  menu() {
    Menu() {
      MenuItem({ content: this.allLabel })
        .selected(this.all)
        .selectIcon(true)
        .contentFontColor(appearance.tokens().foreground)
        .onClick((): void => { this.onAll(); })
      ForEach(this.choices, (choice: NamedChoiceView): void => {
        MenuItem({ content: choice.name })
          .selected(this.all || this.selectedIds.includes(choice.id))
          .selectIcon(true)
          .enabled(choice.id !== this.requiredId)
          .contentFontColor(appearance.tokens().foreground)
          .onClick((): void => { this.onToggle(choice.id); })
      }, (choice: NamedChoiceView): string => choice.id)
    }
  }

  build() {
    ModelSettingsRow({ title: this.label, value: this.summary(), chevron: true, disabled: this.disabled, interactive: false })
      .bindMenu(this.menu)
  }
}

@ComponentV2
export struct SpaceAvailabilityPicker {
  @Param availability: AvailabilityView = { allSpaces: true, spaceIds: [] };
  @Param spaces: NamedChoiceView[] = [];
  @Param disabled: boolean = false;
  @Event onSave: (allSpaces: boolean, spaceIds: string[]) => void =
    (_allSpaces: boolean, _spaceIds: string[]): void => {};

  private value(): string {
    if (this.availability.allSpaces) return t('All spaces');
    if (this.availability.spaceIds.length === 1) {
      return this.spaces.find((space: NamedChoiceView): boolean => space.id === this.availability.spaceIds[0])?.name
        ?? t('Unavailable Space');
    }
    const values: Record<string, string | number> = {};
    values['count'] = this.availability.spaceIds.length;
    return t('{count} spaces', values);
  }

  private choices(): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [{ key: 'all', label: t('All spaces') }];
    for (const space of this.spaces) choices.push({ key: space.id, label: space.name });
    return choices;
  }

  build() {
    if (this.spaces.length > 1 || !this.availability.allSpaces) {
      ModelMenuRow({
        label: t('Spaces'), value: this.value(), choices: this.choices(),
        selected: this.availability.allSpaces ? 'all' : this.availability.spaceIds[0] ?? '', disabled: this.disabled,
        onSelect: (key: string): void => {
          if (key === 'all') this.onSave(true, this.availability.spaceIds);
          else this.onSave(false, [key]);
        },
      })
    }
  }
}
