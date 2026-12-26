// Add custom source form: remote MCP, OpenAPI JSON URL or GraphQL endpoint, presets and scope.
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { ActionButton, ErrorText, Field } from '../../../uikit/controls';
import { t } from '../../../i18n/i18n';
import { app } from '../../../app/app-state';
import type { McpSourcePresetView, NamedChoiceView } from '../../../contract/decode-integrations';
import type { SourceFormState } from './source-form-rules';
import { sourceFormIds, sourceFormText, sourceFormValid } from './source-form-rules';
import { ModelMenuRow, ModelPageHeader, ModelSectionLabel } from '../../models/ui/model-controls';
import type { ModelMenuChoice } from '../../models/ui/model-controls';
import { ConnectorIcon } from '../catalog/integration-controls';
import { NamedMultiPicker } from './availability-controls';

@ComponentV2
export struct SourceForm {
  @Param form: SourceFormState = {
    kind: 'mcp', preset: null, name: '', url: '', credential: '', auth: 'none', authHeader: 'x-api-key',
    owner: 'me', spaceIds: null, botIds: null,
  };
  @Param spaces: NamedChoiceView[] = [];
  @Param bots: NamedChoiceView[] = [];
  @Param currentSpaceId: string = '';
  @Param organizationName: string = '';
  @Param busy: boolean = false;
  @Param error: string = '';
  @Event onChange: (form: SourceFormState) => void = (_form: SourceFormState): void => {};
  @Event onAdd: () => void = (): void => {};
  @Event onBack: () => void = (): void => {};

  private title(): string {
    if (this.form.preset !== null) return t('Connect {name}', this.presetValues());
    if (this.form.kind === 'graphql') return t('GraphQL endpoint');
    if (this.form.kind === 'api') return t('OpenAPI JSON');
    return t('Remote MCP server');
  }

