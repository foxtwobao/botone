// One ordered model-purpose list. The pure controller owns writes; this component renders its state.
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { t } from '../../../i18n/i18n';
import { modelConnectionsStore } from '../../../stores/model-connections-store';
import { modelsPageStore } from '../../../stores/models-page-store';
import type { ModelCatalogEntryView } from '../../../contract/decode';
import type { ModelCredentialView, ModelRoleChoice, ModelRoleView } from '../../../contract/decode-models';
import { openModelConnection, openModelPicker } from '../model-navigation';
import type { ModelPickerRequest, ModelPickerSelection } from '../model-navigation';
import type { ThreadRoute } from '../../chat/thread-route';
import type { ChatModelChoice } from '../chat/chat-model-rules';
import { canonicalPiProviderId, providerDisplayName } from '../model-providers';
import type { ProviderChoice } from '../model-providers';
import { sameCompatibleModelEndpoint } from '../connection/compatible-models';
import { catalogEntryFor, modelDefaultThinkingLevel, modelSettingsEditable,
  modelThinkingLevels } from '../settings/model-settings-form';
import { backupChoiceKey, canAddModelRoleChoice, canMoveModelRoleRow, connectedBackupOptions,
  MAX_MODEL_BACKUPS, modelRoleChoiceKey, modelRoleFallbackPatch, modelRoleListPatch,
  modelRolePrimaryPatch, modelRoleThinkingPatch, organizationChoiceId, organizationChoiceKey,
  modelRoleOrganizationState, sameModelRoleChoice, withConnectionName } from './model-role-rules';
import type { ConnectedBackupOption, ModelRolePatch } from './model-role-rules';
import { ModelSecondaryText, ModelSettingsRow } from '../ui/model-controls';
import { thinkingLevelLabel } from '../ui/model-controls';

interface NarrowedRolePicker {
  choice: ModelRoleChoice;
  credentials: ModelCredentialView[];
  catalog: ModelCatalogEntryView[];
  selected: boolean;
}

@ComponentV2
export struct ModelRoleSection {
  @Param stack: NavPathStack = new NavPathStack();
  @Param role: string = 'main';
  @Param title: string = '';
  @Param defaultLabel: string = '';
  @Param hideHeading: boolean = false;
  /** Account-only roles list just this managed connection, never custom providers or organizations. */
  @Param accountCredentialId: string = '';

  private managed(): boolean {
    return this.accountCredentialId.length > 0;
  }

  private managedCredentials(): ModelCredentialView[] {
    return modelConnectionsStore.credentials.filter((entry: ModelCredentialView): boolean =>
      entry.id === this.accountCredentialId);
  }

  private managedCatalog(): ModelCatalogEntryView[] {
    return this.catalog().filter((entry: ModelCatalogEntryView): boolean =>
      entry.provider === 'openai-compatible');
  }

  private controller() {
    return modelsPageStore.roleController(this.role);
  }

  private settings(): ModelRoleView | null {
    void modelsPageStore.roleRevision;
    return this.controller().snapshot().settings;
  }

  private rows(): ModelRoleChoice[] {
    const settings = this.settings();
    return settings?.primary !== null && settings?.primary !== undefined
      ? [settings.primary, ...settings.backups] : [...(settings?.backups ?? [])];
  }

  private organizationState() {
    return modelRoleOrganizationState(this.role, this.settings(),
      this.managed() ? null : modelsPageStore.selectedOrganizationId);
  }

  private hiddenPrimaryCount(): number {
    return this.organizationState().hiddenPrimaryCount;
  }

  private organizationName(): string {
    const id = this.organizationState().selectedId;
    return modelsPageStore.organization?.connections.find((entry): boolean => entry.id === id)?.label
      ?? t('Unavailable organization model');
  }

  private organizationError(): string {
    return this.role === 'main' ? modelsPageStore.organizationError : '';
  }

