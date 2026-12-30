// Account computer settings: account default size plus paired devices. Pairing lives in B09 and the
// Account entry in B11; this destination is directly reachable through the real navigation stack.
import { t } from '../../i18n/i18n';
import { errorText, RpcError } from '../../net/errors';
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ModelPageHeader, ModelSectionLabel, ModelSettingsRow } from '../models/ui/model-controls';
import { ComputerSizeRow, computerSizeRead } from './ComputerSizeRow';
import type { ComputerSizeSettingView } from './computer-settings-rules';
import { computerUpdates } from './computer-updates-client';
import { listUserDevices, removeUserDevice } from './user-devices';
import type { UserDeviceSummaryView } from './user-device-client';

@ComponentV2
export struct ComputersPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Local devices: UserDeviceSummaryView[] = [];
  @Local devicesLoaded: boolean = false;
  @Local cloud: ComputerSizeSettingView | null = null;
  @Local cloudLoaded: boolean = false;
  @Local refreshing: boolean = false;
  @Local loadError: string = '';
  @Local removeError: string = '';
  @Local removingId: string = '';
  @Local updatePillVisible: boolean = false;
  private active: boolean = false;
  private shownOnce: boolean = false;
  private generation: number = 0;
  private devicesRevision: number = 0;
  private cloudRevision: number = 0;
  private offUpdates: (() => void) | null = null;

  aboutToAppear(): void {
    this.active = true;
    this.updatePillVisible = computerUpdates.getSnapshot().updates.length > 0;
    this.offUpdates = computerUpdates.subscribe((): void => {
      this.updatePillVisible = computerUpdates.getSnapshot().updates.length > 0;
    });
    void this.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.generation += 1;
    this.offUpdates?.();
    this.offUpdates = null;
  }

  private onShown(): void {
    if (this.shownOnce && this.active) void this.load();
    this.shownOnce = true;
  }

  private failure(error: Object, fallback: string): string {
    return error instanceof RpcError ? errorText(error as RpcError, fallback) : fallback;
  }

  private async readDevices(): Promise<string> {
    const generation = this.generation;
    const revision = ++this.devicesRevision;
    try {
      const devices = await listUserDevices();
      if (!this.active || generation !== this.generation || revision !== this.devicesRevision) return '';
      this.devices = devices;
      this.devicesLoaded = true;
      return '';
    } catch (err) {
      return this.active && generation === this.generation
        ? this.failure(err as Object, t('Could not load')) : '';
    }
  }

  private async readCloud(): Promise<string> {
    const generation = this.generation;
    const revision = ++this.cloudRevision;
    try {
      const cloud = await computerSizeRead('account');
      if (!this.active || generation !== this.generation || revision !== this.cloudRevision) return '';
      this.cloud = cloud;
      this.cloudLoaded = true;
      return '';
    } catch (err) {
      return this.active && generation === this.generation
        ? this.failure(err as Object, t('Could not load')) : '';
    }
  }

  private async load(): Promise<void> {
    const errors = await Promise.all([this.readDevices(), this.readCloud()]);
    if (this.active) this.loadError = errors.find((message: string): boolean => message.length > 0) ?? '';
  }

  private async refresh(): Promise<void> {
    if (this.refreshing) return;
    this.refreshing = true;
    this.removeError = '';
    await this.load();
    if (this.active) this.refreshing = false;
  }

  private visibleDevices(): UserDeviceSummaryView[] {
    return this.devices.filter((device: UserDeviceSummaryView): boolean => device.deviceId !== this.removingId);
  }

  private confirmRemove(device: UserDeviceSummaryView): void {
    if (this.removingId) return;
    this.getUIContext().showAlertDialog({
      title: t('Remove {name}?', { 'name': device.name }),
      message: t('This computer will stop running bots for your account'),
      autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Remove'), fontColor: appearance.tokens().destructive, action: (): void => {
          void this.remove(device);
        } },
      ],
    });
  }

  private async remove(device: UserDeviceSummaryView): Promise<void> {
    if (this.removingId) return;
    this.removingId = device.deviceId;
    this.removeError = '';
    try {
      await removeUserDevice(device.deviceId);
      if (!this.active) return;
      // Gone even if the read that follows fails.
      this.devices = this.devices.filter((kept: UserDeviceSummaryView): boolean => kept.deviceId !== device.deviceId);
      this.loadError = await this.readDevices();
    } catch (err) {
      if (this.active) this.removeError = this.failure(err as Object, t('Could not remove'));
    } finally {
      if (this.active) this.removingId = '';
    }
  }

  @Builder
  sizeGroup() {
    if (this.cloudLoaded && this.cloud !== null) {
      Column() {
        ComputerSizeRow({
          scope: 'account', setting: this.cloud!,
          onSaved: (setting: ComputerSizeSettingView): void => { this.cloud = setting; },
        })
      }
      .width('100%')
      .clip(true)
      .borderRadius(12)
      .id('account-computer-size')
    }
  }

  @Builder
  deviceGroup() {
    if (this.devicesLoaded && this.visibleDevices().length > 0) {
      if (this.cloud !== null) ModelSectionLabel({ label: t('Your devices') })
      Column() {
        ForEach(this.visibleDevices(), (device: UserDeviceSummaryView): void => {
          ModelSettingsRow({
            title: device.name, value: device.connected ? t('Connected') : t('Offline'),
            disabled: this.removingId.length > 0,
            onTap: (): void => { this.confirmRemove(device); },
          })
        }, (device: UserDeviceSummaryView): string => device.deviceId)
      }
      .width('100%')
      .clip(true)
      .borderRadius(12)
    }
  }

  build() {
    NavDestination() {
      Column({ space: 12 }) {
        ModelPageHeader({ title: t('Computers'), onBack: (): void => { this.stack.pop(); } })
        Refresh({ refreshing: this.refreshing }) {
          Scroll() {
            Column({ space: 16 }) {
              if (!this.devicesLoaded && !this.loadError) {
                Row() {
                  LoadingProgress().width(28).height(28).color(appearance.tokens().foreground)
                }
                .width('100%')
                .height(120)
                .justifyContent(FlexAlign.Center)
                .accessibilityText(t('Loading…'))
              }
              this.sizeGroup()
              if (this.devicesLoaded && this.visibleDevices().length === 0 && this.cloudLoaded && this.cloud === null) {
                Text(t('No paired computers'))
                  .fontSize(typeScale.body.fontSize)
                  .fontColor(appearance.tokens().mutedForeground)
                  .textAlign(TextAlign.Center)
                  .width('100%')
                  .padding(32)
                  .id('no-paired-computers')
              }
              this.deviceGroup()
              if (this.removeError) {
                Text(this.removeError)
                  .fontSize(typeScale.body.fontSize)
                  .fontColor(appearance.tokens().destructive)
                  .width('100%')
                  .id('computer-remove-error')
              } else if (this.loadError) {
                Text(this.loadError)
                  .fontSize(typeScale.body.fontSize)
                  .fontColor(appearance.tokens().destructive)
                  .width('100%')
                ModelSettingsRow({ title: t('Retry'), tinted: true, onTap: (): void => { void this.load(); } })
                  .clip(true)
                  .borderRadius(12)
              }
            }
            .width('100%')
            // The account's first interactive row starts below the global update pill and can scroll clear.
            .padding({ top: this.updatePillVisible ? 64 : 0, bottom: 32 })
          }
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Off)
          .align(Alignment.Top)
        }
        .layoutWeight(1)
        .width('100%')
        .onRefreshing((): void => { void this.refresh(); })
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20, top: 12 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
    .onShown((): void => { this.onShown(); })
  }
}
