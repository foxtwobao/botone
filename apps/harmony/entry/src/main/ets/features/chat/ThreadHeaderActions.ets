// Thread header destinations and actions. The page owns transcript state; this component only
// translates native header/menu interactions into navigation and real RPC-backed operations.
import type { common } from '@kit.AbilityKit';
import { appearance } from '../../uikit/theme';
import { t } from '../../i18n/i18n';
import { currentScope } from '../../query/query-cache';
import { errorText, RpcError } from '../../net/errors';
import { rpc } from '../../net/rpc';
import { decodeChatExport } from '../../contract/decode-bots';
import { ThreadStore } from '../../stores/thread-store';
import type { ThreadRoute } from './thread-route';
import { InboxActions } from '../inbox/inbox-actions';
import { forgetSavedThread } from '../inbox/saved-chats';
import { exportTextFile } from '../bots/export-text-file';
import { ThreadHeader } from './thread-header';

@ComponentV2
export struct ThreadHeaderActions {
  @Param stack: NavPathStack = new NavPathStack();
  @Param botId: string = '';
  @Param groupId: string = '';
  @Param title: string = '';
  @Param workingName: string = '';
  @Param botColor: string = '';
  @Param sourceSpace: string = '';
  @Param route: ThreadRoute | null = null;
  @Param store: ThreadStore = new ThreadStore();
  @Local restoring: boolean = false;
  @Event onChanged: () => void = (): void => {};
  private actions: InboxActions = new InboxActions();

  private async restore(): Promise<void> {
    if (this.restoring || !this.store.readOnly || !this.botId) return;
    this.restoring = true;
    if (await this.actions.restore(this.botId, this.sourceSpace)) {
      this.route!.readOnly = false;
      this.store.readOnly = false;
      this.store.setVisible(true);
      this.onChanged();
    } else this.store.error = this.actions.error;
    this.restoring = false;
  }

  private profile(): void {
    const route: ThreadRoute = { botId: this.botId, groupId: this.groupId, title: this.title,
      name: this.title, spaceId: this.sourceSpace || undefined };
    if (this.groupId) this.stack.pushPathByName('groupSettings', route);
    else if (this.botId) this.stack.pushPathByName('botProfile', route);
  }

  private async exportChat(): Promise<void> {
    try {
      const body: Record<string, Object> = {};
      if (this.groupId) body['groupId'] = this.groupId;
      else body['botId'] = this.botId;
      const exported = decodeChatExport(await rpc('threads/exportMarkdown', body));
      if (exported === null) throw new Error(t('Could not export chat'));
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await exportTextFile(context, exported.fileName, exported.markdown, 'text/markdown', currentScope());
    } catch (err) {
      this.store.error = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not export chat'));
    }
  }

  private clearConversation(): void {
    this.getUIContext().showAlertDialog({ title: t('Clear conversation?'), message: t('This clears the chat history.'),
      primaryButton: { value: t('Cancel'), action: (): void => {} },
      secondaryButton: { value: t('Clear'), action: (): void => {
        void this.actions.clear(this.botId, this.sourceSpace).then((ok: boolean): void => {
          if (ok) {
            forgetSavedThread(this.botId, this.groupId);
            this.store.retry(true);
          } else this.store.error = this.actions.error;
        });
      } } });
  }

  build() {
    ThreadHeader({
      stack: this.stack, botId: this.botId, spaceId: this.sourceSpace,
      title: this.title, groupId: this.groupId, workingName: this.workingName,
      botColor: this.botColor, readOnly: this.store.readOnly, restoring: this.restoring,
      onBack: (): void => { this.stack.pop(); },
      onOpenProfile: (): void => { this.profile(); },
      onExport: (): void => { void this.exportChat(); },
      onClear: (): void => { this.clearConversation(); },
      onRestore: (): void => { void this.restore(); },
    })
  }
}
