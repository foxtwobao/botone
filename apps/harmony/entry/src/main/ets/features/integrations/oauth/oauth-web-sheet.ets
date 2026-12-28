// MCP custom-scheme OAuth only. Managed apps use the system browser and server-side completion.
// Temporary until Want deep-link routing (batch B09).
import { webview } from '@kit.ArkWeb';
import { url } from '@kit.ArkTS';

@ComponentV2
export struct IntegrationOAuthSheet {
  @Param authorizationUrl: string = '';
  @Param callbackHost: string = 'mcp-oauth';
  @Event onCallback: (target: string) => void = (_target: string): void => {};
  @Event onCancel: () => void = (): void => {};
  private controller: webview.WebviewController = new webview.WebviewController();
  private intercepted: boolean = false;

  private matches(target: string): boolean {
    try {
      const parsed = url.URL.parseURL(target);
      return parsed.protocol.toLowerCase() === 'rakazo:' && parsed.host === this.callbackHost;
    } catch (error) {
      return false;
    }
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
