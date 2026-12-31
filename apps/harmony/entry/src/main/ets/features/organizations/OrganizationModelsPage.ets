// OrganizationModelsPage (B13, mobile (settings)/organization/models.tsx): the organization's shared
// model keys, which its members can pick as a Space's main model. Its reads and writes all go to
// the organization's default Space; a manager adds a key (provider, model id, name, API key and, for
// the OpenAI-compatible provider, a Base URL) and removes one for everyone after a confirmation.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText, Field } from '../../uikit/controls';
import { i18nStore, t } from '../../i18n/i18n';
import { ModelMenuChoice, ModelMenuRow, ModelPageHeader, ModelSettingsRow } from '../models/ui/model-controls';
import { CreationLock } from '../../query/save-controller';
import { contextIsCurrent, queryCache } from '../../query/query-cache';
import { captureContext, rpc } from '../../net/rpc';
import type { RpcContext } from '../../net/rpc';
import { RpcError, errorText } from '../../net/errors';
import { decodeModelCatalog } from '../../contract/decode';
import { decodeOrganizationModels } from '../../contract/decode-models';
import type { OrganizationModelConnection } from '../../contract/decode-models';
import { followOrganizationChanges, organizationStore } from '../../stores/organization-store';
import type { ProviderChoice } from '../models/model-providers';
import { OrganizationActionRow } from './organization-rows';
import { isCompatibleProvider, organizationModelInput, organizationProviderChoices } from './organization-model-rules';
import type { OrganizationModelInput } from './organization-model-rules';
import { organizationModelCreateBody, organizationModelRemoveBody } from './organization-rules';

const EMPTY_INPUT: Record<string, Object> = {};

/** A write sent in the organization's default Space, whatever Space is selected. */
type OrganizationWrite = (context: RpcContext) => Promise<void>;

@ComponentV2
export struct OrganizationModelsPage {
  @Param stack: NavPathStack = new NavPathStack();
  /** The organization whose keys to show; the active one when empty. */
  @Param organizationId: string = '';
  @Local connections: OrganizationModelConnection[] = [];
  @Local canManage: boolean = false;
  @Local providers: ProviderChoice[] = [];
  @Local listError: string = '';
  @Local listLoaded: boolean = false;
  /** The organization's default Space; empty until the list names the organization. */
  @Local spaceId: string = '';
  @Local loadError: string = '';
  @Local catalogError: string = '';
  @Local loaded: boolean = false;
  @Local adding: boolean = false;
  @Local provider: string = '';
  @Local modelId: string = '';
  @Local label: string = '';
  @Local apiKey: string = '';
  @Local baseUrl: string = '';
  @Local saving: CreationLock = new CreationLock();
  @Local saveError: string = '';
  private requestId: number = 0;
  private offStore: (() => void) | null = null;
  private offSignal: (() => void) | null = null;

  aboutToAppear(): void {
    this.offStore = organizationStore.subscribe((): void => { this.follow(); });
    this.offSignal = followOrganizationChanges((): void => { void this.load(); });
    this.follow();
    void organizationStore.refresh();
  }

  aboutToDisappear(): void {
    this.requestId += 1;
    this.apiKey = '';
    this.offStore?.();
    this.offSignal?.();
    this.offStore = null;
    this.offSignal = null;
  }

  private follow(): void {
    const list = organizationStore.list;
    let spaceId = '';
    for (const entry of list?.organizations ?? []) {
      if (entry.id === (this.organizationId || organizationStore.active()?.id)) {
        spaceId = entry.defaultSpaceId;
      }
    }
    this.listError = organizationStore.error;
    this.listLoaded = list !== null;
    if (spaceId !== this.spaceId) {
      this.apiKey = '';
      this.adding = false;
      this.loaded = false;
      this.providers = [];
      this.canManage = false;
      this.connections = [];
      this.spaceId = spaceId;
      void this.load();
    }
  }