  private locked(): boolean {
    const state = this.controller().snapshot();
    return state.busy || state.stale || !state.settings || (!this.managed() && this.role === 'main'
      && (modelsPageStore.organizationSaving || (modelsPageStore.organization === null
        && !modelsPageStore.organizationError)));
  }

  private catalog(): ModelCatalogEntryView[] {
    void modelsPageStore.roleRevision;
    return this.controller().snapshot().catalog;
  }

  private entryFor(choice: ModelRoleChoice): ModelCatalogEntryView | undefined {
    return catalogEntryFor(this.catalog(), choice.provider, choice.modelId);
  }

  private connectionFor(choice: ModelRoleChoice): ModelCredentialView | null {
    if (this.managed() && choice.credentialId !== this.accountCredentialId) return null;
    if (choice.creditOfferingId) return null;
    if (choice.credentialId) {
      return modelConnectionsStore.credentials.find((entry: ModelCredentialView): boolean =>
        entry.id === choice.credentialId) ?? null;
    }
    const candidates = modelConnectionsStore.credentials.filter((entry: ModelCredentialView): boolean =>
      canonicalPiProviderId(entry.provider) === canonicalPiProviderId(choice.provider));
    return candidates.find((entry: ModelCredentialView): boolean => entry.modelId === choice.modelId)
      ?? candidates.find((entry: ModelCredentialView): boolean =>
        entry.enabledModelIds?.includes(choice.modelId) === true) ?? candidates[0] ?? null;
  }

  private options(): ConnectedBackupOption[] {
    return connectedBackupOptions(this.managed() ? this.managedCatalog() : this.catalog(),
      this.managed() ? this.managedCredentials() : modelConnectionsStore.credentials,
      this.role === 'computer', false);
  }

  private primaryOptions(): ConnectedBackupOption[] {
    return this.role === 'main' ? connectedBackupOptions(
      this.managed() ? this.managedCatalog() : this.catalog(),
      this.managed() ? this.managedCredentials() : modelConnectionsStore.credentials, false, true)
      : this.options();
  }

  private providers(): ProviderChoice[] {
    if (this.managed()) return [];
    return modelConnectionsStore.providers.filter((provider: ProviderChoice): boolean => {
      if (provider.baseUrl !== undefined) {
        return !modelConnectionsStore.credentials.some((credential: ModelCredentialView): boolean =>
          credential.provider === 'openai-compatible'
          && sameCompatibleModelEndpoint(credential.baseUrl ?? '', provider.baseUrl ?? ''));
      }
      return !modelConnectionsStore.credentials.some((credential: ModelCredentialView): boolean =>
        canonicalPiProviderId(credential.provider) === canonicalPiProviderId(provider.id));
    });
  }

  private modelLabel(choice: ModelRoleChoice): string {
    const entry = this.entryFor(choice);
    const credential = this.connectionFor(choice);
    if (choice.creditOfferingId) return entry?.offeringLabel ?? entry?.label ?? t('Included model');
    if (credential?.provider === 'openai-compatible') {
      const label = credential.modelLabels?.[choice.modelId];
      if (label) return label;
    }
    return entry !== undefined && !entry.placeholder ? entry.label
      : choice.provider === 'openai-compatible' ? t('Custom model') : t('Unavailable model');
  }

  private connectionName(choice: ModelRoleChoice): string {
    if (choice.creditOfferingId) return t('Included');
    const pool = this.primaryOptions();
    const wanted = choice.credentialId ? modelRoleChoiceKey(choice) : backupChoiceKey(choice);
    const option = pool.find((entry: ConnectedBackupOption): boolean =>
      (choice.credentialId ? modelRoleChoiceKey(entry) : backupChoiceKey(entry)) === wanted);
    if (choice.credentialId && option !== undefined) return option.connectionName;
    const credential = this.connectionFor(choice);
    if (credential !== null && choice.credentialId) return credential.label || credential.provider;
    return option?.providerName ?? this.entryFor(choice)?.providerName ?? choice.provider;
  }

