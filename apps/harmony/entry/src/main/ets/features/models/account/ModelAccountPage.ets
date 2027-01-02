// Hosted model account: authorization, recovery, protocol, balance, managed roles and model limits.
import { appearance } from '../../../uikit/theme';
import { ActionButton, ErrorText } from '../../../uikit/controls';
import { t } from '../../../i18n/i18n';
import { app } from '../../../app/app-state';
import { foreground } from '../../../realtime/foreground';
import { modelAccountStore } from '../../../stores/model-account-store';
import { modelConnectionsStore } from '../../../stores/model-connections-store';
import { modelsPageStore } from '../../../stores/models-page-store';
import type { ModelCredentialView } from '../../../contract/decode-models';
import { ModelMenuRow, ModelPageHeader, ModelSecondaryText, ModelSettingsRow,
  ModelSectionLabel } from '../ui/model-controls';
import type { ModelMenuChoice } from '../ui/model-controls';
import { ModelRoleSection } from '../roles/ModelRoleSection';
import { ModelBotsSection } from '../roles/ModelBotsSection';
import { AccountModelLimitsSection } from './AccountModelLimitsSection';
import { modelAccountCanConnect, modelAccountConnectAction, modelAccountIdentityUnavailable,
  modelAccountMessage, modelAccountNeedsSetup } from './model-account-rules';
import { resolveModelAccountNavigation, safeModelAccountExternalUrl } from './model-account-protocol';
import { openExternalLink } from '../../chat/external-link';
import type { ModelAccountStatusView } from './model-account-protocol';
import { IntegrationOAuthSheet } from '../../integrations/oauth/oauth-web-sheet';
import { openAuthSession, ssoStackOf } from '../../signin/sso-session';
import { AccountAuthorizationReturn } from './account-authorization-recovery';

