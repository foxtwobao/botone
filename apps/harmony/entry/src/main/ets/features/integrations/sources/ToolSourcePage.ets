// Custom tool-source detail: address, Space availability and confirmed removal.
import { appearance } from '../../../uikit/theme';
import { ActionButton, ErrorText } from '../../../uikit/controls';
import { t } from '../../../i18n/i18n';
import { ModelPageHeader, ModelSectionLabel, ModelSettingsRow } from '../../models/ui/model-controls';
import { integrationSender } from '../catalog/integration-transport';
import { ToolSourceController } from './tool-source-controller';
import type { ToolSourceState } from './tool-source-controller';
import type { CapabilityInstallView } from '../../../contract/decode-integrations';
import { SpaceAvailabilityPicker } from './availability-controls';

@ComponentV2
export struct ToolSourcePage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param sourceId: string = '';
  @Param spaceId: string = '';
  @Local revision: number = 0;
  private controller: ToolSourceController = new ToolSourceController(integrationSender(this.spaceId));
  private active: boolean = false;
  private off: (() => void) | null = null;

  aboutToAppear(): void {
    this.active = true;
    if (this.off === null) this.off = this.controller.subscribe((): void => { if (this.active) this.revision += 1; });
    void this.controller.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.off?.();
    this.off = null;
    this.controller.cancel();
  }

  private state(): ToolSourceState {
    void this.revision;
    return this.controller.snapshot();
  }

  private source(): CapabilityInstallView | null {
    void this.revision;
    return this.controller.source(this.sourceId);
  }

  private sourceKind(): string {
    const kind = this.source()?.kind;
    return kind === 'api' ? 'OpenAPI' : kind === 'graphql' ? 'GraphQL' : 'MCP';
  }

  private everywhere(): boolean {
    const source = this.source();
    return Boolean(source?.availability?.allSpaces && this.state().spaces.length > 1)
      || (source?.availability?.spaceIds.length ?? 0) > 1;
  }

  private async remove(): Promise<void> {
    if (await this.controller.remove(this.sourceId) && this.stack.size() > 0) this.stack.pop();
  }

  private nameValues(name: string): Record<string, string | number> {
    const values: Record<string, string | number> = {};
    values['name'] = name;
    return values;
  }

  private confirmRemove(): void {
    const source = this.source();
    if (source === null) return;
    this.getUIContext().showAlertDialog({
      title: this.everywhere() ? t('Remove from every space?') : t('Remove {name}?', this.nameValues(source.name)),
      message: '', autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Remove'), fontColor: appearance.tokens().destructive, action: (): void => { void this.remove(); } },
      ],
    });
  }

  build() {
    NavDestination() {
      Column({ space: 18 }) {
        ModelPageHeader({ title: this.source()?.name ?? '', onBack: (): void => { this.stack.pop(); } })
        Scroll() {
          Column({ space: 18 }) {
            if (this.state().loading && this.source() === null) {
              LoadingProgress().width(28).height(28).color(appearance.tokens().foreground)
            } else if (this.source() !== null) {
              ModelSectionLabel({ label: this.sourceKind() })
              ModelSettingsRow({
                title: this.source()!.source,
                detail: this.source()!.organization ? t('Organization') : '',
              })
              if (this.source()!.availability
                && this.source()!.manageable) {
                SpaceAvailabilityPicker({
                  availability: this.source()!.availability!,
                  spaces: this.state().spaces, disabled: this.state().busy,
                  onSave: (all: boolean, ids: string[]): void => { void this.controller.setAvailability(this.sourceId, all, ids); },
                })
              }
              if (this.source()!.manageable) {
                ActionButton({ label: t('Remove'), kind: 'destructive', busy: this.state().busy,
                  onTap: (): void => { this.confirmRemove(); } })
              }
            }
            if (this.state().error) {
              ErrorText({ message: this.state().error })
              ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.controller.load(); } })
            }
          }
          .width('100%')
          .padding({ bottom: 32 })
        }
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20, top: 12 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