  private isCliChoice(choice: ModelRoleChoice): boolean {
    return this.connectionFor(choice)?.authKind === 'cli' || this.entryFor(choice)?.auth === 'cli';
  }

  private thinkingLevels(choice: ModelRoleChoice, index: number = 0): string[] {
    if (this.managed()) {
      if (this.role !== 'main' || index !== 0 || this.settings()?.primary == null) return [];
      return ['', ...(this.entryFor(choice)?.thinkingLevels ?? [])
        .filter((level: string): boolean => level !== 'off')];
    }
    if (this.role !== 'main') return [];
    const onLevels = modelThinkingLevels(this.connectionFor(choice) ?? undefined,
      this.entryFor(choice), choice.modelId).filter((level: string): boolean => level !== 'off');
    const defaultLevel = modelDefaultThinkingLevel(this.connectionFor(choice) ?? undefined,
      choice.modelId, onLevels);
    return onLevels.length > 0 && defaultLevel === 'off' ? ['off', ...onLevels] : onLevels;
  }

  private effectiveThinking(choice: ModelRoleChoice): string {
    if (this.managed()) return choice.thinkingLevel ?? '';
    const levels = this.thinkingLevels(choice);
    return choice.thinkingLevel ?? modelDefaultThinkingLevel(this.connectionFor(choice) ?? undefined,
      choice.modelId, levels.filter((level: string): boolean => level !== 'off'));
  }

  private thinkingDetail(choice: ModelRoleChoice, index: number): string {
    if (this.thinkingLevels(choice, index).length === 0) return '';
    if (this.managed() && !choice.thinkingLevel) return '';
    return thinkingLevelLabel(this.effectiveThinking(choice));
  }

  private async save(update: (current: ModelRoleView) => ModelRolePatch): Promise<void> {
    let primaryChanged = false;
    await this.controller().save((current: ModelRoleView): ModelRolePatch => {
      const patch = update(current);
      primaryChanged = Object.keys(patch).includes('primary');
      return patch;
    });
    if (this.role === 'main' && primaryChanged) await modelsPageStore.load();
  }

  private setPrimary(choice: ModelRoleChoice | null): Promise<void> {
    return this.save((current: ModelRoleView): ModelRolePatch => modelRolePrimaryPatch(current, choice));
  }

  private commit(rows: ModelRoleChoice[]): Promise<void> {
    return this.save((current: ModelRoleView): ModelRolePatch => modelRoleListPatch(current, rows));
  }

  private slotChoice(slot: string): ModelRoleChoice | undefined {
    if (slot === 'primary' || slot === 'empty' || slot === 'add') return undefined;
    return this.rows().find((choice: ModelRoleChoice): boolean => modelRoleChoiceKey(choice) === slot);
  }

