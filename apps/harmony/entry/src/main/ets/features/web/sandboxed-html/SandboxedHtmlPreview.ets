import { webview } from '@kit.ArkWeb';
import { SandboxNavigationGate, shouldBlockSandboxResource, withSandboxedArtifactCsp } from './sandbox';

let cookieHolders = 0;
let previousThirdPartyCookies = true;

function holdCookieIsolation(): void {
  if (cookieHolders++ === 0) {
    previousThirdPartyCookies = webview.WebCookieManager.isThirdPartyCookieAllowed();
    webview.WebCookieManager.putAcceptThirdPartyCookieEnabled(false);
  }
}

function releaseCookieIsolation(): void {
  cookieHolders = Math.max(0, cookieHolders - 1);
  if (cookieHolders === 0) {
    webview.WebCookieManager.putAcceptThirdPartyCookieEnabled(previousThirdPartyCookies);
  }
}

function htmlResponse(html: string): WebResourceResponse {
  const response = new WebResourceResponse();
  response.setResponseCode(200);
  response.setReasonMessage('OK');
  response.setResponseMimeType('text/html');
  response.setResponseEncoding('utf-8');
  response.setResponseData(html);
  return response;
}

function blockedResponse(): WebResourceResponse {
  const response = new WebResourceResponse();
  response.setResponseCode(403);
  response.setReasonMessage('Blocked by sandbox');
  response.setResponseMimeType('text/plain');
  response.setResponseEncoding('utf-8');
  response.setResponseData('');
  return response;
}

/** Untrusted Artifact HTML. No native proxy is registered; Pages adds its own scoped bridge later. */
@ComponentV2
export struct SandboxedHtmlPreview {
  @Param html: string = '';
  /** Plain HTML is written for a white canvas, even when the app is dark. */
  @Param canvasColor: ResourceColor = Color.White;
  @Event onFailure: () => void = (): void => {};
  private controller: webview.WebviewController = new webview.WebviewController();
  private navigation: SandboxNavigationGate = new SandboxNavigationGate();
  private documents: Map<string, string> = new Map<string, string>();
  private documentSeq: number = 0;
  private attached: boolean = false;
  private loaded: boolean = false;

  aboutToAppear(): void {
    holdCookieIsolation();
  }

  aboutToDisappear(): void {
    this.attached = false;
    releaseCookieIsolation();
    try {
      webview.WebCookieManager.clearAllCookiesSync(true);
    } catch (err) {
      // The incognito jar is already gone.
    }
  }

  @Monitor('html')
  onHtmlChange(): void {
    this.loaded = false;
    this.loadDocument();
  }

  private loadDocument(): void {
    if (!this.attached || this.loaded) return;
    try {
      // Short host-owned URL avoids loadUrl's 2 MiB URL limit; onInterceptRequest serves UTF-8 HTML.
      this.documentSeq += 1;
      const url = `botone-artifact://preview/${this.documentSeq}.html`;
      this.documents.set(url, withSandboxedArtifactCsp(this.html));
      this.navigation.beginInitialDocument(url);
      this.controller.loadUrl(url);
      this.loaded = true;
    } catch (err) {
      this.onFailure();
    }
  }

  private interceptNavigation(value: string): boolean {
    return !this.navigation.shouldAllowNavigation(value);
  }

  build() {
    Web({ src: 'about:blank', controller: this.controller, incognitoMode: true })
      .javaScriptAccess(true)
      .domStorageAccess(false)
      .databaseAccess(false)
      .fileAccess(false)
      .onlineImageAccess(false)
      .mixedMode(MixedMode.None)
      .cacheMode(CacheMode.Online)
      .multiWindowAccess(false)
      .allowWindowOpenMethod(false)
      .backgroundColor(this.canvasColor)
      .onControllerAttached((): void => {
        this.attached = true;
      })
      .onLoadIntercept((event: OnLoadInterceptEvent): boolean => {
        return this.interceptNavigation(event.data.getRequestUrl());
      })
      .onOverrideUrlLoading((request: WebResourceRequest): boolean => {
        return this.interceptNavigation(request.getRequestUrl());
      })
      .onInterceptRequest((event: OnInterceptRequestEvent): WebResourceResponse => {
        const url = event.request.getRequestUrl();
        const html = this.documents.get(url);
        if (event.request.isMainFrame() && html !== undefined) return htmlResponse(html);
        if (shouldBlockSandboxResource(url)) return blockedResponse();
        // ArkWeb documents null as "continue", while its callback declaration omits null.
        return null!;
      })
      .onPageBegin((): void => {
        this.navigation.pageBegin();
      })
      .onPageEnd((): void => {
        // The initial about:blank load must finish or ArkWeb aborts loadData with ERR_ABORTED.
        this.loadDocument();
      })
      .onErrorReceive((event: OnErrorReceiveEvent): void => {
        if (event.request.isMainFrame()) this.onFailure();
      })
      .onRenderExited((): void => {
        this.onFailure();
      })
      .width('100%')
      .height('100%')
  }
}
