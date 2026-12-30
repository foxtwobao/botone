// Reusable account/Space computer-size row. Space settings mount it in B12 with scope="space" and
// that Space's id; account settings use scope="account" here.
import { t } from '../../i18n/i18n';
import { captureContext, rpcNullable } from '../../net/rpc';
import { integrationSender } from '../integrations/catalog/integration-transport';
import { ModelMenuRow, ModelSettingsRow } from '../models/ui/model-controls';
import type { ModelMenuChoice } from '../models/ui/model-controls';
import { computerSizeLabel } from './computer-copy';
import {
  applySavedComputerSize, computerSizeOptions, decodeComputerSizeSetting, nullableObject, pickComputerSize,
  SAME_AS_ACCOUNT_SIZE,
} from './computer-settings-rules';
import type { ComputerSizeSettingView } from './computer-settings-rules';

export async function computerSizeRead(scope: string, spaceId: string = ''): Promise<ComputerSizeSettingView | null> {
  const context = await captureContext(spaceId || null);
  const body: Record<string, Object> = {};
  body['scope'] = scope;
  const value = await rpcNullable('cloudComputers/size/get', body, { context: context });
  if (value === null) return null;
  const setting = decodeComputerSizeSetting(value);
  if (setting === null) throw new Error('Unexpected response from the server');
  return setting;
}

@ComponentV2
export struct ComputerSizeRow {
  @Param scope: string = 'account';
  @Param spaceId: string = '';
  @Param setting: ComputerSizeSettingView = { savedSize: null, size: null, available: [], canManage: false };
  @Event onSaved: (setting: ComputerSizeSettingView) => void = (): void => {};
  @Local busy: boolean = false;
  @Local pendingSize: string | null = null;
  @Local changed: boolean = false;

  private shown(): string | null {
    return this.busy ? this.pendingSize : this.setting.size;
  }

  private valueLabel(): string {
    const shown = this.shown();
    return shown === null ? t('Same as yours') : computerSizeLabel(shown);
  }

  private choices(): ModelMenuChoice[] {
    return computerSizeOptions(this.scope).map((id: string): ModelMenuChoice => ({
      key: id, label: id === SAME_AS_ACCOUNT_SIZE ? t('Same as yours') : computerSizeLabel(id),
    }));
  }

  private choose(id: string): void {
    const pick = pickComputerSize(id, this.setting);
    if (pick.kind === 'unchanged') return;
    if (pick.kind === 'upgrade') {
      // IN_APP_PAYMENTS is false upstream; B10 owns the conditional /billing Upgrade action.
      this.getUIContext().showAlertDialog({
        title: t('Your plan does not include this size.'), message: '', autoCancel: true,
      });
      return;
    }
    void this.save(pick.size ?? null);
  }

  private async save(size: string | null): Promise<void> {
    if (this.busy) return;
    this.changed = false;
    this.pendingSize = size;
    this.busy = true;
    try {
      const body: Record<string, Object> = {};
      body['scope'] = this.scope;
      body['size'] = nullableObject(size);
      await integrationSender(this.spaceId)('cloudComputers/size/set', body);
      const saved = applySavedComputerSize(this.setting, size);
      if (saved !== undefined) this.onSaved(saved);
      this.changed = true;
    } catch (err) {
      this.getUIContext().showAlertDialog({ title: t('Could not change computer size'), message: '', autoCancel: true });
    } finally {
      this.busy = false;
    }
  }

  build() {
    if (this.setting.canManage) {
      ModelMenuRow({
        label: t('Computer size'), value: this.valueLabel(),
        detail: this.changed ? t('Applies on next start.') : '',
        choices: this.choices(), selected: this.shown() ?? SAME_AS_ACCOUNT_SIZE, disabled: this.busy,
        onSelect: (id: string): void => { this.choose(id); },
      })
    } else {
      ModelSettingsRow({
        title: t('Computer size'), value: this.valueLabel(),
        detail: this.changed ? t('Applies on next start.') : '', disabled: this.busy, interactive: false,
      })
    }
  }
}
