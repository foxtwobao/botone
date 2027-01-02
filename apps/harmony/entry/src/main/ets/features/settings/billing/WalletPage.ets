// B10: the payment wallet (mobile wallet.tsx): the provider the account's bots spend from. A
// connect starts a sign-in the person finishes on the provider's page; back in the app the
// status is read again instead of asking on a timer.
import { appearance } from '../../../uikit/theme';
import { ActionButton, ErrorText } from '../../../uikit/controls';
import { ModelPageHeader, ModelSettingsRow } from '../../models/ui/model-controls';
import { t } from '../../../i18n/i18n';
import { app } from '../../../app/app-state';
import { RpcError, errorText } from '../../../net/errors';
import { refreshAccount } from '../account-preferences';
import { walletConnect, walletDisconnect, walletStatus } from './billing-actions';
import type { PaymentWalletView } from '../../../contract/decode-settings';

@ComponentV2
export struct WalletPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Local status: PaymentWalletView | null = null;
  @Local loadError: string = '';
  @Local pending: boolean = false;
  @Local error: string = '';
  private generation: number = 0;

  aboutToAppear(): void {
    void refreshAccount().catch((): void => {});
    void this.read();
  }

  private async read(): Promise<void> {
    const generation: number = ++this.generation;
    this.loadError = '';
    try {
      const status: PaymentWalletView = await walletStatus();
      if (generation === this.generation) {
        this.status = status;
      }
    } catch (err) {
      if (generation === this.generation) {
        this.loadError = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not load wallet'));
      }
    }
  }

  private async change(work: () => Promise<PaymentWalletView>, openSignIn: boolean): Promise<void> {
    if (this.pending) {
      return;
    }
    this.pending = true;
    this.error = '';
    try {
      this.status = await work();
      if (openSignIn && this.status.status === 'connecting') {
        void app.openExternal(this.status.verificationUrl);
      }
    } catch (err) {
      this.error = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not update wallet'));
    } finally {
      this.pending = false;
    }
  }

  private askDisconnect(): void {
    const name: string = app.me?.paymentWalletProvider?.name ?? '';
    this.getUIContext().showAlertDialog({
      title: t('Disconnect {name}?', { 'name': name }),
      message: '',
      autoCancel: true,
      alignment: DialogAlignment.Center,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        {
          value: t('Disconnect'), fontColor: appearance.tokens().destructive,
          action: (): void => { void this.change((): Promise<PaymentWalletView> => walletDisconnect(), false); },
        },
      ],
    });
  }

  build() {
    NavDestination() {
      Column() {
        ModelPageHeader({
          title: t('Wallet'),
          onBack: (): void => { this.stack.pop(); },
        })
        Scroll() {
          Column({ space: 16 }) {
            if (this.status !== null && app.me?.paymentWalletProvider != null) {
              Column() {
                if (this.status.status === 'disconnected') {
                  ModelSettingsRow({
                    title: t('Connect {name}', { 'name': app.me!.paymentWalletProvider!.name }), chevron: true,
                    disabled: this.pending,
                    onTap: (): void => { void this.change((): Promise<PaymentWalletView> => walletConnect(), true); },
                  })
                } else {
                  ModelSettingsRow({
                    title: app.me!.paymentWalletProvider!.name, interactive: false,
                    value: this.status.status === 'connecting' ? this.status.userCode : '',
                  })
                }
                if (this.status.status === 'connecting') {
                  ModelSettingsRow({
                    title: t('Open'), chevron: true, disabled: this.pending,
                    onTap: (): void => { void app.openExternal(this.status!.verificationUrl); },
                  })
                  ModelSettingsRow({
                    title: t('Cancel'), disabled: this.pending,
                    onTap: (): void => { void this.change((): Promise<PaymentWalletView> => walletDisconnect(), false); },
                  })
                }
                if (this.status.status === 'connected') {
                  ModelSettingsRow({
                    title: t('Disconnect'), destructive: true, disabled: this.pending,
                    onTap: (): void => { this.askDisconnect(); },
                  })
                }
              }
              .width('100%')
              .backgroundColor(appearance.tokens().card)
              .borderRadius(12)
            }
            ErrorText({ message: this.loadError })
            if (this.loadError) {
              ActionButton({
                label: t('Try again'), kind: 'secondary',
                onTap: (): void => { void this.read(); },
              })
            }
            ErrorText({ message: this.error })
          }
          .width('100%')
          .padding({ left: 20, right: 20, bottom: 24 })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
    // Back from the provider's sign-in page: read whether it finished.
    .onShown((): void => {
      if (this.status?.status === 'connecting') {
        void this.read();
      }
    })
  }
}
