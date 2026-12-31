import { webview } from '@kit.ArkWeb';
import { holdCookieIsolation, releaseCookieIsolation, htmlResponse, blockedResponse } from './sandbox-web';
import {
  SandboxNavigationGate, shouldBlockSandboxResource,
} from './sandbox';
import {
  previewDocumentUrl, trustedPageBridgePayload,
} from '../../pages/page-bridge-rules';

export type PageBridgeHandler = (data: Object, answer: (message: Object) => void) => void;

class PagePreviewBridge {
  controller: webview.WebviewController | null = null;
  documentUrl: string = '';
  listener: PageBridgeHandler | null = null;

  postMessage(data: string): void {
    let frame = '';
    try {
      frame = this.controller?.getLastJavascriptProxyCallingFrameUrl() ?? '';
    } catch (err) {
      return;
    }
    const url = this.documentUrl;
    const payload = trustedPageBridgePayload(data, frame, url);
    if (payload === null || this.listener === null) return;
    this.listener(payload, (message: Object): void => {
      if (this.documentUrl !== url || this.controller === null || this.listener === null) return;
      try {
        // ArkWeb delivers a string to the current main frame. Never evaluate a reply as code.
        this.controller.postMessage(JSON.stringify(message), [], '*');
      } catch (err) {
        // The document was closed between receiving the request and answering it.
      }
    });
  }
}

// The custom URL has an opaque origin on ArkWeb. Both the source and the origin must match.
const FORWARD_WINDOW_MESSAGES = `<script>
if (window === window.top) window.addEventListener('message', function (event) {
  try {
    if (event.source === null && typeof event.data === 'string') {
      const reply = JSON.parse(event.data);
      if (reply && ['rakazo-page:answer', 'rakazo-page:source', 'rakazo-page:copied',
          'rakazo-page:list-answer', 'rakazo-page:lists-changed'].includes(reply.type)) {
        window.postMessage(reply, '*');
      }
    } else if (event.source === window && event.origin === window.origin && event.data &&
        typeof event.data.type === 'string' && event.data.type.startsWith('rakazo-page:')) {
      window.__rakazoPage.postMessage(JSON.stringify(event.data));
    }
  } catch (_) {}
});
</script>`;

/** B14: untrusted page HTML with a narrowly scoped bridge for rakazo-page:* messages only. */
@ComponentV2
export struct PageSandboxedHtmlPreview {
  @Param html: string = '';
  @Param canvasColor: ResourceColor = Color.White;
  @Param onBridge: PageBridgeHandler | null = null;
  @Event onFailure: () => void = (): void => {};
  private controller: webview.WebviewController = new webview.WebviewController();
  private navigation: SandboxNavigationGate = new SandboxNavigationGate();
  private bridge: PagePreviewBridge = new PagePreviewBridge();
  private documents: Map<string, string> = new Map<string, string>();
  private documentSeq: number = 0;
  private attached: boolean = false;
  private loaded: boolean = false;

  aboutToAppear(): void {
    holdCookieIsolation();
    this.bridge.controller = this.controller;
    this.bridge.listener = this.onBridge;
  }

  aboutToDisappear(): void {
    this.attached = false;
    this.bridge.documentUrl = '';
    this.documents.clear();
    this.bridge.listener = null;
    this.bridge.controller = null;
    releaseCookieIsolation();
    try {
      webview.WebCookieManager.clearAllCookiesSync(true);
    } catch (err) {
      // The incognito jar is already gone.
    }
  }

  @Monitor('html')
  onHtmlChange(): void {
    this.bridge.documentUrl = '';
    this.loaded = false;
    this.loadDocument();
  }

  private loadDocument(): void {
    if (!this.attached || this.loaded) return;
    try {
      this.documentSeq += 1;
      const url = previewDocumentUrl(this.documentSeq);
      this.documents.clear();
      // The document builder puts CSP first. Install the listener before the page runtime.
      this.documents.set(url, this.html.replace('<head>', '<head>' + FORWARD_WINDOW_MESSAGES));
      this.bridge.documentUrl = url;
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
      .javaScriptProxy({
        object: this.bridge, name: '__rakazoPage', methodList: ['postMessage'], controller: this.controller,
      })
      .onControllerAttached((): void => { this.attached = true; })
      .onLoadIntercept((event: OnLoadInterceptEvent): boolean =>
        this.interceptNavigation(event.data.getRequestUrl()))
      .onOverrideUrlLoading((request: WebResourceRequest): boolean =>
        this.interceptNavigation(request.getRequestUrl()))
      .onInterceptRequest((event: OnInterceptRequestEvent): WebResourceResponse => {
        const url = event.request.getRequestUrl();
        const html = this.documents.get(url);
        if (event.request.isMainFrame() && html !== undefined) return htmlResponse(html);
        if (shouldBlockSandboxResource(url)) return blockedResponse();
        return null!;
      })
      .onPageBegin((): void => { this.navigation.pageBegin(); })
      .onPageEnd((): void => { this.loadDocument(); })
      .onErrorReceive((event: OnErrorReceiveEvent): void => {
        if (event.request.isMainFrame()) this.onFailure();
      })
      .onRenderExited((): void => { this.onFailure(); })
      .width('100%')
      .height('100%')
  }
}