@ComponentV2
export struct ModelAccountPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param spaceId: string = '';
  @Param modelAccountError: string = '';
  @Local authorizationOpen: boolean = false;
  private active: boolean = false;
  private shownOnce: boolean = false;
  private unwatchForeground: (() => void) | null = null;
  private unwatchStatus: (() => void) | null = null;
  private authorizationReturn: AccountAuthorizationReturn | null = null;

  aboutToAppear(): void {
    this.active = true;
    modelAccountStore.begin(this.spaceId, this.modelAccountError);
    this.authorizationReturn = new AccountAuthorizationReturn({
      canGoBack: (): boolean => this.stack.size() > 0,
      back: (): void => { this.stack.pop(); },
      home: (): void => { this.stack.clear(); },
    });
    this.unwatchStatus = modelAccountStore.subscribeStatus((status: ModelAccountStatusView): void => {
      if (this.active) this.authorizationReturn?.apply(status);
    });
    modelConnectionsStore.reset(this.spaceId);
    modelsPageStore.configure(this.spaceId);
    this.unwatchForeground = foreground.subscribe((isForeground: boolean): void => {
      if (isForeground && this.active) void this.load();
    });
    void this.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.unwatchStatus?.();
    this.unwatchStatus = null;
    this.authorizationReturn = null;
    this.unwatchForeground?.();
    this.unwatchForeground = null;
    modelAccountStore.end();
    modelConnectionsStore.cancelInFlight();
  }

  private onShown(): void {
    if (this.shownOnce && this.active) void this.load();
    this.shownOnce = true;
  }

  private async load(): Promise<void> {
    await modelAccountStore.load();
    if (this.active && modelAccountStore.status?.connected === true) await modelsPageStore.load();
  }

  private async changed(): Promise<void> {
    if (!this.active) return;
    await modelsPageStore.load();
    void app.loadMe();
  }

  private status(): ModelAccountStatusView | null {
    return modelAccountStore.viewStatus();
  }

  private serviceName(): string {
    return modelAccountStore.config?.serviceName ?? t('model service');
  }

  private authorizationTitle(): string {
    if (modelAccountStore.config?.serviceName) {
      const values: Record<string, string | number> = {};
      values['serviceName'] = this.serviceName();
      return t('Authorize access to {serviceName} models', values);
    }
    return t('Authorize model service');
  }

  private disclosure(): string {
    const values: Record<string, string | number> = {};
    values['serviceName'] = this.serviceName();
    return t('After authorization, this app will use your {serviceName} account to call models. Model usage is charged to your {serviceName} account balance.', values);
  }

  private message(): string {
    return modelAccountMessage(this.status(), modelAccountStore.error, modelAccountStore.identityError);
  }

  private setup(): boolean {
    return modelAccountNeedsSetup(this.status(), modelAccountStore.error);
  }

  private footer(): string {
    const message = this.message();
    if (this.status() === null) return modelAccountStore.error ? t('Model account unavailable') : '';
    if (!this.setup()) return message ? t(message) : '';
    return [this.disclosure(), message ? t(message) : '', t('You will return to the app after authorization.')]
      .filter((part: string): boolean => !!part).join('\n');
  }

  private showAccount(): boolean {
    return !this.spaceId || this.status()?.connected !== true || this.status()?.recovery !== undefined;
  }

  private connectLabel(): string {
    const status = this.status();
    if (modelAccountStore.busy) return t('Authorizing…');
    if (modelAccountStore.error === 'authorization_required'
      || status?.recovery === 'authorization_required') return t('Authorize again');
    if (status?.recovery === 'authorization_unknown' || modelAccountStore.error === 'result_unknown') {
      return t('Retry');
    }
    if (status?.recovery === 'authorization_pending') return t('Authorize again');
    return t('Agree and authorize');
  }

  private ssoLabel(): string {
    const values: Record<string, string | number> = {};
    values['name'] = 'SSO';
    return t('Continue with {name}', values);
  }

  private protocolChoices(): ModelMenuChoice[] {
    return [
      { key: 'chat-completions', label: 'Chat Completions' },
      { key: 'responses', label: 'Responses' },
    ];
  }

  private protocolLabel(): string {
    return this.status()?.apiProtocol === 'responses' ? 'Responses' : 'Chat Completions';
  }

  private managedCredential(): ModelCredentialView | null {
    const id = this.status()?.credentialId;
    if (!id) return null;
    return modelConnectionsStore.credentials.find((entry: ModelCredentialView): boolean => entry.id === id) ?? null;
  }

  private async connect(): Promise<void> {
    const target = await modelAccountStore.connect();
    if (target) this.authorizationOpen = true;
    else await this.changed();
  }

  private async runConnectAction(): Promise<void> {
    if (modelAccountConnectAction(this.status()) === 'refresh') {
      await modelAccountStore.refresh();
      await this.changed();
    } else {
      await this.connect();
    }
  }

  private async identity(): Promise<void> {
    const linked = await modelAccountStore.identity((target: string, stateCookie: string): Promise<string | null> =>
      openAuthSession(ssoStackOf(this.stack), target, stateCookie, 'account'));
    if (linked) await this.changed();
  }

  /** The provider's own page, behind the same untrusted-site prompt as a chat link (B10). */
  private openExternal(target: string): void {
    if (!safeModelAccountExternalUrl(target)) return;
    openExternalLink(this.getUIContext(), target, (): void => {
      this.getUIContext().showAlertDialog({
        title: t('Could not continue'), message: '',
        confirm: { value: t('OK'), action: (): void => {} },
      });
    });
  }

  private confirmDisconnect(): void {
    const buttons: AlertDialogButtonOptions[] = [
      { value: t('Cancel'), action: (): void => {} },
      { value: t('Disconnect'), fontColor: appearance.tokens().destructive,
        action: (): void => { void modelAccountStore.revoke().then((): Promise<void> => this.changed()); } },
    ];
    this.getUIContext().showAlertDialog({
      title: t('Disconnect model account?'),
      message: t('This removes the connection from every space.'),
      autoCancel: true,
      buttons: buttons,
    });
  }

  @Builder
  authorizationSheet() {
    IntegrationOAuthSheet({
      authorizationUrl: modelAccountStore.authorizationUrl,
      callbackHost: 'model-authorization',
      onCallback: (target: string): void => {
        this.authorizationOpen = false;
        void modelAccountStore.completeAuthorization(target).then((): Promise<void> => this.changed());
      },
      onCancel: (): void => {
        this.authorizationOpen = false;
        modelAccountStore.cancelAuthorization();
      },
    })
  }

  @Builder
  accountCard() {
    Column({ space: 6 }) {
      ModelSectionLabel({ label: this.setup() ? this.authorizationTitle() : t('Model account') })
      Column() {
        if (this.status() === null) {
          if (modelAccountStore.error) {
            ModelSettingsRow({ title: t('Retry'), onTap: (): void => { void this.load(); } })
          } else {
            ModelSettingsRow({ title: t('Checking authorization…'), disabled: true })
          }
        } else {
          if (!this.setup() && this.status()?.connected === true && !this.message()) {
            ModelSettingsRow({ title: t('Connected') })
          }
          if (modelAccountIdentityUnavailable(this.status(), modelAccountStore.error)) {
            ModelSettingsRow({ title: this.ssoLabel(), tinted: true,
              disabled: modelAccountStore.busy,
              onTap: (): void => { void this.identity(); } })
          }
          if (modelAccountCanConnect(this.status(), modelAccountStore.error)) {
            ModelSettingsRow({ title: this.connectLabel(), tinted: true, disabled: modelAccountStore.busy,
              onTap: (): void => { void this.runConnectAction(); } })
          }
          if (this.status()?.recovery === 'authorization_pending') {
            ModelSettingsRow({ title: t('Refresh status'), disabled: modelAccountStore.busy,
              onTap: (): void => { void modelAccountStore.refresh().then((): Promise<void> => this.changed()); } })
          }
          if (!this.setup() && this.status()?.connected === true) {
            ModelSettingsRow({ title: t('Refresh models'), disabled: modelAccountStore.busy,
              onTap: (): void => {
                void modelAccountStore.refreshModels().then((): Promise<void> => this.changed());
              } })
          }
          if (this.status()?.recovery === 'revocation_unknown') {
            ModelSettingsRow({ title: t('Retry disconnect'), destructive: true, disabled: modelAccountStore.busy,
              onTap: (): void => { void modelAccountStore.revoke().then((): Promise<void> => this.changed()); } })
          }
          if (!this.setup() && this.status()?.connected === true) {
            ModelMenuRow({ label: t('API protocol'), value: this.protocolLabel(), choices: this.protocolChoices(),
              selected: this.status()?.apiProtocol ?? 'chat-completions', disabled: modelAccountStore.busy,
              onSelect: (protocol: string): void => {
                void modelAccountStore.setProtocol(protocol).then((): Promise<void> => this.changed());
              } })
          }
          if (!this.setup()) {
            ModelSettingsRow({ title: t('Refresh balance'), value: modelAccountStore.balance,
              disabled: modelAccountStore.busy,
              onTap: (): void => { void modelAccountStore.refresh(); } })
          }
          if (!this.setup() && resolveModelAccountNavigation(modelAccountStore.config!) !== null) {
            ModelSettingsRow({ title: t('Home'), chevron: true,
              onTap: (): void => {
                const target = resolveModelAccountNavigation(modelAccountStore.config!);
                if (target !== null) this.openExternal(target.homeUrl);
              } })
            ModelSettingsRow({ title: t('Recharge'), chevron: true,
              onTap: (): void => {
                const target = resolveModelAccountNavigation(modelAccountStore.config!);
                if (target !== null) this.openExternal(target.rechargeUrl);
              } })
          }
          if (!this.setup() && this.status()?.connected === true) {
            ModelSettingsRow({ title: t('Disconnect'), destructive: true, disabled: modelAccountStore.busy,
              onTap: (): void => { this.confirmDisconnect(); } })
          }
        }
      }.width('100%').clip(true).borderRadius(12)
      ModelSecondaryText({ text: this.footer() })
    }.width('100%')
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 20 }) {
          ModelPageHeader({ title: t('Models'), onBack: (): void => { this.stack.pop(); } })
          if (modelAccountStore.loading && modelAccountStore.config === null) {
            Row() { LoadingProgress().width(28).height(28).color(appearance.tokens().foreground) }
              .width('100%').justifyContent(FlexAlign.Center).padding(30)
          }
          if (modelAccountStore.loaded && modelAccountStore.config === null && modelAccountStore.error) {
            ModelSectionLabel({ label: t('Model account') })
            Column() {
              ModelSettingsRow({ title: t('Model account unavailable') })
              ModelSettingsRow({ title: t('Retry'), onTap: (): void => { void this.load(); } })
            }.width('100%').clip(true).borderRadius(12)
          }
          if (modelAccountStore.loaded && modelAccountStore.config?.enabled === false) {
            ModelSectionLabel({ label: t('Model account') })
            ModelSettingsRow({ title: t('Model account unavailable') })
          }
          if (modelAccountStore.config?.enabled === true && this.showAccount()) this.accountCard()
          if (modelAccountStore.status?.connected === true && !modelsPageStore.loaded) {
            Row() { LoadingProgress().width(28).height(28).color(appearance.tokens().foreground) }
              .width('100%').justifyContent(FlexAlign.Center).padding(30)
          }
          if (modelAccountStore.status?.connected === true && modelsPageStore.loaded
            && modelsPageStore.me !== null) {
            ModelRoleSection({ stack: this.stack, role: 'main', title: t('Main model'),
              defaultLabel: t('Choose a model'), accountCredentialId: this.status()?.credentialId ?? '' })
            if (modelsPageStore.me?.needsModel !== true) ModelBotsSection()
            ModelRoleSection({ stack: this.stack, role: 'approval', title: t('Approval model'),
              defaultLabel: t('Choose a model'), accountCredentialId: this.status()?.credentialId ?? '' })
            if (!this.spaceId && this.managedCredential() !== null && !this.status()?.recovery) {
              AccountModelLimitsSection({ credential: this.managedCredential(),
                onSaved: (): void => { void this.changed(); } })
            }
          }
          ErrorText({ message: modelsPageStore.error })
          if (modelsPageStore.error) {
            ActionButton({ label: t('Retry'), kind: 'secondary',
              onTap: (): void => { void modelsPageStore.load(); } })
          }
        }.width('100%').padding(20)
      }.width('100%').height('100%').backgroundColor(appearance.tokens().background)
        .align(Alignment.Top).scrollBar(BarState.Off)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
    .onShown((): void => { this.onShown(); })
    .bindSheet(this.authorizationOpen, this.authorizationSheet(), {
      height: SheetSize.LARGE, showClose: true,
      onWillDismiss: (action: DismissSheetAction): void => {
        if (this.authorizationOpen) modelAccountStore.cancelAuthorization();
        this.authorizationOpen = false;
        action.dismiss();
      },
    })
  }
}
