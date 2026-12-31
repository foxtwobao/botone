// OrganizationRow (B13, mobile account.tsx's OrganizationRowMenu): the account's organization on
// the Settings screen. A tap opens a menu that switches organization (once there is a second one),
// starts a new one, or opens the active one's settings. It stays hidden until the server's list
// answers, so a server without organizations shows no organization control.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { t } from '../../i18n/i18n';
import type { ThreadRoute } from '../chat/thread-route';
import type { OrganizationView } from '../../contract/decode-organizations';
import { organizationStore } from '../../stores/organization-store';
import { hasMultipleOrganizations } from './organization-rules';

@ComponentV2
export struct OrganizationRow {
  @Param stack: NavPathStack = new NavPathStack();
  @Local organizations: OrganizationView[] = [];
  @Local active: OrganizationView | null = null;
  @Local shown: boolean = false;
  @Local switching: boolean = false;
  /** The menu lists the organizations to switch between only once there is a second one. */
  @Local multiple: boolean = false;
  private offStore: (() => void) | null = null;

  aboutToAppear(): void {
    this.offStore = organizationStore.subscribe((): void => { this.sync(); });
    this.sync();
    void organizationStore.refresh();
  }

  aboutToDisappear(): void {
    this.offStore?.();
    this.offStore = null;
  }

  /** The list and the active organization, mirrored from the store so the row follows its signals. */
  private sync(): void {
    this.organizations = organizationStore.list?.organizations ?? [];
    this.active = organizationStore.active();
    this.shown = organizationStore.list !== null;
    this.switching = organizationStore.switching;
    this.multiple = hasMultipleOrganizations(organizationStore.list);
  }

  /** Opens the organization where this device last left it; a completed switch leaves no old page in front. */
  private switchTo(target: OrganizationView): void {
    void organizationStore.switchTo(target).then((switched: boolean): void => {
      if (this.offStore === null) return;
      if (switched) {
        this.stack.clear();
        return;
      }
      this.getUIContext().showAlertDialog({
        title: t('Could not switch spaces'), message: t('Try again.'), autoCancel: true,
        buttons: [
          { value: t('OK'), fontColor: appearance.tokens().foreground, action: (): void => {} },
        ],
      });
    });
  }

  private open(destination: string): void {
    const route: ThreadRoute = { botId: '', groupId: '', title: '' };
    this.stack.pushPathByName(destination, route);
  }

  private accessibility(): string {
    return `${t('Organization')}, ${this.active?.name ?? ''}`;
  }

  @Builder
  menu() {
    Menu() {
      if (this.multiple) {
        ForEach(this.organizations, (organization: OrganizationView): void => {
          MenuItem({ content: organization.name })
            .selected(organization.id === this.active?.id)
            .selectIcon(true)
            .contentFontColor(organization.id !== this.active?.id && organization.hasUnread
              ? appearance.tokens().unread : appearance.tokens().foreground)
            .onClick((): void => {
              if (organization.id !== this.active?.id) this.switchTo(organization);
            })
        }, (organization: OrganizationView): string => JSON.stringify(organization))
      }
      MenuItem({ content: t('New organization') })
        .contentFontColor(appearance.tokens().foreground)
        .onClick((): void => { this.open('newOrganization'); })
      MenuItem({ content: t('Organization settings') })
        .contentFontColor(appearance.tokens().foreground)
        .onClick((): void => { this.open('organization'); })
    }
  }

  build() {
    if (this.shown) {
      Row() {
        Text(t('Organization'))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
        Blank()
        Text(this.active?.name ?? '')
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().foreground)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '50%' })
        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize('16vp')
          .fontColor([appearance.tokens().mutedForeground])
          .margin({ left: 6 })
      }
      .width('100%')
      .constraintSize({ minHeight: 44 })
      .padding({ top: 12, bottom: 12 })
      .accessibilityText(this.accessibility())
      .enabled(!this.switching)
      .bindMenu(this.menu)
    }
  }
}
