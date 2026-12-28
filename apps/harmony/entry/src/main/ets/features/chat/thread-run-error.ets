// The failed run's managed-account recovery, matching thread-run-error.ts on Expo.
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { modelAccountStore } from '../../stores/model-account-store';
import { pushModelAccount, runErrorPresentation } from '../models/account/account-authorization-recovery';
import type { RunErrorPresentation } from '../models/account/account-authorization-recovery';
import type { ThreadRoute } from './thread-route';

@ComponentV2
export struct ThreadRunError {
  @Param stack: NavPathStack = new NavPathStack();
  @Param error: string = '';
  @Param spaceId: string = '';
  @Local configRevision: number = 0;
  private offConfig: (() => void) | null = null;

  aboutToAppear(): void {
    this.offConfig = modelAccountStore.subscribeConfig((): void => { this.configRevision += 1; });
    void this.loadConfig();
  }

  aboutToDisappear(): void {
    this.offConfig?.();
    this.offConfig = null;
  }

  private async loadConfig(): Promise<void> {
    try {
      await modelAccountStore.loadConfigIfNeeded(this.spaceId);
    } catch (err) {
      // The global authorization prompt owns config error handling; an ordinary error stays unchanged.
    }
  }

  private presentation(): RunErrorPresentation {
    void this.configRevision;
    const config = modelAccountStore.cachedConfig(this.spaceId);
    return runErrorPresentation(this.error,
      config?.enabled === true && config.modelAccountOnly === true);
  }

  build() {
    Column() {
      ErrorText({ message: this.presentation().managed
        ? t(this.presentation().message) : this.presentation().message })
        .padding({ left: 16, right: 16, top: 4 })
      if (this.presentation().action) {
        ActionButton({ label: t(this.presentation().action), kind: 'primary',
          onTap: (): void => {
            pushModelAccount((name: string, route: ThreadRoute): void => {
              this.stack.pushPathByName(name, route);
            }, this.presentation().modelAccountError);
          } })
          .padding({ left: 16, right: 16, top: 8 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
