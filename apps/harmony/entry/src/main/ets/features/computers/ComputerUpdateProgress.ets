// Global computer maintenance progress. Pills float above the current destination; the sheet follows
// the upstream recovery/dismiss actions and never occupies space in the destination's scrolling layout.
import { app } from '../../app/app-state';
import { t } from '../../i18n/i18n';
import { currentApiBase } from '../../net/server-store';
import { currentSessionGeneration, subscribeSession } from '../../net/session';
import { RosterHolder } from '../../realtime/roster-holder';
import { subscribeRoster, subscribeSpaceChange } from '../../realtime/roster';
import { ActionButton } from '../../uikit/controls';
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { computerRecoveryMessage, computerUpdateStageLabel, computerUpdateTitle } from './computer-copy';
import { computerUpdateNeedsAttention, computerUpdateStages } from './computer-settings-rules';
import type { ComputerUpdateView } from './computer-settings-rules';
import { computerUpdates } from './computer-updates-client';

@ComponentV2
export struct ComputerUpdateProgress {
  @Local signedIn: boolean = false;
  @Local updates: ComputerUpdateView[] = [];
  @Local openId: string = '';
  @Local errorId: string = '';
  @Local recovering: string[] = [];
  private readonly roster: RosterHolder = new RosterHolder();
  private stopWatch: (() => void) | null = null;
  private offStore: (() => void) | null = null;
  private offRoster: (() => void) | null = null;
  private offComputer: (() => void) | null = null;
  private offPhase: (() => void) | null = null;
  private offSession: (() => void) | null = null;
  private offServer: (() => void) | null = null;
  private identity: string = '';

  aboutToAppear(): void {
    this.offStore = computerUpdates.subscribe((): void => { this.syncStore(); });
    this.offRoster = subscribeRoster((): void => { computerUpdates.signalled(); });
    this.offComputer = subscribeSpaceChange((kind: string): void => {
      if (kind === 'computerUpdates') computerUpdates.signalled();
    });
    this.offPhase = app.subscribePhase((): void => { this.syncAuthentication(); });
    this.offSession = subscribeSession((): void => { this.syncAuthentication(); });
    this.offServer = app.subscribeServer((): void => { this.syncAuthentication(); });
    this.syncAuthentication();
  }

  aboutToDisappear(): void {
    this.stopWatch?.();
    this.roster.stop();
    this.stopWatch = null;
    this.offStore?.();
    this.offRoster?.();
    this.offComputer?.();
    this.offPhase?.();
    this.offSession?.();
    this.offServer?.();
    this.offStore = null;
    this.offRoster = null;
    this.offComputer = null;
    this.offPhase = null;
    this.offSession = null;
    this.offServer = null;
  }

  private syncStore(): void {
    const snapshot = computerUpdates.getSnapshot();
    this.updates = [...snapshot.updates];
    this.openId = snapshot.openId ?? '';
    if (this.errorId && !this.updates.some((update: ComputerUpdateView): boolean => update.id === this.errorId)) {
      this.errorId = '';
    }
  }

  private syncAuthentication(): void {
    const signedIn = app.phase === 'me';
    const identity = `${currentApiBase()}:${currentSessionGeneration()}`;
    if (signedIn === this.signedIn && identity === this.identity) return;
    this.signedIn = signedIn;
    this.identity = identity;
    this.stopWatch?.();
    this.stopWatch = null;
    this.roster.stop();
    this.updates = [];
    this.openId = '';
    this.errorId = '';
    this.recovering = [];
    if (signedIn) {
      this.roster.start();
      this.stopWatch = computerUpdates.watch();
      this.syncStore();
    }
  }

  private selected(): ComputerUpdateView | null {
    return this.updates.find((update: ComputerUpdateView): boolean => update.id === this.openId) ?? null;
  }

  private fail(id: string): void {
    if (computerUpdates.getSnapshot().openId === id) this.errorId = id;
  }

  private recover(update: ComputerUpdateView): void {
    if (this.recovering.includes(update.id)) return;
    this.recovering = [...this.recovering, update.id];
    this.errorId = '';
    void computerUpdates.start(update.botId, 'recover').catch((): void => { this.fail(update.id); })
      .finally((): void => {
        this.recovering = this.recovering.filter((id: string): boolean => id !== update.id);
      });
  }

