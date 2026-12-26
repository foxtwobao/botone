// State behind the Models screen: account/Space scope, role controllers, media, organization
// choices, provider actions and bots returning to the Space default.
import { rpc, captureContext } from '../net/rpc';
import type { RpcContext } from '../net/rpc';
import { RpcError, errorText } from '../net/errors';
import { decodeBotList, decodeModelCatalog } from '../contract/decode';
import type { BotView, MeView, ModelCatalogEntryView } from '../contract/decode';
import { decodeDisconnectPreview, decodeMediaModels, decodeModelRole, decodeOrganizationModels,
  decodeStringList } from '../contract/decode-models';
import type { MediaModelOption, MediaModelsView, ModelDisconnectPreviewView,
  OrganizationModelsView, ModelRoleChoice } from '../contract/decode-models';
import { ModelRoleController } from '../features/models/roles/model-role-controller';
import type { ModelRolePatch } from '../features/models/roles/model-role-rules';
import { organizationModelsApply } from '../features/models/roles/model-role-rules';
import { currentScope } from '../query/query-cache';
import { queryCache } from '../query/query-cache';
import { modelConnectionsStore } from './model-connections-store';
import { t } from '../i18n/i18n';

@ObservedV2
export class ModelsPageStore {
  @Trace me: MeView | null = null;
  @Trace media: MediaModelsView | null = null;
  @Trace organization: OrganizationModelsView | null = null;
  @Trace overrides: string[] | null = null;
  @Trace bots: BotView[] = [];
  @Trace loading: boolean = false;
  @Trace loaded: boolean = false;
  @Trace error: string = '';
  @Trace organizationError: string = '';
  @Trace organizationSaving: boolean = false;
  @Trace mediaPending: string = '';
  @Trace mediaError: string = '';
  @Trace connectionPending: boolean = false;
  @Trace connectionError: string = '';
  @Trace roleRevision: number = 0;
  @Trace moreModelsOpen: boolean = false;
  @Trace switchingBots: boolean = false;
  @Trace movedBots: number = 0;
  @Trace failedBotIds: string[] = [];
  scope: string = 'account';
  spaceId: string = '';
  private generation: number = 0;
  private mainController: ModelRoleController | null = null;
  private approvalController: ModelRoleController | null = null;
  private computerController: ModelRoleController | null = null;

  configure(spaceId: string = ''): void {
    this.generation += 1;
    this.spaceId = spaceId;
    this.scope = spaceId ? 'space' : 'account';
    this.me = null;
    this.media = null;
    this.organization = null;
    this.overrides = null;
    this.bots = [];
    this.loaded = false;
    this.error = '';
    this.organizationError = '';
    this.connectionError = '';
    this.moreModelsOpen = false;
    this.movedBots = 0;
    this.failedBotIds = [];
    const prefix = `${currentScope()}:${spaceId}:${this.scope}`;
    this.mainController = this.makeController('main', `${prefix}:main`);
    this.approvalController = this.makeController('approval', `${prefix}:approval`);
    this.computerController = this.makeController('computer', `${prefix}:computer`);
  }

  private makeController(role: string, key: string): ModelRoleController {
    const controller = new ModelRoleController({
      load: async () => {
        const body: Record<string, Object> = {};
        body['role'] = role;
        body['scope'] = this.scope;
        const userId = this.me?.userId ?? modelConnectionsStore.me?.userId;
        if (userId) body['expectedUserId'] = userId;
        const result = decodeModelRole(await this.call('models/role', body));
        if (result === null) throw new RpcError('Unexpected response from the server');
        return result;
      },
      catalog: async () => {
        const body: Record<string, Object> = {};
        body['role'] = role;
        const userId = this.me?.userId ?? modelConnectionsStore.me?.userId;
        if (userId) body['expectedUserId'] = userId;
        const result = await this.call('models/forRole', body);
        const catalog = decodeModelCatalog(result);
        if (catalog === null) throw new RpcError('Unexpected response from the server');
        return catalog;
      },
      save: async (patch: ModelRolePatch) => {
        const body: Record<string, Object> = {};
        body['role'] = role;
        body['scope'] = this.scope;
        const userId = this.me?.userId ?? modelConnectionsStore.me?.userId;
        if (userId) body['expectedUserId'] = userId;
        if (patch.primary !== undefined) {
          body['primary'] = patch.primary === null ? nullField('primary') : roleChoiceBody(patch.primary);
        }
        if (patch.backups !== undefined) {
          body['backups'] = patch.backups.map(roleChoiceBody);
        }
        const result = decodeModelRole(await this.call('models/setRole', body));
        if (result === null) throw new RpcError('Unexpected response from the server');
        return result;
      },
    }, key);
    controller.subscribe((): void => { this.roleRevision += 1; });
    return controller;
  }

