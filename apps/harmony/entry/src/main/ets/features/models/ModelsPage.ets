// Models settings: first connection, ordered roles, organization choices, providers, media and bots.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText, Field } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { app } from '../../app/app-state';
import { modelConnectionsStore } from '../../stores/model-connections-store';
import { modelsPageStore } from '../../stores/models-page-store';
import type { ModelCatalogEntryView } from '../../contract/decode';
import type { MediaModelOption, MediaModelRoleView, ModelCredentialView } from '../../contract/decode-models';
import { canonicalPiProviderId, isDefaultConnection, MAIN_MODEL_PROVIDER_OPTIONS,
  providerDisplayName } from './model-providers';
import type { ModelDefaults, ProviderChoice } from './model-providers';
import { openModelConnection, openModelPicker } from './model-navigation';
import type { ThreadRoute } from '../chat/thread-route';
import type { ChatModelChoice } from './chat/chat-model-rules';
import { withConnectionName } from './roles/model-role-rules';
import { modelDisconnectWarning } from './connection/model-disconnect-warning';
import { ModelRoleSection } from './roles/ModelRoleSection';
import { ModelPageHeader, ModelSecondaryText, ModelSettingsRow } from './ui/model-controls';

@ComponentV2
export struct ModelsPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param spaceId: string = '';
  @Local renameOpen: boolean = false;
  @Local renameId: string = '';
  @Local renameLabel: string = '';
  private opened: boolean = false;
  private openedSpace: string = '';

  aboutToAppear(): void {
    if (!this.opened || this.openedSpace !== this.spaceId) {
      modelConnectionsStore.reset(this.spaceId);
      modelsPageStore.configure(this.spaceId);
      this.opened = true;
      this.openedSpace = this.spaceId;
    }
    void modelsPageStore.load();
  }

  private defaults(): ModelDefaults | null {
    const me = modelsPageStore.me ?? app.me;
    return me === null ? null : { defaultProvider: me.defaultProvider, defaultModel: me.defaultModel };
  }

  private popularOptions(): ProviderChoice[] {
    const options: ProviderChoice[] = [];
    for (const option of MAIN_MODEL_PROVIDER_OPTIONS) {
      const entry = modelConnectionsStore.catalog.find((item: ModelCatalogEntryView): boolean =>
        item.provider === option.id && item.auth !== 'cli');
      if (entry === undefined) continue;
      const choice: ProviderChoice = { id: option.id, name: option.name };
      if (option.auth !== undefined) choice.auth = option.auth;
      if (option.auth === 'sign-in') choice.name = providerDisplayName(entry, 'sign-in');
      else if (option.auth !== 'key' && option.id !== 'openai') choice.name = providerDisplayName(entry);
      options.push(choice);
    }
    return options;
  }

  private openConnection(provider: ProviderChoice, makeDefault: boolean, auth?: string): void {
    const requestId = openModelConnection({
      provider: provider.id, baseUrl: provider.baseUrl, credentialId: null,
      makeDefault: makeDefault, scope: modelsPageStore.scope,
      spaceId: modelsPageStore.spaceId || undefined, auth: auth,
    });
    const route: ThreadRoute = { botId: '', groupId: '', title: '', requestId: requestId };
    this.stack.pushPathByName('modelConnection', route);
  }

  private providerPicker(makeDefault: boolean): void {
    const providers = modelConnectionsStore.providers;
    const requestId = openModelPicker({
      title: makeDefault ? t('More providers') : t('Add provider'), selectedKey: '',
      choices: providers.map((provider: ProviderChoice): ChatModelChoice => ({
        key: this.providerKey(provider), label: provider.name, modelLabel: provider.name,
        provider: provider.id, connect: true,
      })),
      onSelect: (choice: ChatModelChoice) => {
        const provider = providers.find((entry: ProviderChoice): boolean =>
          this.providerKey(entry) === choice.key);
        if (provider === undefined) return { close: true };
        const requestId = openModelConnection({
          provider: provider.id, baseUrl: provider.baseUrl, credentialId: null,
          makeDefault: makeDefault, scope: modelsPageStore.scope,
          spaceId: modelsPageStore.spaceId || undefined,
        });
        return { close: true, connectionRequestId: requestId };
      },
    });
    const route: ThreadRoute = { botId: '', groupId: '', title: '', requestId: requestId };
    this.stack.pushPathByName('modelPicker', route);
  }

  private providerKey(provider: ProviderChoice): string {
    return `connect:${provider.id}:${provider.baseUrl ?? ''}`;
  }

  private manage(credential: ModelCredentialView): void {
    const requestId = openModelConnection({
      provider: credential.provider, credentialId: credential.id, makeDefault: false,
      scope: modelsPageStore.scope, spaceId: modelsPageStore.spaceId || undefined,
    });
    const route: ThreadRoute = { botId: '', groupId: '', title: '', requestId: requestId };
    this.stack.pushPathByName('modelConnection', route);
  }

  private connectionTitle(credential: ModelCredentialView): string {
    const entry = modelConnectionsStore.catalog.find((item: ModelCatalogEntryView): boolean =>
      canonicalPiProviderId(item.provider) === canonicalPiProviderId(credential.provider));
    const provider = entry !== undefined ? providerDisplayName(entry, credential.authKind)
      : credential.provider;
    const label = credential.label.trim();
    const siblings = modelConnectionsStore.credentials.filter((item: ModelCredentialView): boolean =>
      canonicalPiProviderId(item.provider) === canonicalPiProviderId(credential.provider));
    if (!label || (credential.authKind === 'oauth' && label.includes('@') && siblings.length <= 1)
      || label.toLowerCase() === provider.toLowerCase()) return provider;
    return label.toLowerCase().startsWith(provider.toLowerCase()) ? label : `${provider} (${label})`;
  }

  private endsInDays(days: number): string {
    const values: Record<string, string | number> = {};
    values['days'] = days;
    return t('Ends in {days} days', values);
  }

  private disconnectTitle(name: string): string {
    const values: Record<string, string | number> = {};
    values['name'] = name;
    return t('Disconnect {name}?', values);
  }

  private optionsAccessibility(name: string): string {
    const values: Record<string, string | number> = {};
    values['name'] = name;
    return t('{name} options', values);
  }

  private switchBotsTitle(count: number): string {
    const values: Record<string, string | number> = {};
    values['count'] = count;
    return t('{count, plural, one {Switch # bot to the space default?} other {Switch # bots to the space default?}}',
      values);
  }

  private pinnedBotsText(): string {
    const values: Record<string, string | number> = {};
    values['count'] = modelsPageStore.pinnedBots.length;
    values['names'] = modelsPageStore.pinnedBots.map((bot): string => bot.name).join(', ');
    return t('{count, plural, one {# bot has its own model: {names}} other {# bots have their own model: {names}}}',
      values);
  }

  private movedBotsText(): string {
    const values: Record<string, string | number> = {};
    values['moved'] = modelsPageStore.movedBots;
    return t('{moved, plural, one {# bot now uses the space default.} other {# bots now use the space default.}}',
      values);
  }

  private failedBotsText(): string {
    const values: Record<string, string | number> = {};
    values['failedNames'] = modelsPageStore.failedBots.map((bot): string => bot.name).join(', ');
    return t('Could not switch {failedNames}. Try again.', values);
  }

  private expiryDetail(credential: ModelCredentialView): string {
    if (credential.reconnectRequired === true) return t('Sign in again');
    if (credential.signInExpiresAt === undefined) return '';
    const days = this.daysUntilExpiry(credential.signInExpiresAt);
    if (days <= 0) return t('Ends today');
    if (days === 1) return t('Ends tomorrow');
    return this.endsInDays(days);
  }

  private daysUntilExpiry(expiresAt: string): number {
    const target = Date.parse(expiresAt);
    if (!Number.isFinite(target) || target <= Date.now()) return 0;
    return Math.floor((target - Date.now()) / (24 * 60 * 60 * 1000));
  }

  private beginRename(credential: ModelCredentialView): void {
    this.renameId = credential.id;
    this.renameLabel = credential.label;
    this.renameOpen = true;
  }

  private async confirmDisconnect(credential: ModelCredentialView): Promise<void> {
    const preview = await modelsPageStore.disconnectPreview(credential.provider, credential.id);
    const name = this.connectionTitle(credential);
    const warning = modelDisconnectWarning(preview);
    const removes = t('This removes the connection from every space.');
    const buttons: AlertDialogButtonOptions[] = [
      { value: t('Cancel'), action: (): void => {} },
      { value: t('Disconnect'), fontColor: appearance.tokens().destructive,
        action: (): void => { void modelsPageStore.disconnectCredential(credential.provider, credential.id); } },
    ];
    this.getUIContext().showAlertDialog({
      title: this.disconnectTitle(name),
      message: [removes, warning].filter((part: string): boolean => !!part).join('\n\n'),
      autoCancel: true,
      alignment: DialogAlignment.Center,
      buttons: buttons,
    });
  }

  @Builder
  providerMenu(credential: ModelCredentialView) {
    Menu() {
      MenuItem({ content: t('Rename') }).onClick((): void => { this.beginRename(credential); })
      if (credential.authKind !== 'oauth') {
        MenuItem({ content: t('Replace API key') }).onClick((): void => { this.manage(credential); })
      } else if (credential.reconnectRequired === true || credential.signInExpiresAt !== undefined) {
        MenuItem({ content: t('Sign in again') }).onClick((): void => { this.manage(credential); })
      }
      MenuItem({ content: t('Disconnect') })
        .onClick((): void => { void this.confirmDisconnect(credential); })
    }
  }

  @Builder
  renameSheet() {
    Column({ space: 16 }) {
      Text(t('Rename')).fontSize(typeScale.title.fontSize).fontColor(appearance.tokens().foreground)
      Field({ label: t('Name'), value: this.renameLabel, maxLength: 80,
        onChange: (value: string): void => { this.renameLabel = value; } })
      ActionButton({ label: t('Save'), busy: modelsPageStore.connectionPending,
        disabled: !this.renameLabel.trim(),
        onTap: (): void => {
          void modelsPageStore.renameCredential(this.renameId, this.renameLabel.trim())
            .then((saved: boolean): void => { if (saved) this.renameOpen = false; });
        } })
    }
    .width('100%').padding(20).backgroundColor(appearance.tokens().background)
  }

  private mediaChoiceKey(choice: MediaModelOption): string {
    return JSON.stringify([choice.credentialId, choice.modelId]);
  }

  private openMediaPicker(role: string, title: string, view: MediaModelRoleView): void {
    const requestId = openModelPicker({
      title: title,
      selectedKey: view.selected === null ? '' : JSON.stringify([view.selected.credentialId,
        view.selected.modelId]),
      choices: view.options.map((option: MediaModelOption): ChatModelChoice => ({
        key: this.mediaChoiceKey(option),
        label: withConnectionName(option.label, option.connectionLabel), modelLabel: option.label,
        providerLabel: option.connectionLabel, provider: option.provider, modelId: option.modelId,
        credentialId: option.credentialId,
      })),
      onSelect: (choice: ChatModelChoice) => {
        const option = view.options.find((entry: MediaModelOption): boolean =>
          this.mediaChoiceKey(entry) === choice.key);
        if (option !== undefined) void modelsPageStore.setMedia(role, option);
        return { close: true };
      },
    });
    const route: ThreadRoute = { botId: '', groupId: '', title: '', requestId: requestId };
    this.stack.pushPathByName('modelPicker', route);
  }

  @Builder
  mediaRole(role: string, title: string, view: MediaModelRoleView) {
    if (view.options.length > 0) {
      Column({ space: 6 }) {
        Text(title).fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground).width('100%').padding({ left: 4 })
        Column() {
          ModelSettingsRow({
            title: view.selected === null ? (view.usesMainModel === true ? t('Same as main model') : t('None'))
              : view.options.find((option: MediaModelOption): boolean =>
                option.credentialId === view.selected?.credentialId
                && option.modelId === view.selected?.modelId)?.label ?? t('Model'),
            detail: view.selected === null ? '' : view.options.find((option: MediaModelOption): boolean =>
              option.credentialId === view.selected?.credentialId
              && option.modelId === view.selected?.modelId)?.connectionLabel ?? '',
            disabled: modelsPageStore.mediaPending !== '',
            onTap: (): void => { this.openMediaPicker(role, title, view); },
          })
          if (view.selected !== null) {
            ModelSettingsRow({ title: t('Remove'), destructive: true,
              disabled: modelsPageStore.mediaPending !== '',
              onTap: (): void => { void modelsPageStore.setMedia(role, null); } })
          }
        }.width('100%').clip(true).borderRadius(12)
      }.width('100%')
    }
  }

  private switchBotsConfirmation(): void {
    const count = modelsPageStore.pinnedBots.length;
    const buttons: AlertDialogButtonOptions[] = [
      { value: t('Cancel'), action: (): void => {} },
      { value: t('Switch'), action: (): void => { void modelsPageStore.switchBotsToDefault(); } },
    ];
    this.getUIContext().showAlertDialog({
      title: this.switchBotsTitle(count),
      message: t('Their own model is cleared. You can pick one again in each bot.'),
      autoCancel: true,
      buttons: buttons,
    });
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 20 }) {
          ModelPageHeader({ title: t('Models'), onBack: (): void => { this.stack.pop(); } })
          if (modelsPageStore.loading && !modelsPageStore.loaded) {
            Row() { LoadingProgress().width(28).height(28).color(appearance.tokens().foreground) }
              .width('100%').justifyContent(FlexAlign.Center).padding(30)
          }
          ErrorText({ message: modelsPageStore.error || modelsPageStore.connectionError
            || modelsPageStore.mediaError })
          if (modelsPageStore.error) {
            ActionButton({ label: t('Retry'), kind: 'secondary',
              onTap: (): void => { void modelsPageStore.load(); } })
          }
          if (modelsPageStore.loaded && modelsPageStore.me !== null) {
            if (modelsPageStore.firstConnection && modelsPageStore.me?.classicModelPicker !== true
              && !modelsPageStore.hasOrganizationModels && this.popularOptions().length > 0) {
              Column({ space: 6 }) {
                Text(t('Connect a model')).fontSize(typeScale.secondary.fontSize)
                  .fontColor(appearance.tokens().mutedForeground).width('100%').padding({ left: 4 })
                Column() {
                  ForEach(this.popularOptions(), (provider: ProviderChoice): void => {
                    ModelSettingsRow({ title: provider.name, chevron: true,
                      onTap: (): void => { this.openConnection(provider, true, provider.auth); } })
                  }, (provider: ProviderChoice): string => `${provider.id}:${provider.auth ?? ''}`)
                }.width('100%').clip(true).borderRadius(12)
              }
              ModelSettingsRow({ title: t('More providers'), chevron: true,
                onTap: (): void => { this.providerPicker(true); } }).clip(true).borderRadius(12)
            } else {
              ModelRoleSection({ stack: this.stack, role: 'main',
                title: modelsPageStore.firstConnection ? t('Connect a model') : t('Main model'),
                defaultLabel: modelsPageStore.firstConnection ? t('Connect a model') : t('Choose a model'),
                hideHeading: modelsPageStore.firstConnection })
            }
            if (modelsPageStore.me?.needsModel !== true
              && (modelsPageStore.pinnedBots.length > 0 || modelsPageStore.movedBots > 0)) {
              Column({ space: 6 }) {
                Text(t('Bot models')).fontSize(typeScale.secondary.fontSize)
                  .fontColor(appearance.tokens().mutedForeground).width('100%').padding({ left: 4 })
                if (modelsPageStore.pinnedBots.length > 0) {
                  if (modelsPageStore.failedBots.length > 0) {
                    ModelSecondaryText({ text: this.failedBotsText(), warning: true })
                    ModelSettingsRow({ title: modelsPageStore.switchingBots ? t('Switching…') : t('Retry'),
                      tinted: true, disabled: modelsPageStore.switchingBots,
                      onTap: (): void => { void modelsPageStore.switchBotsToDefault(); } })
                  } else {
                    ModelSecondaryText({ text: this.pinnedBotsText() })
                    ModelSettingsRow({ title: modelsPageStore.switchingBots ? t('Switching…')
                      : t('Use space default'), tinted: true, disabled: modelsPageStore.switchingBots,
                      onTap: (): void => { this.switchBotsConfirmation(); } })
                  }
                }
                if (modelsPageStore.movedBots > 0) {
                  ModelSecondaryText({ text: this.movedBotsText() })
                }
              }
            }
            if (!modelsPageStore.firstConnection) {
              ModelRoleSection({ stack: this.stack, role: 'approval', title: t('Approval model'),
                defaultLabel: t('Choose a model') })
              if (!modelsPageStore.mainSeesImages) {
                ModelRoleSection({ stack: this.stack, role: 'computer', title: t('Computer-use model'),
                  defaultLabel: t('Choose a model that can see the screen') })
              }
              if (modelsPageStore.scope === 'account') {
                Column({ space: 6 }) {
                  Text(t('Providers')).fontSize(typeScale.secondary.fontSize)
                    .fontColor(appearance.tokens().mutedForeground).width('100%').padding({ left: 4 })
                  Column() {
                    ForEach([...modelConnectionsStore.credentials].sort((left, right): number =>
                      this.connectionTitle(left).localeCompare(this.connectionTitle(right))),
                    (credential: ModelCredentialView): void => {
                      Row() {
                        ModelSettingsRow({ title: this.connectionTitle(credential),
                          detail: this.expiryDetail(credential),
                          value: isDefaultConnection(this.defaults(), credential) ? t('Default') : '',
                          chevron: true, disabled: modelsPageStore.connectionPending,
                          onTap: (): void => { this.manage(credential); } }).layoutWeight(1)
                        Text('⋯').fontSize(24).fontColor(appearance.tokens().mutedForeground)
                          .width(44).height(44).textAlign(TextAlign.Center)
                          .accessibilityText(this.optionsAccessibility(this.connectionTitle(credential)))
                          .bindMenu(this.providerMenu(credential))
                      }.width('100%').backgroundColor(appearance.tokens().card)
                    }, (credential: ModelCredentialView): string => credential.id)
                    ModelSettingsRow({ title: t('Add provider'), tinted: true,
                      onTap: (): void => { this.providerPicker(false); } })
                  }.width('100%').clip(true).borderRadius(12)
                }
              }
              if (modelsPageStore.hasMoreModels) {
                ModelSettingsRow({ title: t('More models'), chevron: true, onTap: (): void => {
                    modelsPageStore.moreModelsOpen = !modelsPageStore.moreModelsOpen;
                  } }).clip(true).borderRadius(12)
                if (modelsPageStore.moreModelsOpen) {
                  if (modelsPageStore.mainSeesImages) {
                    ModelRoleSection({ stack: this.stack, role: 'computer', title: t('Computer-use model'),
                      defaultLabel: t('Same as main model') })
                  }
                  if (modelsPageStore.media !== null) {
                    this.mediaRole('image', t('Image model'), modelsPageStore.media.image)
                    this.mediaRole('video', t('Video model'), modelsPageStore.media.video)
                  }
                }
              }
            }
          }
        }
        .width('100%').padding(20)
      }
      .width('100%').height('100%')
      .backgroundColor(appearance.tokens().background).scrollBar(BarState.Off)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
    .bindSheet(this.renameOpen, this.renameSheet(), {
      height: SheetSize.MEDIUM, showClose: true,
      onWillDismiss: (action: DismissSheetAction): void => { this.renameOpen = false; action.dismiss(); },
    })
  }
}
