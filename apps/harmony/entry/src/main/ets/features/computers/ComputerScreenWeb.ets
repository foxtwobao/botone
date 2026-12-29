// Trusted remote desktop Web surface. This is deliberately separate from SandboxedHtmlPreview:
// the remote screen needs JS, DOM storage, touch and its own origin, while untrusted artifacts stay sandboxed.
import { webview } from '@kit.ArkWeb';
import { appearance } from '../../uikit/theme';
import type { ComputerKeyboardCommand, ComputerScreenState } from './computer-rules';
import {
  ComputerKeyboardBridge, computerKeyboardReadyProbe, computerKeyboardScript, computerScriptRules,
  fromScreenPage, isComputerKeyboardReadyMessage, retainScreenSource, screenPageState,
  trustedComputerBridgeMessage,
} from './computer-rules';

export type ComputerWebMessage = (data: string, frameUrl: string) => void;

class ComputerWebBridge {
  controller: webview.WebviewController | null = null;
  listener: ComputerWebMessage | null = null;

  postMessage(data: string): void {
    let frame = '';
    try {
      frame = this.controller?.getLastJavascriptProxyCallingFrameUrl() ?? '';
    } catch (err) {
      return;
    }
    this.listener?.(data, frame);
  }
}

@ComponentV2
export struct ComputerScreenWeb {
  @Param url: string = '';
  @Param interactive: boolean = false;
  @Param nativeKeyboard: boolean = false;
  @Param keyboardSession: string = '1';
  @Param reloadKey: number = 0;
  @Param keyboard: ComputerKeyboardBridge = new ComputerKeyboardBridge();
  @Event onState: (state: ComputerScreenState) => void = (_state: ComputerScreenState): void => {};
  @Event onLoadStart: () => void = (): void => {};
  @Event onRendererLost: () => void = (): void => {};
  @Event onError: () => void = (): void => {};
  @Event onKeyboardReady: (session: string) => void = (_session: string): void => {};
  @Event onInput: () => void = (): void => {};
  private controller: webview.WebviewController = new webview.WebviewController();
  private bridge: ComputerWebBridge = new ComputerWebBridge();
  private attached = false;
  private mountedUrl = '';
  private mountedReload = -1;
  private loadedPageUrl = '';

  aboutToAppear(): void {
    this.bridge.controller = this.controller;
    this.bridge.listener = (data: string, frame: string): void => { this.receive(data, frame); };
    if (this.nativeKeyboard) this.keyboard.attach(this.sendCommand);
  }

  aboutToDisappear(): void {
    this.attached = false;
    this.keyboard.detach(this.sendCommand);
    this.bridge.listener = null;
    this.bridge.controller = null;
    try {
      this.controller.stop();
    } catch (err) {
      // A renderer that already exited has nothing left to stop.
    }
  }

  private sendCommand = (command: ComputerKeyboardCommand): void => {
    if (!this.attached || !this.nativeKeyboard) return;
    this.controller.runJavaScript(computerKeyboardScript(command)).catch((): void => {
      this.onError();
    });
  };

  @Monitor('url')
  onUrlChange(): void {
    const next = this.mountedUrl ? retainScreenSource(this.mountedUrl, this.url, Date.now()) : this.url;
    if (next !== this.mountedUrl) this.load(next);
  }

  @Monitor('reloadKey')
  onReload(): void {
    if (this.mountedReload >= 0 && this.reloadKey !== this.mountedReload) {
      this.keyboard.reset();
      this.load(this.url);
    }
  }

  private load(target: string): void {
    if (!this.attached || !target) return;
    this.keyboard.reset();
    this.mountedUrl = target;
    this.mountedReload = this.reloadKey;
    try {
      this.controller.loadUrl(target);
    } catch (err) {
      this.onError();
    }
  }

  private intercept(target: string, mainFrame: boolean): boolean {
    if (!mainFrame) return false;
    return !fromScreenPage(target, this.url);
  }

  private receive(raw: string, bridgeFrame: string): void {
    const data = trustedComputerBridgeMessage(raw, bridgeFrame, this.url, this.loadedPageUrl || null);
    if (data === null) return;
    if (this.interactive && data === '{"rakazoScreen":"input"}') {
      this.onInput();
      return;
    }
    const state = screenPageState(data);
    if (state !== null) {
      this.onState(state);
    } else if (this.nativeKeyboard) {
      const prefix = 'rakazo-computer-keyboard-ready:';
      if (data.startsWith(prefix)) {
        const session = data.slice(prefix.length);
        if (isComputerKeyboardReadyMessage(data, this.keyboardSession)) {
          this.keyboard.ready();
          this.onKeyboardReady(session);
        }
      }
    }
  }

  private bootScript(): string {
    const native = this.nativeKeyboard ? 'window.__rakazoNativeKeys=true;' : '';
    return `${native}window.ReactNativeWebView={postMessage:function(data){window.__rakazoComputer.postMessage(JSON.stringify({pageUrl:String(location.href),data:String(data)}));}};true;`;
  }

  private scripts(): ScriptItem[] {
    const rules = computerScriptRules(this.url);
    if (rules.length === 0) return [];
    return [{ script: this.bootScript(), scriptRules: rules }];
  }

  private probeKeyboard(): void {
    if (!this.nativeKeyboard || !this.attached) return;
    this.controller.runJavaScript(computerKeyboardReadyProbe(this.keyboardSession)).catch((): void => {});
  }

  build() {
    Web({ src: this.url, controller: this.controller })
      .id(this.nativeKeyboard ? 'computer-screen-control' : 'computer-screen-preview')
      .javaScriptAccess(true)
      .domStorageAccess(true)
      .databaseAccess(true)
      .fileAccess(false)
      .onlineImageAccess(true)
      .mixedMode(MixedMode.All)
      .cacheMode(CacheMode.Default)
      .multiWindowAccess(false)
      .allowWindowOpenMethod(false)
      .javaScriptOnDocumentStart(this.scripts())
      .javaScriptProxy({
        object: this.bridge, name: '__rakazoComputer', methodList: ['postMessage'], controller: this.controller,
      })
      .backgroundColor(appearance.tokens().background)
      .hitTestBehavior(this.interactive ? HitTestMode.Default : HitTestMode.None)
      .accessibilityLevel(this.interactive ? 'auto' : 'no-hide-descendants')
      .onControllerAttached((): void => {
        this.attached = true;
        this.mountedUrl = this.url;
        this.mountedReload = this.reloadKey;
      })
      .onLoadIntercept((event: OnLoadInterceptEvent): boolean =>
        this.intercept(event.data.getRequestUrl(), event.data.isMainFrame()))
      .onOverrideUrlLoading((request: WebResourceRequest): boolean =>
        this.intercept(request.getRequestUrl(), request.isMainFrame()))
      .onPageBegin((event: OnPageBeginEvent): void => {
        this.loadedPageUrl = event.url;
        this.onLoadStart();
      })
      .onPageEnd((): void => {
        this.probeKeyboard();
      })
      .onErrorReceive((event: OnErrorReceiveEvent): void => {
        if (event.request.isMainFrame()) this.onError();
      })
      .onSslErrorEventReceive((event: OnSslErrorEventReceiveEvent): void => {
        event.handler.handleCancel();
        this.onError();
      })
      .onRenderExited((): void => {
        this.onRendererLost();
      })
      .width('100%')
      .height('100%')
  }
}
