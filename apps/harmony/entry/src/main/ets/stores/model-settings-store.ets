// One model's own settings on one connection. Every focus re-reads; drafts never cross models.
import { rpc, captureContext } from '../net/rpc';
import { RpcError, errorText } from '../net/errors';
import { decodeModelCatalog } from '../contract/decode';
import type { ModelCatalogEntryView } from '../contract/decode';
import { decodeModelCredentials } from '../contract/decode-models';
import type { ModelCredentialView, ModelSettingsView } from '../contract/decode-models';
import { catalogEntryFor, connectionServesModel, credentialModelSettings,
  modelCapabilitiesConfigurable, modelDefaultThinkingLevel, modelHasOwnSettings,
  modelSettingsDefaults, modelSettingsFields, modelSettingsRequest,
  modelSettingsThinkingLevels } from '../features/models/settings/model-settings-form';
import type { ModelSettingsDefaults, ModelSettingsFields } from '../features/models/settings/model-settings-form';
import { t } from '../i18n/i18n';

@ObservedV2
export class ModelSettingsStore {
  @Trace credential: ModelCredentialView | null = null;
  @Trace entry: ModelCatalogEntryView | undefined = undefined;
  @Trace fields: ModelSettingsFields = emptyFields();
  @Trace thinkingLevels: string[] = [];
  @Trace loading: boolean = false;
  @Trace loaded: boolean = false;
  @Trace removed: boolean = false;
  @Trace pending: boolean = false;
  @Trace error: string = '';
  @Trace notice: string = '';
  private credentialId: string = '';
  private modelId: string = '';
  private spaceId: string = '';
  private generation: number = 0;
  private baseline: ModelSettingsFields = emptyFields();
  private own: ModelSettingsView = {};

  open(credentialId: string, modelId: string, spaceId: string = ''): void {
    if (this.credentialId === credentialId && this.modelId === modelId && this.spaceId === spaceId) {
      return;
    }
    this.generation += 1;
    this.credentialId = credentialId;
    this.modelId = modelId;
    this.spaceId = spaceId;
    this.credential = null;
    this.entry = undefined;
    this.fields = emptyFields();
    this.baseline = emptyFields();
    this.loaded = false;
    this.removed = false;
    this.error = '';
    this.notice = '';
  }

