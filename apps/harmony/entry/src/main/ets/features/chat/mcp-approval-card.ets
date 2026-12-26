// Agent-created MCP server approval. Non-OAuth cards approve directly; OAuth cards complete an
// incognito native auth session first, then call the same mcp/assignments/approve procedure.
import { webview } from '@kit.ArkWeb';
import { url } from '@kit.ArkTS';
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { rpc } from '../../net/rpc';
import { asRecord } from '../../contract/decode';
import { errorText, RpcError } from '../../net/errors';
import type { McpApprovalView } from '../../thread/block-view';
import { McpApprovalController, mcpAssignmentInput, mcpOAuthBeginInput } from '../approvals/mcp-approval-controller';

@ComponentV2
export struct McpApprovalCard {
  @Param card: McpApprovalView = { name: '', serverId: '', transport: '', endpoint: '', needsOAuth: false,
    status: 'pending' };
  @Param botId: string = '';
  @Param threadId: string = '';
  @Param messageId: string = '';
  @Local revision: number = 0;
  @Local oauthOpen: boolean = false;
  @Local oauthPending: boolean = false;
  @Local oauthUrl: string = '';
  @Local oauthError: string = '';
  private oauthSession: string = '';
  private webController: webview.WebviewController = new webview.WebviewController();
  private controller: McpApprovalController = new McpApprovalController(
    (action: string, input: Record<string, Object>): Promise<void> => this.sendDecision(action, input));
  private offController: (() => void) | null = null;
  private active: boolean = false;
  private intercepted: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.offController = this.controller.subscribe((): void => {
      if (this.active) this.revision += 1;
    });
  }

  aboutToDisappear(): void {
    this.active = false;
    this.offController?.();
    this.offController = null;
    this.clearIncognitoJar();
  }

  private async sendDecision(action: string, input: Record<string, Object>): Promise<void> {
    await rpc(action === 'dismiss' ? 'mcp/assignments/dismiss' : 'mcp/assignments/approve', input);
  }

  private busy(): boolean {
    void this.revision;
    return this.oauthPending || this.controller.snapshot().pending;
  }

  private status(): string {
    void this.revision;
    return this.controller.status(this.card.status);
  }

  private failure(): string {
    void this.revision;
    return this.oauthError || this.controller.snapshot().error;
  }

  private input(): Record<string, Object> {
    return mcpAssignmentInput(this.botId, this.card.serverId, this.threadId, this.messageId);
  }

  private async submit(action: string): Promise<void> {
    if (this.busy() || this.status() !== 'pending' || !this.botId) return;
    this.oauthError = '';
    if (action === 'approve' && this.card.needsOAuth) {
      await this.beginOAuth();
      return;
    }
    const ok = await this.controller.submit(action, this.input());
    if (!ok && this.controller.snapshot().error === '') {
      this.oauthError = t('Could not complete action');
    }
  }

  private async beginOAuth(): Promise<void> {
    if (!this.threadId || !this.messageId) return;
    this.oauthPending = true;
    this.oauthError = '';
    try {
      const result = asRecord(await rpc('mcp/oauth/begin', mcpOAuthBeginInput(this.botId, this.card.serverId,
        this.threadId, this.messageId, this.card.endpoint)));
      const status = result?.['status'];
      if (status === 'already_connected' || status === 'authorization_not_requested') {
        this.oauthPending = false;
        await this.controller.submit('approve', this.input());
        return;
      }
      if (status !== 'authorization_required' || typeof result?.['authorizationUrl'] !== 'string'
        || typeof result?.['sessionId'] !== 'string') throw new RpcError(t('Could not sign in'));
      this.oauthSession = result['sessionId'] as string;
      this.oauthUrl = result['authorizationUrl'] as string;
      this.intercepted = false;
      this.oauthOpen = true;
    } catch (error) {
      this.oauthError = errorText(error instanceof RpcError ? error : null, t('Could not approve this server'));
    } finally {
      this.oauthPending = false;
    }
  }

  private isCallback(target: string): boolean {
    try {
      const parsed = url.URL.parseURL(target);
      return parsed.protocol.toLowerCase() === 'rakazo:' && parsed.host === 'mcp-oauth';
    } catch (error) {
      return false;
    }
  }

  private intercept(target: string, mainFrame: boolean): boolean {
    if (!this.isCallback(target)) return false;
    if (mainFrame && !this.intercepted) {
      this.intercepted = true;
      void this.completeOAuth(target);
    }
    return true;
  }

  private async completeOAuth(target: string): Promise<void> {
    this.oauthOpen = false;
    this.oauthPending = true;
    this.clearIncognitoJar();
    try {
      const params = url.URL.parseURL(target).params;
      const state = params.get('state') ?? '';
      const code = params.get('code') ?? '';
      if (state !== this.oauthSession) throw new RpcError(t('Could not sign in'));
      if (!code) {
        const reason = params.get('error') ?? '';
        if (reason && reason !== 'access_denied') {
          throw new RpcError(params.get('error_description') ?? t('Could not sign in'));
        }
        return;
      }
      const input: Record<string, Object> = {};
      input['sessionId'] = this.oauthSession;
      input['code'] = code;
      input['state'] = state;
      const completed = asRecord(await rpc('mcp/oauth/complete', input));
      if (typeof completed?.['cardError'] === 'string' && completed['cardError']) {
        throw new RpcError(completed['cardError'] as string);
      }
      await this.controller.submit('approve', this.input());
    } catch (error) {
      this.oauthError = errorText(error instanceof RpcError ? error : null, t('Could not sign in'));
    } finally {
      this.oauthPending = false;
    }
  }

  private closeOAuth(): void {
    this.oauthOpen = false;
    this.clearIncognitoJar();
  }

  private clearIncognitoJar(): void {
    try {
      webview.WebCookieManager.clearAllCookiesSync(true);
    } catch (error) {
      // The incognito store may already be gone after a cancelled auth session.
    }
  }

  @Builder
  oauthSheet() {
    Web({ src: this.oauthUrl, controller: this.webController, incognitoMode: true })
      .onLoadIntercept((event: OnLoadInterceptEvent): boolean =>
        this.intercept(event.data.getRequestUrl(), event.data.isMainFrame()))
      .onOverrideUrlLoading((request: WebResourceRequest): boolean =>
        this.intercept(request.getRequestUrl(), request.isMainFrame()))
      .onErrorReceive((event: OnErrorReceiveEvent): void => {
        if (event.request.isMainFrame()) this.closeOAuth();
      })
      .onSslErrorEventReceive((event: OnSslErrorEventReceiveEvent): void => {
        event.handler.handleCancel();
        this.closeOAuth();
      })
      .javaScriptAccess(true)
      .domStorageAccess(true)
      .width('100%')
      .height('100%')
  }

  build() {
    Column({ space: 9 }) {
      Row({ space: 12 }) {
        Column({ space: 3 }) {
          Text(this.card.name)
            .fontSize(typeScale.headline.fontSize)
            .fontWeight(FontWeight.Medium)
            .fontColor(appearance.tokens().foreground)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.card.endpoint || `stdio (${this.card.transport})`)
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        if (this.status() === 'connected') {
          Text(t('Connected'))
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().success)
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      if (this.status() === 'pending') {
        Row({ space: 8 }) {
          ActionButton({
            label: t('Connect'), kind: 'primary', busy: this.busy(),
            disabled: !this.botId || (this.card.needsOAuth && (!this.threadId || !this.messageId)),
            onTap: (): void => {
              if (!this.card.needsOAuth || (this.threadId && this.messageId)) void this.submit('approve');
            },
          })
          ActionButton({ label: t('Not now'), kind: 'secondary', busy: this.busy(), disabled: !this.botId, onTap: (): void => {
            void this.submit('dismiss');
          } })
        }
        .width('100%')
      } else if (this.status() === 'dismissed') {
        Text(t('Dismissed. Reconnect anytime from MCP settings.'))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .width('100%')
      }
      if (this.failure() && this.status() === 'pending') ErrorText({ message: this.failure() })
    }
    .width('100%')
    .padding(14)
    .backgroundColor(appearance.tokens().card)
    .borderRadius(16)
    .alignItems(HorizontalAlign.Start)
    .bindSheet(this.oauthOpen, this.oauthSheet(), {
      height: SheetSize.LARGE,
      showClose: true,
      onWillDismiss: (action: DismissSheetAction): void => {
        this.closeOAuth();
        action.dismiss();
      },
    })
  }
}