  private async load(): Promise<void> {
    const requestId = ++this.requestId;
    this.loadError = '';
    this.catalogError = '';
    if (!this.spaceId) {
      this.connections = [];
      this.canManage = false;
      this.providers = [];
      this.loaded = true;
      return;
    }
    try {
      const context = await captureContext(this.spaceId);
      if (requestId !== this.requestId || !contextIsCurrent(context)) return;
      const available = decodeOrganizationModels(await rpc('models/organizationConnections/available',
        EMPTY_INPUT, { context: context }));
      if (requestId !== this.requestId || !contextIsCurrent(context)) return;
      if (available === null) throw new RpcError('Unexpected response from the server');
      this.connections = available.connections;
      this.canManage = available.canManage;
      this.loaded = true;
      if (!this.canManage) {
        this.adding = false;
        this.apiKey = '';
        this.providers = [];
        return;
      }
      // The catalog only controls adding. Never delay a permission change or block removal on it.
      void this.loadCatalog(requestId, context);
    } catch (err) {
      if (requestId !== this.requestId) return;
      this.canManage = false;
      this.adding = false;
      this.apiKey = '';
      this.loadError = errorText(err instanceof RpcError ? err as RpcError : null);
    }
  }

  private async loadCatalog(requestId: number, context: RpcContext): Promise<void> {
    try {
      const catalog = decodeModelCatalog(await rpc('models/list', EMPTY_INPUT, { context: context }));
      if (requestId !== this.requestId || !contextIsCurrent(context)) return;
      if (catalog === null) throw new RpcError('Unexpected response from the server');
      this.providers = organizationProviderChoices(catalog, (id: string): string => i18nStore.message(id));
    } catch (err) {
      if (requestId !== this.requestId || !contextIsCurrent(context)) return;
      this.providers = [];
      this.catalogError = errorText(err instanceof RpcError ? err as RpcError : null);
    }
  }

  private writable(): boolean {
    return this.offStore !== null && this.spaceId !== '' && this.canManage && !this.listError && !this.loadError;
  }

  private async write(work: OrganizationWrite, creating: boolean = false): Promise<void> {
    if (!this.writable() || (creating && !this.providers.length)) return;
    await this.saving.run(async (): Promise<void> => {
      this.saveError = '';
      try {
        const spaceId = this.spaceId;
        const context = await captureContext(spaceId);
        if (!contextIsCurrent(context) || this.spaceId !== spaceId || !this.writable()
          || (creating && !this.providers.length)) return;
        await work(context);
        queryCache.invalidate('models/organizationConnections/available');
        queryCache.invalidate('me');
        if (this.offStore !== null && contextIsCurrent(context)) await this.load();
      } catch (err) {
        // A provider refusal may echo the submitted key. Never show it in a non-secure row.
        this.saveError = creating ? t('Could not save organization model')
          : errorText(err instanceof RpcError ? err as RpcError : null, t('Could not save organization model'));
      }
    });
  }

  private input(): OrganizationModelInput | null {
    return organizationModelInput(isCompatibleProvider(this.provider), this.provider, this.modelId,
      this.label, this.apiKey, this.baseUrl);
  }

