// Shared incognito OAuth Web sheet. Managed apps match exact web callback URLs; MCP matches only
// rakazo://mcp-oauth. Programmatic closure after a callback is not a user cancellation.
import { webview } from '@kit.ArkWeb';
import { url } from '@kit.ArkTS';
import { connectionOAuthCallbackMatches } from './connection-oauth';

@ComponentV2
export struct IntegrationOAuthSheet {
  @Param authorizationUrl: string = '';
  @Param callbacks: string[] = [];
  @Param deepLinkHost: string = '';
  @Event onCallback: (target: string) => void = (_target: string): void => {};
  @Event onCancel: () => void = (): void => {};
  private controller: webview.WebviewController = new webview.WebviewController();
  private intercepted: boolean = false;

  private matches(target: string): boolean {
    if (this.deepLinkHost) {
      try {
        const parsed = url.URL.parseURL(target);
        return parsed.protocol.toLowerCase() === 'rakazo:' && parsed.host === this.deepLinkHost;
      } catch (error) {
        return false;
      }
    }
    return connectionOAuthCallbackMatches(target, this.callbacks);
  }

  private intercept(target: string, mainFrame: boolean): boolean {
    if (!this.matches(target)) return false;
    if (mainFrame && !this.intercepted) {
      this.intercepted = true;
      this.stopWeb();
      this.clearCookies();
      this.onCallback(target);
    }
    return true;
  }

  private stopWeb(): void {
    try {
      this.controller.stop();
    } catch (error) {
      // The WebView is already gone when a sheet closes during navigation.
    }
  }

  private clearCookies(): void {
    try {
      webview.WebCookieManager.clearAllCookiesSync(true);
    } catch (error) {
      // The incognito store can already be gone; it is never shared with the default browser.
    }
  }

  private cancelled(): void {
    this.stopWeb();
    this.clearCookies();
    if (!this.intercepted) this.onCancel();
  }

  aboutToDisappear(): void {
    this.cancelled();
  }

  build() {
    Web({ src: this.authorizationUrl, controller: this.controller, incognitoMode: true })
      .onLoadIntercept((event: OnLoadInterceptEvent): boolean =>
        this.intercept(event.data.getRequestUrl(), event.data.isMainFrame()))
      .onOverrideUrlLoading((request: WebResourceRequest): boolean =>
        this.intercept(request.getRequestUrl(), request.isMainFrame()))
      .onErrorReceive((event: OnErrorReceiveEvent): void => {
        if (event.request.isMainFrame()) this.cancelled();
      })
      .onSslErrorEventReceive((event: OnSslErrorEventReceiveEvent): void => {
        event.handler.handleCancel();
        this.cancelled();
      })
      .javaScriptAccess(true)
      .domStorageAccess(true)
      .width('100%')
      .height('100%')
  }
}