  private authChoices(): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [
      { key: 'none', label: t('No auth') }, { key: 'bearer', label: t('Bearer') },
      { key: 'header', label: t('API key') },
    ];
    if (this.form.kind === 'mcp') choices.push({ key: 'oauth', label: t('OAuth') });
    return choices;
  }

  private presetValues(): Record<string, string | number> {
    const values: Record<string, string | number> = {};
    values['name'] = this.form.preset?.name ?? '';
    return values;
  }

  private organizationValues(): Record<string, string | number> {
    const values: Record<string, string | number> = {};
    values['name'] = this.organizationName;
    return values;
  }

  private ownerChoices(): ModelMenuChoice[] {
    return [{ key: 'me', label: t('Just me') },
      { key: 'organization', label: t('Everyone in {name} Organization', this.organizationValues()) }];
  }

  private authLabel(): string {
    return this.authChoices().find((choice: ModelMenuChoice): boolean => choice.key === this.form.auth)?.label ?? t('No auth');
  }

  private patchName(name: string): void {
    this.onChange(sourceFormText(this.form, 'name', name));
  }

  private patchUrl(url: string): void {
    this.onChange(sourceFormText(this.form, 'url', url));
  }

  private activeBots(): NamedChoiceView[] {
    return this.bots.filter((bot: NamedChoiceView): boolean => !bot.archived);
  }

  build() {
    Column({ space: 14 }) {
      ModelPageHeader({ title: this.title(), onBack: this.onBack })
      if (this.form.preset !== null) {
        Row({ space: 12 }) {
          ConnectorIcon({ logo: this.form.preset.logo, name: this.form.preset.name })
          Column({ space: 3 }) {
            Text(this.form.preset.name)
              .fontSize(typeScale.body.fontSize)
              .fontColor(appearance.tokens().foreground)
            if (this.form.preset.description) {
              Text(this.form.preset.description)
                .fontSize(typeScale.secondary.fontSize)
                .fontColor(appearance.tokens().mutedForeground)
            }
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
      }
      if (!this.form.preset?.featured) {
        Field({ label: t('Display name'), value: this.form.name, maxLength: 120, disabled: this.busy,
          onChange: (name: string): void => { this.patchName(name); } })
      }
      if (!this.form.preset?.url) {
        Field({
          label: this.form.kind === 'api' ? t('OpenAPI JSON URL') : t('Server URL'), value: this.form.url,
          placeholder: this.form.preset?.urlPlaceholder || (this.form.kind === 'graphql'
            ? 'https://example.com/graphql' : this.form.kind === 'api'
              ? 'https://example.com/openapi.json' : 'https://example.com/mcp'),
          maxLength: 2048, disabled: this.busy,
          onChange: (url: string): void => { this.patchUrl(url); },
        })
        if (this.form.preset?.connectHint) {
          Text(this.form.preset.connectHint)
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .width('100%')
        }
      }
      if (this.organizationName && this.form.kind === 'mcp') {
        ModelMenuRow({
          label: t('Available to'), value: this.form.owner === 'organization'
            ? t('Everyone in {name} Organization', this.organizationValues()) : t('Just me'),
          choices: this.ownerChoices(), selected: this.form.owner, disabled: this.busy,
          onSelect: (owner: string): void => { this.onChange(sourceFormText(this.form, 'owner', owner)); },
        })
      }
      if (this.form.preset === null) {
        ModelMenuRow({
          label: t('Authentication'), value: this.authLabel(), choices: this.authChoices(), selected: this.form.auth,
          disabled: this.busy, onSelect: (auth: string): void => { this.onChange(sourceFormText(this.form, 'auth', auth)); },
        })
      }
      if (this.form.auth === 'header') {
        Field({ label: t('API key header name'), value: this.form.authHeader, placeholder: 'x-api-key',
          disabled: this.busy, onChange: (header: string): void => { this.onChange(sourceFormText(this.form, 'authHeader', header)); } })
      }
      if (this.form.auth === 'bearer' || this.form.auth === 'header') {
        Field({
          label: this.form.auth === 'header' ? t('API key') : t('Bearer token'),
          placeholder: this.form.preset?.credentialHelpUrl ? t('Personal access token')
            : this.form.auth === 'header' ? t('API key') : t('Bearer token'),
          value: this.form.credential, secure: true, maxLength: 16384, disabled: this.busy,
          onChange: (credential: string): void => { this.onChange(sourceFormText(this.form, 'credential', credential)); },
        })
      }
      if (this.form.preset?.credentialHelpUrl) {
        ActionButton({ label: t('Create a personal access token'), kind: 'secondary', onTap: (): void => {
          void app.openExternal(this.form.preset!.credentialHelpUrl);
        } })
      }
      if (this.form.kind === 'mcp' && this.form.preset === null && this.form.owner === 'me') {
        ModelSectionLabel({ label: t('Availability') })
        if (this.spaces.length > 1 && this.currentSpaceId) {
          NamedMultiPicker({
            label: t('Spaces'), allLabel: t('All spaces'), choices: this.spaces,
            all: this.form.spaceIds === null, selectedIds: this.form.spaceIds ?? [], requiredId: this.currentSpaceId,
            disabled: this.busy,
            onAll: (): void => {
              this.onChange(sourceFormIds(this.form, 'spaces', this.form.spaceIds === null ? [this.currentSpaceId] : null));
            },
            onToggle: (id: string): void => {
              const selected = this.form.spaceIds ?? this.spaces.map((space: NamedChoiceView): string => space.id);
              const next = selected.includes(id)
                ? selected.filter((other: string): boolean => other !== id) : [...selected, id];
              this.onChange(sourceFormIds(this.form, 'spaces', next));
            },
          })
        }
        if (this.activeBots().length) {
          NamedMultiPicker({
            label: t('Bots'), allLabel: t('All bots'), choices: this.activeBots(),
            all: this.form.botIds === null, selectedIds: this.form.botIds ?? [], disabled: this.busy,
            onAll: (): void => { this.onChange(sourceFormIds(this.form, 'bots', this.form.botIds === null ? [] : null)); },
            onToggle: (id: string): void => {
              const selected = this.form.botIds ?? this.activeBots().map((bot: NamedChoiceView): string => bot.id);
              const next = selected.includes(id)
                ? selected.filter((other: string): boolean => other !== id) : [...selected, id];
              this.onChange(sourceFormIds(this.form, 'bots', next));
            },
          })
        }
      }
      if (this.error) ErrorText({ message: this.error })
      ActionButton({
        label: this.form.preset?.featured && this.form.auth === 'oauth' ? t('Save and sign in') : t('Verify and add'),
        kind: 'primary', busy: this.busy, disabled: !sourceFormValid(this.form), onTap: this.onAdd,
      })
      ActionButton({ label: t('Cancel'), kind: 'secondary', disabled: this.busy, onTap: this.onBack })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