  private providerChoices(): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [];
    for (const choice of this.providers) {
      choices.push({ key: choice.id, label: choice.name });
    }
    return choices;
  }

  private providerName(): string {
    for (const choice of this.providers) {
      if (choice.id === this.provider) return choice.name;
    }
    return t('Choose a provider');
  }

  private startAdding(): void {
    this.saveError = '';
    this.provider = '';
    this.modelId = '';
    this.label = '';
    this.apiKey = '';
    this.baseUrl = '';
    this.adding = true;
  }

  private addKey(): void {
    const input = this.input();
    if (input === null || this.saving.pending) return;
    void this.write(async (context: RpcContext): Promise<void> => {
      await rpc('models/organizationConnections/create',
        organizationModelCreateBody(input.provider, input.modelId, input.label, input.apiKey, input.baseUrl),
        { context: context });
      this.adding = false;
      this.apiKey = '';
    }, true);
  }

  private confirmRemove(connection: OrganizationModelConnection): void {
    const values: Record<string, string | number> = {};
    values['label'] = connection.label;
    this.getUIContext().showAlertDialog({
      title: t('Remove {label} for everyone in the organization?', values),
      message: '',
      autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        {
          value: t('Remove'), fontColor: appearance.tokens().destructive, action: (): void => {
            void this.write(async (context: RpcContext): Promise<void> => {
              await rpc('models/organizationConnections/remove',
                organizationModelRemoveBody(connection.id), { context: context });
            });
          },
        },
      ],
    });
  }

  private actionsLabel(name: string): string {
    const values: Record<string, string | number> = {};
    values['name'] = name;
    return t('Actions for {name}', values);
  }

  build() {
    NavDestination() {
      Column({ space: 18 }) {
        ModelPageHeader({
          title: t('Models'),
          actionLabel: this.adding ? t('Add') : '',
          actionEnabled: this.writable() && this.providers.length > 0 && this.input() !== null,
          actionBusy: this.saving.pending,
          onBack: (): void => { this.stack.pop(); },
          onAction: (): void => { this.addKey(); },
        })
        Scroll() {
          Column({ space: 18 }) {
            if (this.listError) {
              ErrorText({ message: this.listError })
              ActionButton({
                label: t('Retry'), kind: 'secondary',
                onTap: (): void => { void organizationStore.refresh(); },
              })
            } else if (this.listLoaded && !this.spaceId) {
              ErrorText({ message: t('Could not load organization models') })
              ActionButton({
                label: t('Retry'), kind: 'secondary',
                onTap: (): void => { void organizationStore.refresh(); },
              })
            } else if (!this.loaded && !this.loadError) {
              Row({ space: 10 }) {
                LoadingProgress().width(24).height(24).color(appearance.tokens().foreground)
                Text(t('Loading…'))
                  .fontSize(typeScale.secondary.fontSize)
                  .fontColor(appearance.tokens().mutedForeground)
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .padding(24)
            } else if (this.loadError) {
              ErrorText({ message: this.loadError })
              ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.load(); } })
            } else if (this.spaceId) {
              if (this.catalogError !== '') {
                ErrorText({ message: this.catalogError })
                ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.load(); } })
              }
              Column() {
                ForEach(this.connections, (connection: OrganizationModelConnection): void => {
                  if (this.canManage) {
                    OrganizationActionRow({
                      title: connection.label,
                      moreLabel: this.actionsLabel(connection.label),
                      disabled: this.saving.pending,
                      firstLabel: t('Remove'),
                      firstDestructive: true,
                      onFirst: (): void => { this.confirmRemove(connection); },
                    })
                  } else {
                    ModelSettingsRow({ title: connection.label, interactive: false })
                  }
                }, (connection: OrganizationModelConnection): string => `${connection.id}:${connection.label}:${this.canManage}`)
                if (this.canManage && !this.adding && this.providers.length > 0) {
                  ModelSettingsRow({
                    title: t('Add model'), tinted: true, disabled: this.saving.pending,
                    onTap: (): void => { this.startAdding(); },
                  })
                }
              }
              .width('100%')
              .clip(true)
              .borderRadius(12)

              if (this.adding) {
                Column({ space: 10 }) {
                  ModelMenuRow({
                    label: t('Provider'), value: this.providerName(), choices: this.providerChoices(),
                    selected: this.provider, disabled: this.saving.pending,
                    onSelect: (key: string): void => { this.provider = key; },
                  })
                  if (isCompatibleProvider(this.provider)) {
                    Field({
                      label: t('Base URL'), placeholder: t('Base URL'), value: this.baseUrl,
                      disabled: this.saving.pending,
                      onChange: (value: string): void => { this.baseUrl = value; },
                    })
                  }
                  Field({
                    label: t('Model ID'), placeholder: t('Model ID'), value: this.modelId,
                    disabled: this.saving.pending,
                    onChange: (value: string): void => { this.modelId = value; },
                  })
                  Field({
                    label: t('Name'), placeholder: t('Name'), value: this.label,
                    disabled: this.saving.pending,
                    onChange: (value: string): void => { this.label = value; },
                  })
                  Field({
                    label: t('API key'), placeholder: t('API key'), value: this.apiKey, secure: true, passwordIcon: false,
                    disabled: this.saving.pending,
                    onChange: (value: string): void => { this.apiKey = value; },
                  })
                  Text(t('Use a dedicated API key and set a spending limit with your provider if available.'))
                    .fontSize(typeScale.secondary.fontSize)
                    .fontColor(appearance.tokens().mutedForeground)
                    .width('100%')
                }
                .width('100%')
              }
              ErrorText({ message: this.saveError })
            }
          }
          .width('100%')
          .padding({ bottom: 32 })
        }
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20, top: 12 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }

}