  roleController(role: string): ModelRoleController {
    if (this.mainController === null) this.configure(this.spaceId);
    return role === 'main' ? this.mainController!
      : role === 'approval' ? this.approvalController! : this.computerController!;
  }

  private async context(): Promise<RpcContext> {
    return captureContext(this.spaceId ? this.spaceId : null);
  }

  private async call(proc: string, body: Record<string, Object>): Promise<Object> {
    return rpc(proc, body, { context: await this.context() });
  }

  async load(): Promise<void> {
    const generation = ++this.generation;
    this.loading = true;
    this.error = '';
    await modelConnectionsStore.load();
    if (generation !== this.generation) return;
    if (modelConnectionsStore.loadError) {
      this.error = modelConnectionsStore.loadError;
      this.loading = false;
      return;
    }
    this.me = modelConnectionsStore.me;
    const context = await this.context();
    await Promise.all([
      this.readMedia(context, generation), this.readOrganization(context, generation),
      this.readBots(context, generation), this.readOverrides(context, generation),
    ]);
    if (generation !== this.generation) return;
    this.loaded = true;
    this.loading = false;
    this.reloadRoles();
  }

  reloadRoles(): void {
    void this.roleController('main').load();
    void this.roleController('approval').load();
    void this.roleController('computer').load();
  }

  private async readMedia(context: RpcContext, generation: number): Promise<void> {
    const body: Record<string, Object> = {};
    body['scope'] = this.scope;
    try {
      const media = decodeMediaModels(await rpc('models/media', body, { context: context }));
      if (generation === this.generation) this.media = media;
    } catch (err) {
      if (generation === this.generation) this.media = null;
    }
  }

  private async readOrganization(context: RpcContext, generation: number): Promise<void> {
    try {
      const value = decodeOrganizationModels(await rpc('models/organizationConnections/available', {},
        { context: context }));
      if (generation === this.generation) {
        this.organization = value;
        this.organizationError = value === null ? t('Could not load organization models') : '';
      }
    } catch (err) {
      if (generation === this.generation) {
        this.organizationError = errorText(err instanceof RpcError ? err : null,
          t('Could not load organization models'));
      }
    }
  }

  private async readBots(context: RpcContext, generation: number): Promise<void> {
    try {
      const bots = decodeBotList(await rpc('bots/list', {}, { context: context }));
      if (generation === this.generation) this.bots = bots ?? [];
    } catch (err) {
      if (generation === this.generation) this.bots = [];
    }
  }

  private async readOverrides(context: RpcContext, generation: number): Promise<void> {
    if (this.scope !== 'account') {
      this.overrides = [];
      return;
    }
    try {
      const value = decodeStringList(await rpc('spaceSettings/overrides', {}, { context: context }));
      if (generation === this.generation) this.overrides = value;
    } catch (err) {
      if (generation === this.generation) {
        this.organizationError = errorText(err instanceof RpcError ? err : null,
          t('Could not load organization models'));
      }
    }
  }

  get organizationApplies(): boolean {
    return organizationModelsApply('main', this.scope, this.overrides);
  }

  get selectedOrganizationId(): string | null {
    return this.organizationApplies ? this.organization?.selectedId ?? null : null;
  }

  get firstConnection(): boolean {
    return this.scope === 'account' && (this.me?.needsModel === true || this.me?.starterCredits === true)
      && modelConnectionsStore.credentials.length === 0;
  }

  get hasOrganizationModels(): boolean {
    return (this.organization?.connections.length ?? 0) > 0;
  }

  get mainSeesImages(): boolean {
    void this.roleRevision;
    if (this.organizationApplies && this.selectedOrganizationId !== null) {
      return this.organization?.connections.find((entry): boolean =>
        entry.id === this.selectedOrganizationId)?.supportsImages === true;
    }
    const settings = this.roleController('main').snapshot().settings;
    const choice = settings?.primary ?? settings?.deploymentPrimary ?? null;
    return choice === null || settings?.seesImages === true;
  }

  get hasMoreModels(): boolean {
    return this.mainSeesImages || (this.media?.image.options.length ?? 0) > 0
      || (this.media?.video.options.length ?? 0) > 0;
  }

  get pinnedBots(): BotView[] {
    return this.bots.filter((bot: BotView): boolean => Boolean(bot.modelProvider && bot.modelId));
  }

  get failedBots(): BotView[] {
    return this.bots.filter((bot: BotView): boolean => this.failedBotIds.includes(bot.id));
  }