  @Builder
  sheet() {
    Scroll() {
      Column({ space: 24 }) {
      if (this.selected() !== null) {
        Text(computerUpdateTitle(this.selected()!))
          .fontSize(typeScale.title.fontSize)
          .fontWeight(FontWeight.Bold)
          .fontColor(appearance.tokens().foreground)
          .width('100%')
        if (computerUpdateNeedsAttention(this.selected()!)) {
          Text(computerRecoveryMessage(this.selected()!))
            .fontSize(typeScale.body.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .width('100%')
        } else {
          ForEach(computerUpdateStages(this.selected()!.action), (stage: string): void => {
            Row({ space: 16 }) {
              if (computerUpdateStages(this.selected()!.action).indexOf(stage)
                === computerUpdateStages(this.selected()!.action).indexOf(this.selected()!.stage)) {
                LoadingProgress().width(20).height(20).color(appearance.tokens().foreground)
              } else {
                Text(computerUpdateStages(this.selected()!.action).indexOf(stage)
                  < computerUpdateStages(this.selected()!.action).indexOf(this.selected()!.stage) ? '✓' : '○')
                  .fontSize(20).fontColor(appearance.tokens().mutedForeground).width(20).textAlign(TextAlign.Center)
              }
              Text(computerUpdateStageLabel(stage))
                .fontSize(typeScale.body.fontSize)
                .fontColor(stage === this.selected()!.stage
                  ? appearance.tokens().foreground : appearance.tokens().mutedForeground)
            }
            .width('100%')
            .constraintSize({ minHeight: 44 })
          }, (stage: string): string => stage)
        }
        if (this.errorId === this.selected()!.id) {
          Text(t('Could not complete action'))
            .fontSize(typeScale.body.fontSize)
            .fontColor(appearance.tokens().destructive)
            .width('100%')
            .id('computer-update-action-error')
        }
        if (this.selected()!.status === 'failed') {
          ActionButton({ label: t('Restore last save'), busy: this.recovering.includes(this.selected()!.id),
            onTap: (): void => { this.recover(this.selected()!); } })
        }
        ActionButton({
          label: this.selected()!.status === 'failed' ? t('Dismiss') : t('Continue in Background'),
          kind: 'secondary',
          onTap: (): void => {
            const selected = this.selected();
            if (selected === null) return;
            if (selected.status === 'failed') {
              void computerUpdates.dismiss(selected.id).catch((): void => { this.fail(selected.id); });
            } else {
              computerUpdates.open(null);
            }
          },
        })
        .id(this.selected()!.status === 'failed' ? 'computer-update-dismiss' : 'computer-update-background')
      }
    }
    .width('100%')
    .padding({ left: 24, right: 24, top: 24, bottom: 48 })
    .backgroundColor(appearance.tokens().background)
    }
    .width('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
    .backgroundColor(appearance.tokens().background)
    .id('computer-update-sheet')
  }

  build() {
    Column({ space: 8 }) {
      if (this.signedIn) {
        ForEach(this.updates, (update: ComputerUpdateView): void => {
          Row({ space: 12 }) {
            if (!computerUpdateNeedsAttention(update)) {
              LoadingProgress().width(18).height(18).color(appearance.tokens().foreground)
            }
            Column({ space: 3 }) {
              Text(computerUpdateTitle(update))
                .fontSize(typeScale.body.fontSize)
                .fontColor(appearance.tokens().foreground)
                .maxLines(1)
              Text(computerUpdateStageLabel(update.stage))
                .fontSize(typeScale.secondary.fontSize)
                .fontColor(appearance.tokens().mutedForeground)
                .maxLines(1)
            }
            .alignItems(HorizontalAlign.Start)
          }
          .id(`computer-update-${update.id}`)
          .constraintSize({ minHeight: 52 })
          .padding({ left: 20, right: 20, top: 12, bottom: 12 })
          .backgroundColor(appearance.tokens().glassFill)
          .borderWidth(1)
          .borderColor(appearance.tokens().glassStroke)
          .borderRadius(14)
          .shadow({ radius: 8, offsetY: 2, color: appearance.tokens().overlay })
          .onClick((): void => {
            this.errorId = '';
            computerUpdates.open(update.id);
          })
        }, (update: ComputerUpdateView): string =>
          `${update.id}:${update.action}:${update.status}:${update.stage}`)
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16 })
    .alignItems(HorizontalAlign.Center)
    .position({ x: 0, y: 40 })
    .zIndex(100)
    .bindSheet(this.selected() !== null, this.sheet(), {
      height: SheetSize.LARGE,
      showClose: true,
      onWillDismiss: (action: DismissSheetAction): void => {
        computerUpdates.open(null);
        action.dismiss();
      },
    })
  }
}