  private pickerRequest(slot: string, narrowed?: NarrowedRolePicker): ModelPickerRequest {
    const primarySlot = slot === 'primary' || slot === 'empty';
    const includeCli = this.role === 'main' && primarySlot;
    const all = narrowed !== undefined ? connectedBackupOptions(narrowed.catalog,
      narrowed.credentials, this.role === 'computer', includeCli)
      : includeCli ? this.primaryOptions() : this.options();
    const pool = all.filter((option: ConnectedBackupOption): boolean =>
      narrowed === undefined || option.credentialId === narrowed.choice.credentialId);
    const current = narrowed !== undefined ? (narrowed.selected ? narrowed.choice : undefined)
      : slot === 'primary' ? this.settings()?.primary ?? undefined : this.slotChoice(slot);
    const slotChoice = this.slotChoice(slot);
    const others = slotChoice !== undefined ? this.rows().filter((row: ModelRoleChoice): boolean =>
      !sameModelRoleChoice(row, slotChoice)) : this.rows();
    const deployment = this.settings()?.deploymentPrimary ?? null;
    const offerDefault = primarySlot && this.role !== 'main' && narrowed === undefined
      && deployment !== null;
    const offerOrganization = !this.managed() && this.role === 'main' && primarySlot
      && narrowed === undefined && modelsPageStore.organizationApplies;
    const currentKey = current !== undefined ? modelRoleChoiceKey(current) : undefined;
    const choices: ChatModelChoice[] = [];
    if (offerDefault) {
      const label = deployment !== null ? this.modelLabel(deployment) : this.defaultLabel;
      choices.push({ key: 'default', label: label, modelLabel: label,
        detail: this.settings()?.deploymentIncluded === true ? t('Included') : undefined });
    }
    for (const option of pool) {
      if (!primarySlot && !canAddModelRoleChoice(option, others)) continue;
      const connection = option.creditOfferingId ? t('Included') : option.connectionName;
      choices.push({
        key: modelRoleChoiceKey(option), label: withConnectionName(option.label, connection),
        modelLabel: option.label, providerLabel: connection, provider: option.provider,
        modelId: option.modelId, credentialId: option.credentialId,
      });
    }
    if (offerOrganization) {
      for (const entry of modelsPageStore.organization?.connections ?? []) {
        choices.push({
          key: organizationChoiceKey(entry.id), label: withConnectionName(entry.label, t('Organization')),
          title: entry.label, modelLabel: entry.label, providerLabel: t('Organization'),
          provider: entry.provider, modelId: entry.modelId,
        });
      }
    }
    const connectChoices = narrowed !== undefined ? [] : this.providers()
      .filter((provider: ProviderChoice): boolean => includeCli || (provider.auth !== 'cli'
        && !this.catalog().some((entry: ModelCatalogEntryView): boolean =>
          entry.provider === provider.id && entry.auth === 'cli')))
      .map((provider: ProviderChoice): ChatModelChoice => ({
        key: this.providerKey(provider), label: provider.name, modelLabel: provider.name,
        provider: provider.id, connect: true,
      }));
    const selectedOrganization = modelsPageStore.selectedOrganizationId;
    return {
      title: slot === 'add' ? t('Add fallback') : this.title,
      connectionNotice: narrowed !== undefined ? t('Provider connected. Choose a model.') : undefined,
      selectedKey: offerOrganization && selectedOrganization !== null
        ? organizationChoiceKey(selectedOrganization)
        : currentKey ?? (offerDefault ? 'default' : ''),
      choices: choices, connectChoices: connectChoices,
      onSelect: (choice: ChatModelChoice): ModelPickerSelection => {
        const organizationId = organizationChoiceId(choice.key);
        if (organizationId !== null) {
          void modelsPageStore.selectOrganization(organizationId);
          return { close: true };
        }
        if (choice.key === 'default') {
          void this.setPrimary(null);
          return { close: true };
        }
        const provider = this.providers().find((entry: ProviderChoice): boolean =>
          this.providerKey(entry) === choice.key);
        if (provider !== undefined) {
          const requestId = openModelConnection({
            provider: provider.id, baseUrl: provider.baseUrl, credentialId: null,
            makeDefault: this.role === 'main' && slot === 'empty' && selectedOrganization === null,
            scope: modelsPageStore.scope,
            spaceId: modelsPageStore.spaceId || undefined,
            onConnected: async (connected: ModelRoleChoice): Promise<string> => {
              await modelConnectionsStore.load();
              await this.controller().load();
              const state = this.controller().snapshot();
              const next = this.pickerRequest(slot, {
                choice: connected, credentials: modelConnectionsStore.credentials,
                catalog: state.catalog, selected: this.role === 'main' && slot === 'empty'
                  && selectedOrganization === null,
              });
              return next.choices.length > 0 ? openModelPicker(next) : '';
            },
          });
          return { close: true, connectionRequestId: requestId };
        }
        const option = pool.find((entry: ConnectedBackupOption): boolean =>
          modelRoleChoiceKey(entry) === choice.key);
        if (option === undefined) return { close: true };
        const picked: ModelRoleChoice = { provider: option.provider, modelId: option.modelId };
        if (option.credentialId !== undefined) picked.credentialId = option.credentialId;
        if (option.creditOfferingId !== undefined) picked.creditOfferingId = option.creditOfferingId;
        if (primarySlot) void this.setPrimary(picked);
        else void this.save((currentSettings: ModelRoleView): ModelRolePatch =>
          modelRoleFallbackPatch(currentSettings, slot === 'add' ? null : slotChoice ?? null, picked));
        return { close: true };
      },
    };
  }

