// The bot-settings Own computer group: switch, then maintenance, then earlier home versions.
// Status is read once per visit and after update signals; awakeUntil schedules the one expiry read.
import { errorText, RpcError } from '../../net/errors';
import { selectedSpaceId } from '../../net/session';
import { currentLocale, t } from '../../i18n/i18n';
import { appearance } from '../../uikit/theme';
import { integrationSender } from '../integrations/catalog/integration-transport';
import type { IntegrationSend } from '../integrations/catalog/integration-transport';
import { ModelMenuRow, ModelSettingsRow, ModelToggleRow } from '../models/ui/model-controls';
import type { ModelMenuChoice } from '../models/ui/model-controls';
import {
  computerRepairAction, computerRepairBlocked, decodeComputerStatus, computerKeepAwakeBody, computerTargetBody,
} from './computer-rules';
import type { ComputerStatusView } from './computer-rules';
import { awakeChoices } from './computer-copy';
import type { AwakeChoiceView } from './computer-copy';
import {
  computerRepairErrorVisible, computerRestoreErrorVisible, decodeComputerUpdate, decodeHomeVersions,
  homeVersionChoices,
} from './computer-settings-rules';
import type { ComputerHomeVersionView, ComputerUpdateView, HomeVersionChoiceView } from './computer-settings-rules';
import { computerUpdates } from './computer-updates-client';

@ComponentV2
export struct BotComputerSettings {
  @Param botId: string = '';
  @Param spaceId: string = '';
  @Param computerMode: string = 'team';
  @Param canEdit: boolean = true;
  @Param access: string = '';
  @Event onComputerModeChange: (mode: string) => void = (): void => {};
  @Local status: ComputerStatusView | null = null;
  @Local statusFetched: boolean = false;
  @Local statusFetching: boolean = false;
  @Local repairPending: boolean = false;
  @Local repairError: string = '';
  @Local keepingAwake: boolean = false;
  @Local versions: ComputerHomeVersionView[] = [];
  @Local homeError: boolean = false;
  @Local restorePending: boolean = false;
  @Local restoreError: string = '';
  private active: boolean = false;
  private generation: number = 0;
  private statusRevision: number = 0;
  private homeRevision: number = 0;
  private awakeTimer: number = -1;
  private offUpdates: (() => void) | null = null;
  private send: IntegrationSend = integrationSender(this.spaceId);

  aboutToAppear(): void {
    this.active = true;
    this.offUpdates = computerUpdates.subscribe((): void => {
      if (this.active && this.botId) void this.loadStatus();
    });
    void this.loadStatus();
    void this.loadHome();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.generation += 1;
    this.offUpdates?.();
    this.offUpdates = null;
    if (this.awakeTimer >= 0) clearTimeout(this.awakeTimer);
    this.awakeTimer = -1;
  }

  private current(generation: number): boolean {
    return this.active && generation === this.generation;
  }

  private scheduleAwake(): void {
    if (this.awakeTimer >= 0) clearTimeout(this.awakeTimer);
    this.awakeTimer = -1;
    const until = this.canEdit ? this.status?.awakeUntil : undefined;
    if (!this.status?.computerId || !until) return;
    const delay = Date.parse(until) - Date.now();
    if (!Number.isFinite(delay)) return;
    this.awakeTimer = setTimeout((): void => {
      this.awakeTimer = -1;
      void this.loadStatus();
    }, Math.max(1, delay));
  }

  private async loadStatus(): Promise<void> {
    if (!this.botId) return;
    const generation = this.generation;
    const revision = ++this.statusRevision;
    this.statusFetching = true;
    try {
      const status = decodeComputerStatus(await this.send('computer/status', computerTargetBody(this.botId)));
      if (status === null) throw new Error('Unexpected response from the server');
      if (!this.current(generation) || revision !== this.statusRevision) return;
      this.status = status;
      this.statusFetched = true;
      this.scheduleAwake();
    } catch (err) {
      if (this.current(generation) && revision === this.statusRevision) {
        // A stale status must never offer a repair the computer can no longer take.
        this.status = null;
        this.statusFetched = true;
      }
    } finally {
      if (this.current(generation) && revision === this.statusRevision) this.statusFetching = false;
    }
  }

  private async loadHome(): Promise<void> {
    if (!this.botId) return;
    const generation = this.generation;
    const revision = ++this.homeRevision;
    try {
      const versions = decodeHomeVersions(await this.send('computer/homeVersions', computerTargetBody(this.botId)));
      if (versions === null) throw new Error('Unexpected response from the server');
      if (!this.current(generation) || revision !== this.homeRevision) return;
      this.versions = versions;
      this.homeError = false;
    } catch (err) {
      if (this.current(generation) && revision === this.homeRevision) {
        this.versions = [];
        this.homeError = true;
      }
    }
  }

  private awakeVisible(): boolean {
    return this.statusFetched && this.status?.botId === this.botId && this.status.computerId !== undefined
      && this.canEdit && this.status.awakeUntil !== undefined;
  }

  private repairVisible(): boolean {
    return this.statusFetched && !this.awakeVisible() && this.status?.botId === this.botId
      && this.status.state === 'error';
  }

  private repairBusy(): boolean {
    return this.status === null || computerRepairBlocked(this.status) || this.repairPending || this.statusFetching;
  }

