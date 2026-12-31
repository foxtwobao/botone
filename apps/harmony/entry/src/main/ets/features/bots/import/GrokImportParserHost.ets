import { webview } from '@kit.ArkWeb';
import { grokImportEngine } from './grok-import-engine';

// Hidden ArkWeb host that runs the codegen grok-import bundle from rawfile.
@ComponentV2
export struct GrokImportParserHost {
  private controller: webview.WebviewController = grokImportEngine.webController;

  build() {
    Web({ src: $rawfile('grok-import-host.html'), controller: this.controller })
      .width(1)
      .height(1)
      .opacity(0)
      .javaScriptAccess(true)
      .domStorageAccess(false)
      .fileAccess(true)
      .onControllerAttached((): void => {
        grokImportEngine.markAttached();
      })
      .onPageEnd((): void => {
        grokImportEngine.markLoaded();
      })
  }
}