  async selectOrganization(id: string | null): Promise<void> {
    if (this.organizationSaving) return;
    this.organizationSaving = true;
    this.organizationError = '';
    const body: Record<string, Object> = {};
    body['id'] = id === null ? nullField('id') : id;
    try {
      await this.call('models/organizationConnections/select', body);
      await this.load();
    } catch (err) {
      this.organizationError = errorText(err instanceof RpcError ? err : null,
        t('Could not save organization model'));
    } finally {
      this.organizationSaving = false;
    }
  }

  async setMedia(role: string, choice: MediaModelOption | null): Promise<void> {
    if (this.mediaPending) return;
    this.mediaPending = role;
    this.mediaError = '';
    const body: Record<string, Object> = {};
    body['role'] = role;
    body['scope'] = this.scope;
    body['credentialId'] = choice === null ? nullField('credentialId') : choice.credentialId;
    body['modelId'] = choice === null ? nullField('modelId') : choice.modelId;
    try {
      const media = decodeMediaModels(await this.call('models/setMedia', body));
      if (media === null) throw new RpcError('Unexpected response from the server');
      this.media = media;
    } catch (err) {
      this.mediaError = errorText(err instanceof RpcError ? err : null, t('Could not save model'));
    } finally {
      this.mediaPending = '';
    }
  }

  async renameCredential(credentialId: string, label: string): Promise<boolean> {
    if (this.connectionPending) return false;
    this.connectionPending = true;
    this.connectionError = '';
    const body: Record<string, Object> = {};
    body['credentialId'] = credentialId;
    body['label'] = label;
    try {
      await this.call('models/rename', body);
      await this.load();
      return true;
    } catch (err) {
      this.connectionError = errorText(err instanceof RpcError ? err : null, t('Could not update name'));
      return false;
    } finally {
      this.connectionPending = false;
    }
  }

  async disconnectPreview(provider: string, credentialId: string): Promise<ModelDisconnectPreviewView | null> {
    const body: Record<string, Object> = {};
    body['provider'] = provider;
    body['credentialId'] = credentialId;
    try {
      return decodeDisconnectPreview(await this.call('models/disconnectPreview', body));
    } catch (err) {
      return null;
    }
  }

  async disconnectCredential(provider: string, credentialId: string): Promise<boolean> {
    if (this.connectionPending) return false;
    this.connectionPending = true;
    this.connectionError = '';
    const body: Record<string, Object> = {};
    body['provider'] = provider;
    body['credentialId'] = credentialId;
    try {
      await this.call('models/disconnect', body);
      queryCache.invalidate('models/credentials');
      queryCache.invalidate('models/list');
      await this.load();
      return true;
    } catch (err) {
      this.connectionError = errorText(err instanceof RpcError ? err : null,
        t('Could not disconnect this provider'));
      await this.load();
      return false;
    } finally {
      this.connectionPending = false;
    }
  }

  async switchBotsToDefault(): Promise<void> {
    if (this.switchingBots) return;
    this.switchingBots = true;
    this.movedBots = 0;
    this.failedBotIds = [];
    const pinned = this.pinnedBots;
    const results = await Promise.all(pinned.map(async (bot: BotView): Promise<boolean> => {
      const body: Record<string, Object> = {};
      body['botId'] = bot.id;
      body['modelProvider'] = nullField('modelProvider');
      body['modelId'] = nullField('modelId');
      body['thinkingLevel'] = nullField('thinkingLevel');
      try {
        await this.call('bots/update', body);
        return true;
      } catch (err) {
        return false;
      }
    }));
    this.movedBots = results.filter((saved: boolean): boolean => saved).length;
    this.failedBotIds = pinned.filter((_bot: BotView, index: number): boolean =>
      results[index] !== true).map((bot: BotView): string => bot.id);
    await this.load();
    this.switchingBots = false;
  }
}

function nullField(key: string): Object {
  const values: Record<string, Object> = JSON.parse(`{"${key}":null}`) as Record<string, Object>;
  return values[key];
}

function roleChoiceBody(choice: ModelRoleChoice): Record<string, Object> {
  const body: Record<string, Object> = {};
  body['provider'] = choice.provider;
  body['modelId'] = choice.modelId;
  if (choice.credentialId !== undefined) body['credentialId'] = choice.credentialId;
  if (choice.creditOfferingId !== undefined) body['creditOfferingId'] = choice.creditOfferingId;
  if (choice.thinkingLevel !== undefined) {
    body['thinkingLevel'] = choice.thinkingLevel === null ? nullField('thinkingLevel') : choice.thinkingLevel;
  }
  return body;
}

export const modelsPageStore: ModelsPageStore = new ModelsPageStore();