  private providerKey(provider: ProviderChoice): string {
    return `connect:${provider.id}:${provider.baseUrl ?? ''}`;
  }

  private pick(slot: string): void {
    if (this.locked()) return;
    const requestId = openModelPicker(this.pickerRequest(slot));
    const route: ThreadRoute = { botId: '', groupId: '', title: '', requestId: requestId };
    this.stack.pushPathByName('modelPicker', route);
  }

  private openManage(choice: ModelRoleChoice): void {
    const credential = this.connectionFor(choice);
    if (credential === null) return;
    const requestId = openModelConnection({
      provider: credential.provider, credentialId: credential.id, makeDefault: false,
      scope: modelsPageStore.scope, spaceId: modelsPageStore.spaceId || undefined,
    });
    const route: ThreadRoute = { botId: '', groupId: '', title: '', requestId: requestId };
    this.stack.pushPathByName('modelConnection', route);
  }

  private openModelSettings(choice: ModelRoleChoice): void {
    const credential = this.connectionFor(choice);
    if (credential === null) return;
    const route: ThreadRoute = {
      botId: '', groupId: '', title: '', credentialId: credential.id, modelId: choice.modelId,
      spaceId: modelsPageStore.spaceId || undefined,
    };
    this.stack.pushPathByName('modelSettings', route);
  }

  private move(index: number, target: number): void {
    const rows = this.rows();
    if (!canMoveModelRoleRow(rows, index, target, this.hiddenPrimaryCount(),
      (choice: ModelRoleChoice): boolean => this.isCliChoice(choice))) return;
    const next = [...rows];
    next.splice(target, 0, ...next.splice(index, 1));
    void this.commit(next);
  }

  @Builder
  rowMenu(choice: ModelRoleChoice, index: number) {
    Menu() {
      ForEach(this.thinkingLevels(choice, index), (level: string): void => {
        MenuItem({ content: `${t('Thinking')}: ${this.managed() && !level ? t('Default') : thinkingLevelLabel(level)}` })
          .selected(this.effectiveThinking(choice) === level)
          .selectIcon(true)
          .onClick((): void => {
            void this.save((current: ModelRoleView): ModelRolePatch =>
              modelRoleThinkingPatch(current, choice,
                this.managed() ? (level || null) :
                  (level === modelDefaultThinkingLevel(this.connectionFor(choice) ?? undefined,
                    choice.modelId, this.thinkingLevels(choice)) ? null : level)));
          })
      }, (level: string): string => `thinking:${level}`)
      if (canMoveModelRoleRow(this.rows(), index, index - 1, this.hiddenPrimaryCount(),
        (row: ModelRoleChoice): boolean => this.isCliChoice(row))) {
        MenuItem({ content: t('Move up') }).onClick((): void => { this.move(index, index - 1); })
      }
      if (canMoveModelRoleRow(this.rows(), index, index + 1, this.hiddenPrimaryCount(),
        (row: ModelRoleChoice): boolean => this.isCliChoice(row))) {
        MenuItem({ content: t('Move down') }).onClick((): void => { this.move(index, index + 1); })
      }
      if (!this.managed() && this.connectionFor(choice) !== null && modelSettingsEditable(this.connectionFor(choice)!,
        this.entryFor(choice), choice.modelId)) {
        MenuItem({ content: t('Manage model') }).onClick((): void => { this.openModelSettings(choice); })
      }
      if (!this.managed() && this.connectionFor(choice) !== null) {
        MenuItem({ content: t('Manage provider') }).onClick((): void => { this.openManage(choice); })
      }
      MenuItem({ content: t('Remove') }).onClick((): void => {
        void this.commit(this.rows().filter((_row: ModelRoleChoice, itemIndex: number): boolean =>
          itemIndex !== index));
      })
    }
  }