  private confirmRepair(): void {
    const status = this.status;
    if (status === null || this.repairBusy()) return;
    this.getUIContext().showAlertDialog({
      title: t('Restore last save?'),
      message: t('The computer goes back to its last saved workspace. Unsaved work is lost.'),
      autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Restore'), fontColor: appearance.tokens().destructive, action: (): void => {
          void this.repair(computerRepairAction(status));
        } },
      ],
    });
  }

  private async repair(action: string): Promise<void> {
    if (this.repairPending || (action !== 'reset' && action !== 'recover')) return;
    const generation = this.generation;
    this.repairPending = true;
    this.repairError = '';
    try {
      if (action === 'reset') {
        await this.send('computer/reset', computerTargetBody(this.botId));
      } else if ((this.spaceId || selectedSpaceId()) !== selectedSpaceId()) {
        await this.send('computer/recover', computerTargetBody(this.botId));
      } else {
        await computerUpdates.start(this.botId, action,
          async (botId: string, step: string): Promise<ComputerUpdateView> => {
            const update = decodeComputerUpdate(await this.send(`computer/${step}`, computerTargetBody(botId)));
            if (update === null) throw new Error('Unexpected response from the server');
            return update;
          });
      }
      if (this.current(generation)) await this.loadStatus();
    } catch (err) {
      if (this.current(generation)) {
        this.repairError = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not update computer'));
      }
    } finally {
      if (this.current(generation)) this.repairPending = false;
    }
  }

  private awakeMenuChoices(): ModelMenuChoice[] {
    return awakeChoices(this.status?.awakeUntil ?? null).options.map((option: AwakeChoiceView): ModelMenuChoice => ({
      key: option.value, label: option.label,
    }));
  }

  private chooseAwake(value: string): void {
    const option = awakeChoices(this.status?.awakeUntil ?? null).options.find(
      (choice: AwakeChoiceView): boolean => choice.value === value);
    if (option !== undefined) void this.keepAwake(option.hours);
  }

  private async keepAwake(hours: number): Promise<void> {
    const computerId = this.status?.computerId;
    if (this.keepingAwake || computerId === undefined) return;
    this.keepingAwake = true;
    try {
      await this.send('computer/keepAwake', computerKeepAwakeBody(this.botId, computerId, hours));
      await this.loadStatus();
    } catch (err) {
      if (this.active) {
        this.getUIContext().showAlertDialog({ title: t('Could not change automatic sleep'), message: '', autoCancel: true });
      }
    } finally {
      this.keepingAwake = false;
    }
  }

  private homeChoices(): HomeVersionChoiceView[] {
    return homeVersionChoices(this.versions, currentLocale());
  }

  private confirmRestore(versionId: string): void {
    const savedAt = this.homeChoices().find((choice: HomeVersionChoiceView): boolean => choice.key === versionId)?.label;
    if (!savedAt) return;
    this.getUIContext().showAlertDialog({
      title: t('Restore files from {savedAt}?', { 'savedAt': savedAt }),
      message: t('The computer gets these files when it next starts. Its current files stay restorable.'),
      autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Restore'), fontColor: appearance.tokens().foreground, action: (): void => {
          void this.restore(versionId);
        } },
      ],
    });
  }

  private async restore(versionId: string): Promise<void> {
    if (this.restorePending) return;
    const generation = this.generation;
    this.restorePending = true;
    this.restoreError = '';
    try {
      const body = computerTargetBody(this.botId);
      body['versionId'] = versionId;
      await this.send('computer/restoreHomeVersion', body);
      if (this.current(generation)) await this.loadHome();
    } catch (err) {
      if (this.current(generation)) {
        this.restoreError = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not restore files'));
      }
    } finally {
      if (this.current(generation)) this.restorePending = false;
    }
  }

  build() {
    Column() {
      ModelToggleRow({
        label: t('Own computer'), value: this.computerMode === 'dedicated',
        disabled: !this.canEdit || this.access === 'selected',
        onChange: (value: boolean): void => { this.onComputerModeChange(value ? 'dedicated' : 'team'); },
      })
      if (this.awakeVisible()) {
        ModelMenuRow({
          label: awakeChoices(this.status?.awakeUntil ?? null).label,
          detail: awakeChoices(this.status?.awakeUntil ?? null).detail,
          value: awakeChoices(this.status?.awakeUntil ?? null).current,
          choices: this.awakeMenuChoices(), selected: '', disabled: this.keepingAwake,
          onSelect: (value: string): void => { this.chooseAwake(value); },
        })
      } else if (this.repairVisible()) {
        ModelSettingsRow({
          title: this.repairPending ? t('Restoring…') : t('Restore last save'),
          destructive: true, disabled: this.repairBusy(),
          onTap: (): void => { this.confirmRepair(); },
        })
      }
      if (computerRepairErrorVisible(this.repairVisible(), this.repairError)) {
        ModelSettingsRow({ title: this.repairError, destructive: true, interactive: false })
      }
      if (this.homeError) {
        ModelSettingsRow({ title: t('Could not load earlier versions'), interactive: false })
      } else if (this.homeChoices().length > 0) {
        ModelMenuRow({
          label: this.restorePending ? t('Restoring…') : t('Restore earlier version'),
          value: '', choices: this.homeChoices().map((choice: HomeVersionChoiceView): ModelMenuChoice => ({
            key: choice.key, label: choice.label,
          })), selected: '', disabled: this.restorePending,
          onSelect: (versionId: string): void => { this.confirmRestore(versionId); },
        })
      }
      if (computerRestoreErrorVisible(this.homeError, this.homeChoices().length, this.restoreError)) {
        ModelSettingsRow({ title: this.restoreError, destructive: true, interactive: false })
      }
    }
    .width('100%')
    .clip(true)
    .borderRadius(12)
  }
}
