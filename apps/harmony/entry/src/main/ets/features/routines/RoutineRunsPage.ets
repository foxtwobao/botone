// B05 standalone routine history: first page 5, older pages 20, native failure details sheet.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import type { RoutineRunView } from '../../contract/decode-routines';
import { ModelPageHeader, ModelSettingsRow } from '../models/ui/model-controls';
import { integrationSender } from '../integrations/catalog/integration-transport';
import type { ThreadRoute } from '../chat/thread-route';
import { rosterStore } from '../../stores/roster-store';
import { RoutineRunsController } from './routine-controller';
import type { RoutineRunsState } from './routine-controller';
import { routineRunDestination } from './routine-rules';
import { formatRoutineRunAt, routineRunLateLabel, runStatusLabel } from './routine-presenters';

@ComponentV2
export struct RoutineRunsPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param routineId: string = '';
  @Param botName: string = '';
  @Param spaceId: string = '';
  @Local revision: number = 0;
  @Local errorDetails: string = '';
  private active: boolean = false;
  private controller: RoutineRunsController = new RoutineRunsController(integrationSender(this.spaceId), this.routineId);
  private off: (() => void) | null = null;

  aboutToAppear(): void {
    this.active = true;
    if (this.off === null) {
      this.off = this.controller.subscribe((): void => {
        if (this.active) this.revision += 1;
      });
    }
    this.controller.start();
    void this.controller.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.off?.();
    this.off = null;
    this.controller.cancel();
  }

  private state(): RoutineRunsState {
    void this.revision;
    return this.controller.snapshot();
  }

  private open(run: RoutineRunView): void {
    const destination = routineRunDestination(run);
    if (destination !== null) {
      let title = this.botName;
      if (destination.groupId) {
        title = rosterStore.groups.find((group): boolean => group.id === destination.groupId)?.name ?? title;
      }
      const route: ThreadRoute = {
        botId: destination.botId, groupId: destination.groupId, title: title,
        spaceId: this.spaceId || undefined,
        // B09 owns messageId targeting; ThreadPage currently opens the conversation without it.
      };
      this.stack.pushPathByName('chat', route);
      return;
    }
    if (run.status === 'failed' && run.error !== null) this.errorDetails = run.error;
  }

  private rowDetail(run: RoutineRunView): string {
    return run.status === 'failed' && run.error !== null ? run.error : routineRunLateLabel(run);
  }

  private rowValue(run: RoutineRunView): string {
    if (run.status !== 'completed') return runStatusLabel(run.status);
    return run.messageId === null ? t('No reply') : '';
  }

  @Builder
  errorSheet() {
    Column({ space: 16 }) {
      Text(t('Failed'))
        .fontSize(typeScale.title.fontSize)
        .fontWeight(FontWeight.Bold)
        .fontColor(appearance.tokens().foreground)
        .width('100%')
      Scroll() {
        Text(this.errorDetails)
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().foreground)
          .width('100%')
      }
      .layoutWeight(1)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .padding(20)
    .backgroundColor(appearance.tokens().background)
  }

  build() {
    NavDestination() {
      Column({ space: 12 }) {
        ModelPageHeader({
          title: t('Run history'),
          onBack: (): void => { this.stack.pop(); },
        })
        if (this.state().runs.length > 0) {
          Scroll() {
            Column({ space: 12 }) {
              if (this.state().error) {
                ErrorText({ message: this.state().error })
                ActionButton({
                  label: t('Try again'), kind: 'secondary',
                  onTap: (): void => { void this.controller.load(); },
                })
              }
              ForEach(this.state().runs, (run: RoutineRunView): void => {
                ModelSettingsRow({
                  title: formatRoutineRunAt(run, new Date()),
                  detail: this.rowDetail(run),
                  value: this.rowValue(run),
                  chevron: routineRunDestination(run) !== null || run.status === 'failed' && run.error !== null,
                  onTap: (): void => { this.open(run); },
                })
              }, (run: RoutineRunView): string => run.id)
              if (this.state().nextCursor !== null) {
                ActionButton({
                  label: t('Load older runs'), kind: 'secondary', busy: this.state().loadingOlder,
                  onTap: (): void => { void this.controller.loadOlder(); },
                })
              }
            }
            .width('100%')
            .padding({ bottom: 30 })
          }
          .layoutWeight(1)
          .align(Alignment.Top)
        } else if (this.state().loading) {
          Row() {
            LoadingProgress().width(30).height(30).color(appearance.tokens().foreground)
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else if (this.state().error) {
          Column({ space: 16 }) {
            ErrorText({ message: this.state().error })
            ActionButton({
              label: t('Try again'), kind: 'secondary',
              onTap: (): void => { void this.controller.load(); },
            })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .padding(24)
        } else {
          Column({ space: 12 }) {
            ModelSettingsRow({ title: t('No runs yet'), interactive: false, disabled: true })
            if (this.state().nextCursor !== null) {
              ActionButton({
                label: t('Load older runs'), kind: 'secondary', busy: this.state().loadingOlder,
                onTap: (): void => { void this.controller.loadOlder(); },
              })
            }
          }
          .width('100%')
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: 16, right: 16, top: 12 })
      .backgroundColor(appearance.tokens().background)
      .bindSheet(Boolean(this.errorDetails), this.errorSheet(), {
        height: SheetSize.MEDIUM, showClose: true,
        onWillDismiss: (action: DismissSheetAction): void => {
          this.errorDetails = '';
          action.dismiss();
        },
      })
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