  async load(): Promise<void> {
    if (!this.credentialId || !this.modelId) return;
    const generation = ++this.generation;
    this.loading = true;
    this.error = '';
    try {
      const context = await captureContext(this.spaceId ? this.spaceId : null);
      const values = await Promise.all([
        rpc('models/credentials', {}, { context: context }),
        rpc('models/list', {}, { context: context }),
      ]);
      const credentials = decodeModelCredentials(values[0]);
      const catalog = decodeModelCatalog(values[1]);
      if (credentials === null || catalog === null) throw new RpcError('Unexpected response from the server');
      const credential = credentials.find((item: ModelCredentialView): boolean =>
        item.id === this.credentialId);
      if (credential === undefined) throw new RpcError(t('Connection not found'));
      if (!connectionServesModel(credential, catalog, this.modelId)) {
        if (generation === this.generation) this.removed = true;
        return;
      }
      const entry = catalogEntryFor(catalog, credential.provider, this.modelId);
      const levels = modelSettingsThinkingLevels(credential, entry, this.modelId);
      const own = credentialModelSettings(credential, this.modelId);
      const level = modelDefaultThinkingLevel(credential, this.modelId, levels);
      const fields = modelSettingsFields(own, entry, level, levels);
      if (generation !== this.generation) return;
      this.credential = credential;
      this.entry = entry;
      this.own = own;
      this.thinkingLevels = levels;
      this.fields = copyFields(fields);
      this.baseline = copyFields(fields);
      this.loaded = true;
      this.removed = false;
    } catch (err) {
      if (generation === this.generation) {
        this.error = errorText(err instanceof RpcError ? err : null, t('Could not load model settings'));
      }
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  get dirty(): boolean {
    return this.fields.contextWindow !== this.baseline.contextWindow
      || this.fields.maxTokens !== this.baseline.maxTokens
      || this.fields.images !== this.baseline.images
      || this.fields.maxImagesPerPrompt !== this.baseline.maxImagesPerPrompt
      || this.fields.thinkingLevel !== this.baseline.thinkingLevel;
  }

  get capabilities(): boolean {
    return this.credential !== null
      && modelCapabilitiesConfigurable(this.credential.provider, this.entry);
  }

  get hasOwnSettings(): boolean {
    return this.credential !== null && modelHasOwnSettings(this.credential, this.modelId);
  }

  get defaults(): ModelSettingsDefaults {
    return this.credential === null ? {} : modelSettingsDefaults(this.credential.provider,
      this.entry, this.credential.modelDefaults?.[this.modelId]);
  }

  get title(): string {
    if (this.credential?.provider === 'openai-compatible') {
      const label = this.credential.modelLabels?.[this.modelId];
      if (label) return label;
    }
    return this.entry?.label ?? t('Model');
  }

  updateText(field: string, value: string): void {
    const next = copyFields(this.fields);
    if (field === 'contextWindow') next.contextWindow = value;
    else if (field === 'maxTokens') next.maxTokens = value;
    else next.maxImagesPerPrompt = value;
    this.fields = next;
    this.error = '';
    this.notice = '';
  }

  updateImages(value: boolean): void {
    const next = copyFields(this.fields);
    next.images = value;
    this.fields = next;
    this.error = '';
    this.notice = '';
  }

  updateThinking(value: string): void {
    const next = copyFields(this.fields);
    next.thinkingLevel = value;
    this.fields = next;
    this.error = '';
    this.notice = '';
  }

  validationError(): string {
    const credential = this.credential;
    if (credential === null) return '';
    const request = modelSettingsRequest(this.fields, credential.provider, this.entry,
      credential.modelDefaults?.[this.modelId],
      this.own.thinkingLevel !== undefined ? undefined : this.baseline.thinkingLevel);
    if (request.status !== 'invalid') return '';
    const values: Record<string, string | number> = {};
    if (request.field === 'contextWindow') {
      values['max'] = 2_147_483_647;
      return t('Enter a whole number from 1 to {max} for the context limit.', values);
    }
    if (request.field === 'maxTokens') {
      values['max'] = 2_147_483_647;
      return t('Enter a whole number from 1 to {max} for maximum output tokens.', values);
    }
    if (request.field === 'outputRoom') return t('Maximum output tokens must be below the context limit.');
    return t('Enter a whole number from 1 to 1000 for the image limit.');
  }

  async save(): Promise<boolean> {
    const credential = this.credential;
    if (credential === null || this.pending || this.loading) return false;
    const invalid = this.validationError();
    if (invalid) {
      this.error = invalid;
      return false;
    }
    const request = modelSettingsRequest(this.fields, credential.provider, this.entry,
      credential.modelDefaults?.[this.modelId],
      this.own.thinkingLevel !== undefined ? undefined : this.baseline.thinkingLevel);
    if (request.settings === undefined) return false;
    return this.saveSettings(request.settings);
  }

  async reset(): Promise<boolean> {
    if (!this.hasOwnSettings || this.pending) return false;
    return this.saveSettings({});
  }

  private async saveSettings(settings: ModelSettingsView): Promise<boolean> {
    this.pending = true;
    this.error = '';
    this.notice = '';
    const body: Record<string, Object> = {};
    body['credentialId'] = this.credentialId;
    body['modelId'] = this.modelId;
    body['settings'] = settingsBody(settings);
    try {
      await rpc('models/saveModelSettings', body,
        { context: await captureContext(this.spaceId ? this.spaceId : null) });
      await this.load();
      if (!this.removed) this.notice = t('Saved.');
      return true;
    } catch (err) {
      this.error = errorText(err instanceof RpcError ? err : null, t('Could not save model settings'));
      return false;
    } finally {
      this.pending = false;
    }
  }
}

function emptyFields(): ModelSettingsFields {
  return { contextWindow: '', maxTokens: '', images: false, maxImagesPerPrompt: '', thinkingLevel: 'off' };
}

function copyFields(fields: ModelSettingsFields): ModelSettingsFields {
  return {
    contextWindow: fields.contextWindow, maxTokens: fields.maxTokens, images: fields.images,
    maxImagesPerPrompt: fields.maxImagesPerPrompt, thinkingLevel: fields.thinkingLevel,
  };
}

function settingsBody(settings: ModelSettingsView): Record<string, Object> {
  const body: Record<string, Object> = {};
  if (settings.contextWindow !== undefined) body['contextWindow'] = settings.contextWindow;
  if (settings.maxTokens !== undefined) body['maxTokens'] = settings.maxTokens;
  if (settings.images !== undefined) body['images'] = settings.images;
  if (settings.maxImagesPerPrompt !== undefined) body['maxImagesPerPrompt'] = settings.maxImagesPerPrompt;
  if (settings.reasoning !== undefined) body['reasoning'] = settings.reasoning;
  if (settings.thinkingLevel !== undefined) body['thinkingLevel'] = settings.thinkingLevel;
  return body;
}
