// NewOrganizationPage (B13, mobile app/new-organization.tsx): a name creates the organization and
// opens it. The organization belongs to the account, so it is opened even when this page was closed
// meanwhile; when it cannot be opened the person is told and returns to the inbox.
import { currentSessionGeneration } from '../../net/session';
import { appearance } from '../../uikit/theme';
import { ActionButton, ErrorText, Field } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { ModelPageHeader } from '../models/ui/model-controls';
import { SaveController } from '../../query/save-controller';
import type { SaveSend } from '../../query/save-controller';
import { RpcError } from '../../net/errors';
import { decodeCreatedOrganization } from '../../contract/decode-organizations';
import type { OrganizationView } from '../../contract/decode-organizations';
import { organizationStore } from '../../stores/organization-store';
import { organizationNameBody } from './organization-rules';

@ComponentV2
export struct NewOrganizationPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Local name: string = '';
  @Local creation: SaveController = new SaveController({
    save: async (input: Record<string, Object>, send: SaveSend): Promise<void> => {
      const session = currentSessionGeneration();
      const created = decodeCreatedOrganization(await send('organizations/create', input));
      if (session !== currentSessionGeneration()) return;
      if (created === null) throw new RpcError('Unexpected response from the server');
      const target: OrganizationView = {
        id: created.id,
        name: created.name,
        defaultSpaceId: created.defaultSpaceId,
        spaceIds: [created.defaultSpaceId],
        pausedSpaceIds: [],
        canManage: true,
        role: 'owner',
        memberCount: 1,
      };
      if (!(await organizationStore.switchTo(target))) {
        if (session !== currentSessionGeneration()) return;
        this.couldNotOpen();
      }
      // The inbox under this page now belongs to the new organization; the old stack must not cover it.
      this.stack.clear();
    },
  });

  private couldNotOpen(): void {
    this.getUIContext().showAlertDialog({
      title: t('Could not switch spaces'), message: t('Try again.'), autoCancel: true,
      buttons: [
        { value: t('OK'), fontColor: appearance.tokens().foreground, action: (): void => {} },
      ],
    });
  }

  private createNow(): void {
    const name = this.name.trim();
    if (name) void this.creation.run(organizationNameBody(name));
  }

  build() {
    NavDestination() {
      Column({ space: 18 }) {
        ModelPageHeader({
          title: t('Create organization'),
          onBack: (): void => { this.stack.pop(); },
        })
        Column({ space: 18 }) {
          Field({
            label: t('Name'),
            placeholder: t('Name'),
            value: this.name,
            maxLength: 60,
            disabled: this.creation.pending,
            onChange: (value: string): void => { this.name = value; },
            onSubmit: (): void => { this.createNow(); },
          })
          ErrorText({ message: this.creation.error })
          ActionButton({
            label: this.creation.pending ? t('Creating…') : t('Create'),
            busy: this.creation.pending,
            disabled: this.name.trim().length === 0,
            onTap: (): void => { this.createNow(); },
          })
        }
        .width('100%')
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20, top: 12, bottom: 24 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
