// Inline connected-app detail: accounts, owner choice, reconnect/removal and app tool permissions.
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../../uikit/controls';
import { t } from '../../../i18n/i18n';
import type { AppPermissionToolView, ConnectionCatalogItemView, ConnectionView } from '../../../contract/decode-integrations';
import { ModelMenuRow, ModelPageHeader, ModelSectionLabel } from '../../models/ui/model-controls';
import type { ModelMenuChoice } from '../../models/ui/model-controls';
import { ConnectorIcon, IntegrationCompactButton } from '../catalog/integration-controls';
import { ToolPermissions } from '../permissions/ToolPermissions';

@ComponentV2
struct IntegrationAccountRow {
  @Param row: ConnectionView = {
    id: '', connectorId: '', provider: '', displayName: '', status: '', organization: false, manageable: true, chatApp: false,
  };
  @Param disabled: boolean = false;
  @Local label: string = '';
  @Event onRename: (row: ConnectionView, label: string) => void = (_row: ConnectionView, _label: string): void => {};
  @Event onReconnect: (row: ConnectionView) => void = (_row: ConnectionView): void => {};
  @Event onRemove: (row: ConnectionView) => void = (_row: ConnectionView): void => {};

  aboutToAppear(): void {
    this.label = this.row.displayName;
  }

  build() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        if (this.row.manageable) {
          TextInput({ text: this.label, placeholder: t('Account label') })
            .height(44)
            .fontSize(typeScale.body.fontSize)
            .fontColor(appearance.tokens().foreground)
            .backgroundColor(appearance.tokens().secondary)
            .borderRadius(10)
            .padding({ left: 10, right: 10 })
            .maxLength(80)
            .layoutWeight(1)
            .enabled(!this.disabled)
            .accessibilityText(t('Account label'))
            .onChange((value: string): void => { this.label = value; })
            .onBlur((): void => { this.onRename(this.row, this.label); })
        } else {
          Text(this.row.displayName)
            .fontSize(typeScale.body.fontSize)
            .fontColor(appearance.tokens().foreground)
            .layoutWeight(1)
        }
        if (this.row.organization && this.row.status !== 'connected') {
          if (this.row.manageable) {
            IntegrationCompactButton({ label: t('Reconnect'), disabled: this.disabled, onTap: (): void => { this.onReconnect(this.row); } })
          } else {
            Text(t('Needs sign-in'))
              .fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().mutedForeground)
          }
        }
        if (this.row.manageable) {
          IntegrationCompactButton({ label: t('Remove'), destructive: true, disabled: this.disabled, onTap: (): void => { this.onRemove(this.row); } })
        }
      }
      .width('100%')
      if (this.row.organization) {
        Text(t('Organization'))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .width('100%')
      }
    }
    .width('100%')
    .padding(12)
    .backgroundColor(appearance.tokens().card)
  }
}

@ComponentV2
export struct IntegrationDetail {
  @Param item: ConnectionCatalogItemView = {
    connectorId: '', slug: '', name: '', description: '', logo: null, connected: false, noAuth: false, chatApp: false,
  };
  @Param accounts: ConnectionView[] = [];
  @Param organizationName: string = '';
  @Param tools: AppPermissionToolView[] = [];
  @Param toolsLoading: boolean = false;
  @Param toolsFailed: string = '';
  @Param busy: boolean = false;
  @Param chatBotAvailable: boolean = false;
  @Param spaceId: string = '';
  @Local owner: string = 'me';
  @Event onBack: () => void = (): void => {};
  @Event onConnect: (target: string, reconnectId: string) => void = (_target: string, _reconnectId: string): void => {};
  @Event onRename: (row: ConnectionView, label: string) => void = (_row: ConnectionView, _label: string): void => {};
  @Event onRemove: (row: ConnectionView) => void = (_row: ConnectionView): void => {};
  @Event onUninstall: () => void = (): void => {};
  @Event onRetryTools: () => void = (): void => {};
  @Event onOpenChatApp: () => void = (): void => {};

  private shared(): boolean {
    return this.accounts.some((row: ConnectionView): boolean => row.organization);
  }

  private adding(): boolean {
    return this.accounts.length === 0 && !this.item.connected;
  }

  private organizationValues(): Record<string, string | number> {
    const values: Record<string, string | number> = {};
    values['name'] = this.organizationName;
    return values;
  }

  private chatValues(): Record<string, string | number> {
    const values: Record<string, string | number> = {};
    values['name'] = this.item.name;
    return values;
  }

  private ownerLabel(): string {
    return this.owner === 'organization' ? t('Everyone in {name} Organization', this.organizationValues()) : t('Just me');
  }

  private ownerChoices(): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [{ key: 'me', label: t('Just me') }];
    choices.push({ key: 'organization', label: t('Everyone in {name} Organization', this.organizationValues()) });
    return choices;
  }

  build() {
    Column({ space: 16 }) {
      ModelPageHeader({
        title: this.item.name,
        actionLabel: !this.shared() && !this.adding() ? t('Uninstall') : '',
        actionEnabled: !this.busy,
        onBack: this.onBack,
        onAction: this.onUninstall,
      })
      Row({ space: 12 }) {
        ConnectorIcon({ logo: this.item.logo ?? '', name: this.item.name })
        Text(this.item.description)
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .maxLines(2)
          .layoutWeight(1)
      }
      .width('100%')
      if (this.accounts.length) ModelSectionLabel({ label: t('Accounts') })
      ForEach(this.accounts, (row: ConnectionView): void => {
        IntegrationAccountRow({
          row: row, disabled: this.busy, onRename: this.onRename, onRemove: this.onRemove,
          onReconnect: (account: ConnectionView): void => { this.onConnect('organization', account.id); },
        })
      }, (row: ConnectionView): string => row.id)
      if (this.organizationName) {
        ModelMenuRow({
          label: t('Available to'), value: this.ownerLabel(),
          choices: this.ownerChoices(), selected: this.owner, disabled: this.busy,
          onSelect: (key: string): void => { this.owner = key; },
        })
      }
      ActionButton({
        label: this.busy ? t('Working…') : this.adding() ? t('Connect') : t('Add another'),
        kind: 'secondary', busy: this.busy,
        onTap: (): void => { this.onConnect(this.organizationName ? this.owner : 'me', ''); },
      })
      if (this.accounts.some((row: ConnectionView): boolean => row.status === 'pending')) {
        Text(this.organizationName
          ? t('Finish connecting in the browser. If the connection stays pending, select Reconnect.')
          : t('Finish connecting in the browser, then refresh this page.'))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .width('100%')
      }
      if (this.toolsFailed) {
        ErrorText({ message: this.toolsFailed })
        IntegrationCompactButton({ label: t('Retry'), onTap: this.onRetryTools })
      } else if (this.toolsLoading) {
        LoadingProgress().width(24).height(24).color(appearance.tokens().foreground)
      } else if (this.tools.length) {
        ToolPermissions({ tools: this.tools, slug: this.item.slug, spaceId: this.spaceId })
      }
      if (this.item.chatApp && this.chatBotAvailable) {
        Text(t('Chat from {name}', this.chatValues()))
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().link)
          .constraintSize({ minHeight: 44 })
          .accessibilityText(t('Chat from {name}', this.chatValues()))
          .onClick((): void => { this.onOpenChatApp(); })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
