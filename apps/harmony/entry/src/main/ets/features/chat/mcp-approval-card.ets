// Agent-created MCP server approval. Non-OAuth cards approve directly; OAuth cards complete an
// incognito native auth session first, then call the same mcp/assignments/approve procedure.
import { webview } from '@kit.ArkWeb';
import { url } from '@kit.ArkTS';
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { rpc } from '../../net/rpc';
import { errorText, RpcError } from '../../net/errors';
import type { McpApprovalView } from '../../thread/block-view';
import { McpApprovalController, mcpAssignmentInput, mcpOAuthBeginInput } from '../approvals/mcp-approval-controller';
import {
  decodeMcpServers,
  MCP_OAUTH_DENIED,
  MCP_OAUTH_INVALID,
  mcpApprovalSetup,
  McpOAuthController,
  mcpOAuthClientUpdateInput,
} from '../approvals/mcp-oauth-controller';
import type {
  McpOAuthClientValues,
  McpOAuthSetupResult,
  McpOAuthState,
} from '../approvals/mcp-oauth-controller';
import { McpOAuthClientSetup } from '../approvals/mcp-oauth-client-setup';

@ComponentV2
export struct McpApprovalCard {
  @Param card: McpApprovalView = { name: '', serverId: '', transport: '', endpoint: '', needsOAuth: false,
    status: 'pending' };
  @Param botId: string = '';
  @Param threadId: string = '';
  @Param messageId: string = '';
  @Param readOnly: boolean = false;
  @Local revision: number = 0;
  private webController: webview.WebviewController = new webview.WebviewController();
  private controller: McpApprovalController = new McpApprovalController(
    (action: string, input: Record<string, Object>): Promise<void> => this.sendDecision(action, input));
  private oauth: McpOAuthController = new McpOAuthController(
    (procedure: string, input: Record<string, Object>): Promise<Object> => rpc(procedure, input),
    (): Promise<boolean> => this.controller.submit('approve', this.input()),
    (error: Object): Promise<McpOAuthSetupResult> => this.loadSetup(error));
  private offController: (() => void) | null = null;
  private offOAuth: (() => void) | null = null;
  private active: boolean = false;
  private intercepted: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.offController = this.controller.subscribe((): void => {
      if (this.active) this.revision += 1;
    });
    this.offOAuth = this.oauth.subscribe((): void => {
      if (this.active) this.revision += 1;
    });
  }

  aboutToDisappear(): void {
    this.active = false;
    this.offController?.();
    this.offController = null;
    this.offOAuth?.();
    this.offOAuth = null;
    this.closeOAuth();
  }

  @Monitor('card')
  onCard(): void {
    this.controller.sync(this.card.status);
    this.closeOAuth();
    this.oauth.clearSetup();
  }

  private async sendDecision(action: string, input: Record<string, Object>): Promise<void> {
    if (this.readOnly) return;
    await rpc(action === 'dismiss' ? 'mcp/assignments/dismiss' : 'mcp/assignments/approve', input);
  }

  private async loadSetup(error: Object): Promise<McpOAuthSetupResult> {
    const servers = decodeMcpServers(await rpc('mcp/servers/list', {}));
    return mcpApprovalSetup(error, this.card.serverId, this.card.endpoint, servers);
  }

  private oauthState(): McpOAuthState {
    void this.revision;
    return this.oauth.snapshot();
  }

  private busy(): boolean {
    void this.revision;
    return this.oauth.snapshot().pending || this.controller.snapshot().pending;
  }

  private status(): string {
    void this.revision;
    return this.controller.status(this.card.status);
  }

  private failure(): string {
    void this.revision;
    const failure = this.oauth.snapshot().error || this.controller.snapshot().error;
    if (!failure) return '';
    if (failure === MCP_OAUTH_DENIED) return t('Authorization was denied');
    if (failure === MCP_OAUTH_INVALID) return t('Could not sign in');
    return errorText(new RpcError(failure), t('Could not approve this server'));
  }

  private input(): Record<string, Object> {
    return mcpAssignmentInput(this.botId, this.card.serverId, this.threadId, this.messageId);
  }

  private beginInput(): Record<string, Object> {
    return mcpOAuthBeginInput(this.botId, this.card.serverId, this.threadId, this.messageId, this.card.endpoint);
  }

  private async submit(action: string): Promise<void> {
    if (this.readOnly || this.busy() || this.status() !== 'pending' || !this.botId) return;
    if (action === 'approve' && this.card.needsOAuth) {
      if (!this.threadId || !this.messageId) return;
      this.intercepted = false;
      await this.oauth.begin(this.beginInput());
      return;
    }
    await this.controller.submit(action, this.input());
  }

  private async saveClient(values: McpOAuthClientValues): Promise<boolean> {
    const server = this.oauth.snapshot().setup;
    if (this.readOnly || server === null) return false;
    this.intercepted = false;
    return await this.oauth.saveAndBegin(mcpOAuthClientUpdateInput(server, values), this.beginInput());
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
    try {
      if (mainFrame && !this.intercepted) {
        const params = url.URL.parseURL(target).params;
        this.intercepted = true;
        this.stopWeb();
        this.clearIncognitoJar();
        void this.oauth.callback(params.get('code') ?? '', params.get('state') ?? '',
          params.get('error') ?? '', params.get('error_description') ?? '');
      }
    } catch (error) {
      // A malformed callback is not an OAuth completion.
      return false;
    }
    return true;
  }

  private stopWeb(): void {
    try {
      this.webController.stop();
    } catch (error) {
      // The sheet's WebView may already be destroyed after navigation away.
    }
  }

  private closeOAuth(): void {
    this.oauth.cancel();
    this.controller.cancel();
    this.stopWeb();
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
    Web({ src: this.oauthState().authorizationUrl, controller: this.webController, incognitoMode: true })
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
      if (this.status() === 'pending' && !this.readOnly && !this.oauthState().setup) {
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
      }
      if (this.status() === 'pending' && !this.readOnly && this.oauthState().setup && this.threadId && this.messageId) {
        McpOAuthClientSetup({
          server: this.oauthState().setup!, busy: this.busy(),
          onSave: (values: McpOAuthClientValues): Promise<boolean> => this.saveClient(values),
          onCancel: (): void => { this.oauth.clearSetup(); },
        })
      }
      if (this.status() === 'pending' && this.oauthState().setupReadOnly) {
        Text(t('You do not have permission to manage this server.'))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .width('100%')
      }
      if (this.status() === 'dismissed') {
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
    .bindSheet(this.oauthState().open, this.oauthSheet(), {
      height: SheetSize.LARGE,
      showClose: true,
      onWillDismiss: (action: DismissSheetAction): void => {
        this.closeOAuth();
        action.dismiss();
      },
    })
  }
}
