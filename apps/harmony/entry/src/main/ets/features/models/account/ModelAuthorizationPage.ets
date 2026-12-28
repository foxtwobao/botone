// External model-authorization callback destination (B09 supplies the Want route). In-app ArkWeb
// callbacks close their sheet directly; a cold destination returns up the stack or falls back to Models.
import { appearance } from '../../../uikit/theme';
import type { ThreadRoute } from '../../chat/thread-route';
import { modelAuthorizationRoute } from './model-account-rules';

@ComponentV2
export struct ModelAuthorizationPage {
  @Param stack: NavPathStack = new NavPathStack();
  private routed: boolean = false;

  aboutToAppear(): void {
    if (this.routed) return;
    this.routed = true;
    if (modelAuthorizationRoute(this.stack.size()) === 'pop') {
      this.stack.pop();
    } else {
      const route: ThreadRoute = { botId: '', groupId: '', title: '' };
      this.stack.replacePathByName('models', route);
    }
  }

  build() {
    NavDestination() {
      Row() { LoadingProgress().width(28).height(28).color(appearance.tokens().foreground) }
        .width('100%').height('100%').justifyContent(FlexAlign.Center)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