  private optionsAccessibility(name: string): string {
    const values: Record<string, string | number> = {};
    values['name'] = name;
    return t('{name} options', values);
  }

  @Builder
  overflow(choice: ModelRoleChoice, index: number) {
    Text('⋯')
      .fontSize(24)
      .fontColor(appearance.tokens().mutedForeground)
      .width(44)
      .height(44)
      .textAlign(TextAlign.Center)
      .accessibilityText(this.optionsAccessibility(this.modelLabel(choice)))
      .bindMenu(this.rowMenu(choice, index))
  }

  @Builder
  organizationMenu() {
    Menu() {
      MenuItem({ content: t('Remove') }).onClick((): void => {
        void modelsPageStore.selectOrganization(null);
      })
    }
  }

  build() {
    Column({ space: 6 }) {
      if (!this.hideHeading) {
        Text(this.title)
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .width('100%').padding({ left: 4 })
      }
      Column() {
        if (this.organizationState().selectedId !== null) {
          Row() {
            ModelSettingsRow({
              title: this.organizationName(),
              detail: t('Organization'), number: this.rows().length > 1 ? 1 : 0,
              disabled: this.locked(), onTap: (): void => { this.pick('empty'); },
            }).layoutWeight(1)
            Text('⋯').fontSize(24).fontColor(appearance.tokens().mutedForeground)
              .width(44).height(44).textAlign(TextAlign.Center)
              .accessibilityText(this.optionsAccessibility(this.organizationName()))
              .bindMenu(this.organizationMenu())
          }.width('100%').backgroundColor(appearance.tokens().card)
        }
        if (this.organizationState().showEmptyPrimary) {
          ModelSettingsRow({
            title: this.settings()?.deploymentPrimary != null
              ? this.modelLabel(this.settings()!.deploymentPrimary!) : this.defaultLabel,
            detail: this.settings()?.deploymentIncluded === true ? t('Included') : '',
            number: this.rows().length > 1 ? 1 : 0, disabled: this.locked(),
            onTap: (): void => { this.pick('empty'); },
          })
        }
        ForEach(this.rows(), (choice: ModelRoleChoice, index: number): void => {
          if (index >= this.hiddenPrimaryCount()) {
            Row() {
              ModelSettingsRow({ title: this.modelLabel(choice),
                detail: this.managed()
                  ? (this.settings()?.primary != null && index === 0 && choice.thinkingLevel
                    ? thinkingLevelLabel(choice.thinkingLevel) : '')
                  : [this.connectionName(choice), this.thinkingDetail(choice, index)]
                    .filter((part: string): boolean => !!part).join(', '),
                number: this.rows().length > 1 ? index + 1 : 0,
                disabled: this.locked(),
                onTap: (): void => {
                  this.pick(this.settings()?.primary !== null && index === 0
                    ? 'primary' : modelRoleChoiceKey(choice));
                } }).layoutWeight(1)
              this.overflow(choice, index)
            }.width('100%').backgroundColor(appearance.tokens().card)
          }
        }, (choice: ModelRoleChoice): string => modelRoleChoiceKey(choice))
        if ((this.managed() || this.organizationState().showFallback)
          && this.settings() !== null && (this.settings()?.backups.length ?? 0) < MAX_MODEL_BACKUPS) {
          ModelSettingsRow({ title: t('Add fallback'), tinted: true, disabled: this.locked(),
            onTap: (): void => { this.pick('add'); } })
        }
      }
      .width('100%').clip(true).borderRadius(12)
      if (this.controller().snapshot().error || this.organizationError()) {
        ModelSecondaryText({ text: this.controller().snapshot().error
          || this.organizationError(), warning: true })
        ModelSettingsRow({ title: t('Retry'), disabled: this.controller().snapshot().busy,
          onTap: (): void => { void modelsPageStore.load(); } })
      }
    }
    .width('100%')
  }
}
