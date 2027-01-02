import { appearance } from '../../uikit/theme';
import { ActionButton, ErrorText, Field } from '../../uikit/controls';
import { ModelMenuRow, ModelPageHeader } from '../models/ui/model-controls';
import type { ModelMenuChoice } from '../models/ui/model-controls';
import { t } from '../../i18n/i18n';
import { rpc } from '../../net/rpc';
import { RpcError, errorText } from '../../net/errors';
import { hapticSuccess } from '../settings/device/haptics';
import { selectedSpaceId } from '../../net/session';
import { decodeInboxSpaces } from './inbox-decode';
import type { InboxSpaceView } from './inbox-organization';
import { InboxActions } from './inbox-actions';
import type { ThreadRoute } from '../chat/thread-route';

@ComponentV2
export struct NewSectionPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param route: ThreadRoute | null = null;
  @Local spaces: InboxSpaceView[] = [];
  @Local spaceId: string = '';
  @Local name: string = '';
  @Local pending: boolean = false;
  @Local error: string = '';
  private actions: InboxActions = new InboxActions();

  aboutToAppear(): void {
    this.spaceId = this.route?.spaceId ?? selectedSpaceId();
    this.name = this.route?.renameSectionId ? this.route.title : '';
    void this.load();
  }

  private async load(): Promise<void> {
    try {
      const spaces = decodeInboxSpaces(await rpc('spaces/list', {}));
      if (spaces === null || !spaces.some((space: InboxSpaceView): boolean => space.id === this.spaceId)) {
        throw new Error(t('Could not load spaces'));
      }
      this.spaces = spaces;
    } catch (err) {
      this.error = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not load spaces'));
    }
  }

  private choose(id: string): void {
    this.spaceId = id;
    this.error = '';
  }

  private async save(): Promise<void> {
    const name = this.name.trim();
    if (!name || !this.spaceId || this.spaces.length === 0 || this.pending) return;
    this.pending = true;
    this.error = '';
    try {
      const result = this.route?.renameSectionId
        ? await this.actions.renameSection(this.spaceId, this.route.renameSectionId, name)
        : await this.actions.createSection(this.spaceId, name,
          this.route?.botId ? 'bot' : (this.route?.groupId ? 'group' : undefined),
          this.route?.botId || this.route?.groupId || undefined);
      if (result) {
        hapticSuccess();
        this.stack.pop();
      }
      else this.error = this.actions.error || t('Could not create section');
    } catch (err) {
      this.error = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not create section'));
    } finally {
      this.pending = false;
    }
  }

  build() {
    NavDestination() {
      Column({ space: 16 }) {
        ModelPageHeader({ title: t(this.route?.renameSectionId ? 'Rename section' : 'New section'), onBack: (): void => { this.stack.pop(); } })
        Scroll() {
          Column({ space: 16 }) {
            if (this.spaces.length > 1 && !this.route?.renameSectionId && !this.route?.botId && !this.route?.groupId) {
              ModelMenuRow({ label: t('Space'),
                value: this.spaces.find((space: InboxSpaceView): boolean => space.id === this.spaceId)?.name ?? '',
                choices: this.spaces.map((space: InboxSpaceView): ModelMenuChoice => ({ key: space.id, label: space.name })),
                selected: this.spaceId, onSelect: (id: string): void => { this.choose(id); } })
            }
            Field({ label: t('Name'), value: this.name, maxLength: 60,
              onChange: (value: string): void => { this.name = value; },
              onSubmit: (): void => { void this.save(); } })
            ErrorText({ message: this.error })
            ActionButton({ label: this.pending ? t('Creating…') : t(this.route?.renameSectionId ? 'Save' : 'Create section'),
              disabled: !this.name.trim() || !this.spaceId || this.spaces.length === 0 || this.pending, busy: this.pending,
              onTap: (): void => { void this.save(); } })
          }
          .width('100%').padding({ left: 16, right: 16, bottom: 24 }).alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(1).align(Alignment.TopStart)
      }
      .width('100%').height('100%').padding({ left: 8, right: 8, top: 8 })
        .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
  }
}
