import { appearance } from '../../uikit/theme';
import { ActionButton, ErrorText, Field } from '../../uikit/controls';
import { ModelPageHeader } from '../models/ui/model-controls';
import { t } from '../../i18n/i18n';
import { rpc } from '../../net/rpc';
import { RpcError, errorText } from '../../net/errors';
import { hapticSuccess } from '../settings/device/haptics';
import { selectedSpaceId } from '../../net/session';
import { app } from '../../app/app-state';
import { spaceSwitcher } from './space-switch-controller';
import { decodeCreatedSpaceId } from '../inbox/inbox-decode';

@ComponentV2
export struct NewSpacePage {
  @Param stack: NavPathStack = new NavPathStack();
  @Local name: string = '';
  @Local pending: boolean = false;
  @Local error: string = '';

  private createBody(name: string): Record<string, Object> {
    const body: Record<string, Object> = {};
    body['name'] = name;
    return body;
  }

  private async save(): Promise<void> {
    const name = this.name.trim();
    if (!name || this.pending) return;
    this.pending = true;
    this.error = '';
    try {
      const id = decodeCreatedSpaceId(await rpc('spaces/create', this.createBody(name)));
      if (!id) throw new Error(t('Could not create space'));
      // The server returns the real Space, then the same verified switch used by the inbox opens it.
      if (selectedSpaceId() !== id && !await spaceSwitcher.switchTo(id)) {
        this.getUIContext().showAlertDialog({ title: t('Space created'),
          message: t('It could not be opened. Try again from the sidebar.'),
          primaryButton: { value: t('OK'), action: (): void => { this.stack.clear(); } } });
        return;
      }
      await app.loadMe();
      hapticSuccess();
      this.stack.clear();
    } catch (err) {
      this.error = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not create space'));
    } finally {
      this.pending = false;
    }
  }

  build() {
    NavDestination() {
      Column({ space: 16 }) {
        ModelPageHeader({ title: t('New private space'), onBack: (): void => { this.stack.pop(); } })
        Column({ space: 16 }) {
          Field({ label: t('Name'), placeholder: t('Customer support'), value: this.name, maxLength: 60,
            onChange: (value: string): void => { this.name = value; },
            onSubmit: (): void => { void this.save(); } })
          ErrorText({ message: this.error })
          ActionButton({ label: this.pending ? t('Creating…') : t('Create space'),
            disabled: !this.name.trim() || this.pending, busy: this.pending,
            onTap: (): void => { void this.save(); } })
        }
        .width('100%').padding({ left: 16, right: 16 }).alignItems(HorizontalAlign.Start)
      }
      .width('100%').height('100%').padding({ left: 8, right: 8, top: 8 })
        .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
  }
}
