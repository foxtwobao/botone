// B05 bot routine list: oldest first, native Active switches and long-press deletion.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import type { RoutineView } from '../../contract/decode-routines';
import { ModelPageHeader } from '../models/ui/model-controls';
import { integrationSender } from '../integrations/catalog/integration-transport';
import type { ThreadRoute } from '../chat/thread-route';
import { RoutinesController } from './routine-controller';
import type { RoutinesState } from './routine-controller';
import { routineRowDetail, routineTextValue } from './routine-rules';
import { routineCronLabels, routineTranslate } from './routine-presenters';
import { currentLocale } from '../../i18n/i18n';
import { deviceTimeZone } from './routine-schedule';

@ComponentV2
export struct RoutinesPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param botId: string = '';
  @Param name: string = '';
  @Param spaceId: string = '';
  @Local revision: number = 0;
  @Local zone: string = 'UTC';
  private active: boolean = false;
  private controller: RoutinesController = new RoutinesController(integrationSender(this.spaceId), this.botId);
  private off: (() => void) | null = null;

  aboutToAppear(): void {
    this.active = true;
    this.zone = deviceTimeZone();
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

  private state(): RoutinesState {
    void this.revision;
    return this.controller.snapshot();
  }

  private open(routineId: string): void {
    const route: ThreadRoute = {
      botId: this.botId, groupId: '', title: this.name, botName: this.name,
      routineId: routineId, origin: 'profile', spaceId: this.spaceId || undefined,
    };
    this.stack.pushPathByName('routine', route);
  }

  private createRoutine(): void {
    const route: ThreadRoute = {
      botId: this.botId, groupId: '', title: this.name, botName: this.name,
      origin: 'profile', spaceId: this.spaceId || undefined,
    };
    this.stack.pushPathByName('routine', route);
  }

  private confirmDelete(routine: RoutineView): void {
    if (this.state().deleting) return;
    const title = routine.name.trim() ? t('Delete "{name}"?', routineTextValue('name', routine.name)) : t('Delete this routine?');
    this.getUIContext().showAlertDialog({
      title: title,
      message: t('This permanently deletes the routine and its run history.'),
      autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Delete'), fontColor: appearance.tokens().destructive, action: (): void => {
          void this.controller.remove(routine.id);
        } },
      ],
    });
  }

  private detail(routine: RoutineView): string {
    void this.revision;
    return routineRowDetail(routine, this.zone, currentLocale(), routineTranslate, routineCronLabels(), new Date());
  }

  @Builder
  routineRow(routine: RoutineView) {
    Row({ space: 12 }) {
      Column({ space: 3 }) {
        Text(routine.name)
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().foreground)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (this.detail(routine)) {
          Text(this.detail(routine))
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: routine.active })
        .selectedColor(appearance.tokens().primary)
        .accessibilityText(t('Active: {name}', routineTextValue('name', routine.name)))
        .onChange((active: boolean): void => { void this.controller.setActive(routine, active); })
    }
    .width('100%')
    .constraintSize({ minHeight: 60 })
    .padding({ left: 16, right: 16, top: 10, bottom: 10 })
    .backgroundColor(appearance.tokens().card)
    .accessibilityText(routine.active ? t('{name}, On', routineTextValue('name', routine.name)) : t('{name}, Off', routineTextValue('name', routine.name)))
    .onClick((): void => { this.open(routine.id); })
    .gesture(LongPressGesture().onAction((): void => { this.confirmDelete(routine); }))
  }

  build() {
    NavDestination() {
      Column({ space: 12 }) {
        ModelPageHeader({
          title: t('Routines'), actionLabel: t('New routine'),
          onBack: (): void => { this.stack.pop(); },
          onAction: (): void => { this.createRoutine(); },
        })
        ErrorText({ message: this.state().actionError })
        if (this.state().routines.length > 0) {
          if (this.state().error) {
            ErrorText({ message: this.state().error })
            ActionButton({
              label: t('Try again'), kind: 'secondary',
              onTap: (): void => { void this.controller.load(); },
            })
          }
          Scroll() {
            Column({ space: 8 }) {
              ForEach(this.state().routines, (routine: RoutineView): void => {
                this.routineRow(routine)
              }, (routine: RoutineView): string => JSON.stringify(routine))
            }
            .width('100%')
            .padding({ bottom: 28 })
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
          Column({ space: 16 }) {
            Text(t('Ask this Bot in chat to set up a routine.'))
              .fontSize(typeScale.body.fontSize)
              .fontColor(appearance.tokens().mutedForeground)
              .textAlign(TextAlign.Center)
            ActionButton({
              label: t('New routine'), kind: 'secondary',
              onTap: (): void => { this.createRoutine(); },
            })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .padding(32)
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: 16, right: 16, top: 12 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
