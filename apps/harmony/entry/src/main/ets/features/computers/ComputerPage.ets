// B08a computer core: status/boot, read-only preview, full-screen remote desktop, control lease,
// keyboard bridge, Team/Private mode and disk cleanup. Maintenance and sizing belong to B08b.
import { appearance } from '../../uikit/theme';
import { window } from '@kit.ArkUI';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton } from '../../uikit/controls';
import { t, currentLocale } from '../../i18n/i18n';
import { foreground } from '../../realtime/foreground';
import { subscribeSpaceChange } from '../../realtime/roster';
import { currentApiBase } from '../../net/server-store';
import { ModelMenuRow, ModelPageHeader } from '../models/ui/model-controls';
import type { ModelMenuChoice } from '../models/ui/model-controls';
import { computerSessionDeps, computerSessionTimers } from './computer-client';
import { ComputerSession } from './computer-session';
import type { ComputerKeyboardCommand, ComputerScreenState } from './computer-rules';
import {
  ComputerKeyboardBridge, computerControlText, computerPreviewMessage,
  computerTitle, embeddableScreenUrl,
} from './computer-rules';
import { ComputerScreenWeb } from './ComputerScreenWeb';
import { ComputerKeyboardBar } from './ComputerKeyboardBar';
import { ComputerOrientationController, computerOrientationHost } from './computer-orientation';

@ComponentV2
export struct ComputerPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param botId: string = '';
  @Param name: string = '';
  @Param spaceId: string = '';
  @Local session: ComputerSession = new ComputerSession(computerSessionDeps(), computerSessionTimers());
  @Local computerOpen: boolean = false;
  @Local landscape: boolean = false;
  @Local keyboardSession: number = 1;
  @Local topInset: number = 32;
  private keyboard = new ComputerKeyboardBridge();
  private orientation = new ComputerOrientationController();
  private active = false;
  private shownOnce = false;
  private offSpace: (() => void) | null = null;
  private offForeground: (() => void) | null = null;

  aboutToAppear(): void {
    this.active = true;
    void this.readInsets();
    this.offSpace = subscribeSpaceChange((kind: string): void => {
      if (kind === 'computerUpdates' && this.active) void this.session.refresh(false);
    });
    this.offForeground = foreground.subscribe((active: boolean): void => {
      if (this.active) this.session.setForeground(active);
    });
    this.session.start(this.botId);
    this.session.setForeground(foreground.foreground);
  }

  aboutToDisappear(): void {
    this.active = false;
    this.offSpace?.();
    this.offForeground?.();
    this.offSpace = null;
    this.offForeground = null;
    this.session.dispose();
    this.keyboard.reset();
    this.computerOpen = false;
    this.landscape = false;
    void this.orientation.restore();
  }

  private async readInsets(): Promise<void> {
    const ui = this.getUIContext();
    const context = ui.getHostContext();
    if (!context) return;
    try {
      const host = await window.getLastWindow(context);
      const area = host.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      if (this.active) this.topInset = ui.px2vp(area.topRect.height);
    } catch (err) {
      // The default inset keeps the full-screen header reachable until a window is available.
    }
  }

  private onShown(): void {
    if (this.shownOnce && this.active) void this.session.refresh(true);
    this.shownOnce = true;
  }

  private botName(): string {
    return this.name || t('Bot');
  }

  private title(): string {
    return t(computerTitle(this.session.status), { 'name': this.botName() });
  }

  private embeddedUrl(): string | null {
    return embeddableScreenUrl(this.session.screenUrl, currentApiBase());
  }

  private loadedUrl(): string {
    return embeddableScreenUrl(this.session.loadedScreenUrl, currentApiBase()) ?? '';
  }

  private bootPending(): boolean {
    return this.session.booting || this.session.status?.state === 'booting';
  }

  private unreachable(): boolean {
    return this.session.status?.state === 'running' && this.session.screenUrl !== null
      && this.embeddedUrl() === null;
  }

  private placeholder(): string {
    if (this.unreachable()) return t('Could not load the desktop. This device cannot reach the screen URL.');
    if (this.session.screenError) return this.session.screenError;
    return t(computerPreviewMessage(this.session.status?.state ?? '', this.session.booting));
  }

  private controlText(): string {
    const msgid = computerControlText(this.session.status);
    return t(msgid, { 'name': this.session.status?.busyBotName ?? this.botName() });
  }

  private awakeValue(): string {
    const until = this.session.status?.awakeUntil;
    if (!until) return t('Automatic sleep');
    const date = new Date(until);
    if (Number.isNaN(date.getTime())) return t('Automatic sleep');
    const time = new Intl.DateTimeFormat(currentLocale(), {
      weekday: 'short', hour: 'numeric', minute: '2-digit',
    }).format(date);
    return t('Until {time}', { 'time': time });
  }

  private awakeChoices(): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [];
    for (const hours of [0, 1, 4, 8, 24]) {
      const choice: ModelMenuChoice = {
        key: String(hours),
        label: hours === 0 ? t('Automatic sleep') : hours === 1 ? t('1 hour') : t('{hours} hours', { 'hours': hours }),
      };
      choices.push(choice);
    }
    return choices;
  }

  private async keepAwake(key: string): Promise<void> {
    await this.session.keepAwake(Number(key));
  }

  private async open(takeControl: boolean): Promise<void> {
    this.keyboard.reset();
    this.keyboardSession += 1;
    const opened = await this.session.openComputer(takeControl).catch((): boolean => false);
    if (opened && this.active) {
      this.computerOpen = true;
      this.landscape = false;
    }
  }

  private closeFull(): void {
    this.computerOpen = false;
    void this.session.closeComputer();
    this.keyboard.reset();
    this.landscape = false;
    void this.orientation.restore();
  }

  private async release(reason?: string): Promise<void> {
    this.keyboardSession += 1;
    const released = await this.session.releaseComputer(reason);
    if (released && this.active) {
      this.computerOpen = false;
      this.landscape = false;
      await this.orientation.restore();
    }
  }

  private async toggleOrientation(): Promise<void> {
    if (this.landscape) {
      this.landscape = false;
      await this.orientation.restore();
      return;
    }
    const context = this.getUIContext().getHostContext();
    if (context === undefined) return;
    const host = await computerOrientationHost(context);
    if (host === null || !this.active || !this.computerOpen) return;
    this.landscape = true;
    const applied = await this.orientation.landscape(host);
    if (!applied) this.landscape = false;
  }

  private reconnect(): void {
    this.keyboard.reset();
    this.keyboardSession += 1;
    void this.session.reloadScreen(true);
  }

  private command(command: ComputerKeyboardCommand): void {
    if (!this.computerOpen || this.session.releasing || !this.session.hasControl()) return;
    this.session.noteInput();
    this.keyboard.push(command);
  }

  @Builder
  releaseActions() {
    if (this.session.status?.takeoverRequested) {
      Row({ space: 8 }) {
        Button(t('Skip'), { type: ButtonType.Capsule })
          .layoutWeight(1).height(44)
          .fontColor(appearance.tokens().foreground).backgroundColor(appearance.tokens().muted)
          .enabled(!this.session.releasing)
          .onClick((): void => { void this.release('skipped'); })
        Button(t('I’m done'), { type: ButtonType.Capsule })
          .layoutWeight(1).height(44)
          .fontColor(appearance.tokens().primaryForeground).backgroundColor(appearance.tokens().primary)
          .enabled(!this.session.releasing)
          .onClick((): void => { void this.release('done'); })
      }
    } else {
      Button(t('Hand back control'), { type: ButtonType.Capsule })
        .height(44)
        .fontColor(appearance.tokens().foreground).backgroundColor(appearance.tokens().muted)
        .enabled(!this.session.releasing)
        .onClick((): void => { void this.release(); })
    }
  }

  @Builder
  preview() {
    Stack() {
      if (this.computerOpen) {
        Row() {
          Text(t('Open in full window'))
            .fontSize(typeScale.body.fontSize).fontColor(appearance.tokens().mutedForeground)
        }.width('100%').height('100%').justifyContent(FlexAlign.Center)
      } else if (this.session.foreground && this.session.status?.state === 'running'
        && this.embeddedUrl() !== null && !this.session.screenError) {
        ComputerScreenWeb({
          url: this.embeddedUrl()!, interactive: false, nativeKeyboard: false,
          reloadKey: this.session.reloadKey, keyboard: this.keyboard,
          onState: (state: ComputerScreenState): void => { this.session.onScreenState(state); },
          onLoadStart: (): void => { this.session.onScreenLoadStart(); },
          onRendererLost: (): void => { this.session.onRendererLost(); },
          onError: (): void => { this.session.onScreenError(); },
        })
      } else {
        Column({ space: 12 }) {
          if (this.bootPending()) {
            LoadingProgress().width(32).height(32).color(appearance.tokens().mutedForeground)
          }
          Text(this.placeholder())
            .fontSize(typeScale.body.fontSize).fontColor(appearance.tokens().mutedForeground)
            .textAlign(TextAlign.Center)
        }.width('100%').height('100%').justifyContent(FlexAlign.Center).padding(16)
      }
      Column()
        .id('computer-preview')
        .width('100%').height('100%')
        .accessibilityText(this.bootPending() ? this.placeholder() : t('Open computer'))
        .enabled(!this.bootPending())
        .onClick((): void => { void this.open(false); })
    }
    .width('100%').height(360)
    .clip(true).borderRadius(14)
    .backgroundColor(appearance.tokens().card)
  }

  @Builder
  awakeRow() {
    if (this.session.status?.computerId && this.session.status.awakeUntil !== undefined) {
      Column() {
        ModelMenuRow({
          label: t('Keep computer awake'), value: this.awakeValue(),
          detail: t('Uses computer hours while idle.'), choices: this.awakeChoices(),
          disabled: this.session.keepingAwake || this.session.switching || this.bootPending(),
          onSelect: (key: string): void => { void this.keepAwake(key); },
        })
      }.id('computer-awake').width('100%').clip(true).borderRadius(12)
    }
  }

  @Builder
  modePicker() {
    Column({ space: 8 }) {
      Text(t('Computer'))
        .fontSize(typeScale.cardTitle.fontSize).fontWeight(FontWeight.Medium)
        .fontColor(appearance.tokens().foreground).width('100%')
      Row({ space: 8 }) {
        Button(t('Team'), { type: ButtonType.Capsule })
          .id('computer-mode-team').layoutWeight(1).height(44)
          .fontColor(this.session.status?.mode === 'team'
            ? appearance.tokens().primaryForeground : appearance.tokens().foreground)
          .backgroundColor(this.session.status?.mode === 'team'
            ? appearance.tokens().primary : appearance.tokens().muted)
          .enabled(!this.session.switching && !this.bootPending())
          .onClick((): void => { void this.session.setMode('team'); })
        Button(t('Private'), { type: ButtonType.Capsule })
          .id('computer-mode-private').layoutWeight(1).height(44)
          .fontColor(this.session.status?.mode === 'dedicated'
            ? appearance.tokens().primaryForeground : appearance.tokens().foreground)
          .backgroundColor(this.session.status?.mode === 'dedicated'
            ? appearance.tokens().primary : appearance.tokens().muted)
          .enabled(!this.session.switching && !this.bootPending())
          .onClick((): void => { void this.session.setMode('dedicated'); })
      }.width('100%')
    }
    .width('100%').padding(16).borderRadius(14).backgroundColor(appearance.tokens().card)
  }

  @Builder
  fullScreen() {
    Column() {
      Row({ space: 8 }) {
        Text(this.title())
          .fontSize(typeScale.body.fontSize).fontWeight(FontWeight.Medium)
          .fontColor(appearance.tokens().foreground).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        if (this.session.hasControl()) {
          if (!this.session.status?.takeoverRequested) this.releaseActions()
        } else {
          Button(t('Take control'), { type: ButtonType.Capsule })
            .id('computer-full-take-control')
            .height(44).fontColor(appearance.tokens().foreground)
            .backgroundColor(appearance.tokens().muted)
            .onClick((): void => { void this.open(true); })
        }
        Button(this.landscape ? t('Portrait') : t('Landscape'), { type: ButtonType.Capsule })
          .id('computer-orientation').height(44)
          .fontColor(appearance.tokens().foreground).backgroundColor(appearance.tokens().muted)
          .onClick((): void => { void this.toggleOrientation(); })
        Button('×', { type: ButtonType.Circle })
          .id('computer-close').width(44).height(44).fontSize(24)
          .fontColor(appearance.tokens().foreground).backgroundColor(appearance.tokens().muted)
          .accessibilityText(t('Close computer'))
          .onClick((): void => { this.closeFull(); })
      }
      .width('100%').constraintSize({ minHeight: 52 })
      .padding({ left: 12, right: 12, top: 4, bottom: 4 })
      .borderWidth({ bottom: 1 }).borderColor(appearance.tokens().border)
      if (this.session.hasControl() && this.session.status?.takeoverRequested) {
        Column() {
          this.releaseActions()
        }.width('100%').padding({ left: 12, right: 12, bottom: 8 })
      }
      if (this.session.hasControl() && this.session.status?.shared === true) {
        Text(t('Sites you sign in to stay signed in for everyone in this space'))
          .fontSize(typeScale.caption.fontSize).fontColor(appearance.tokens().mutedForeground)
          .width('100%').padding({ left: 14, right: 14, bottom: 4 })
      }
      Stack() {
        if (this.session.foreground && this.loadedUrl() && !this.session.screenError) {
          if (this.session.hasControl()) {
            ComputerScreenWeb({
              url: this.loadedUrl(), interactive: true, nativeKeyboard: true,
              keyboardSession: String(this.keyboardSession), reloadKey: this.session.reloadKey,
              keyboard: this.keyboard,
              onState: (state: ComputerScreenState): void => { this.session.onScreenState(state); },
              onLoadStart: (): void => { this.session.onScreenLoadStart(); },
              onRendererLost: (): void => { this.session.onRendererLost(); },
              onError: (): void => { this.session.onScreenError(); },
              onInput: (): void => { this.session.noteInput(); },
            })
          } else {
            ComputerScreenWeb({
              url: this.loadedUrl(), interactive: false, nativeKeyboard: false,
              reloadKey: this.session.reloadKey, keyboard: this.keyboard,
              onState: (state: ComputerScreenState): void => { this.session.onScreenState(state); },
              onLoadStart: (): void => { this.session.onScreenLoadStart(); },
              onRendererLost: (): void => { this.session.onRendererLost(); },
              onError: (): void => { this.session.onScreenError(); },
            })
          }
        } else {
          Column({ space: 12 }) {
            Text(this.placeholder()).fontColor(appearance.tokens().mutedForeground)
              .textAlign(TextAlign.Center)
            if (this.session.screenError || this.unreachable()) {
              ActionButton({ label: t('Reconnect'), kind: 'primary', onTap: (): void => { this.reconnect(); } })
                .width(180)
            }
          }.width('100%').height('100%').justifyContent(FlexAlign.Center).padding(16)
        }
      }.layoutWeight(1).width('100%').backgroundColor(appearance.tokens().card)
      if (this.session.hasControl()) {
        ComputerKeyboardBar({
          active: this.computerOpen && !this.session.releasing,
          onCommand: (command: ComputerKeyboardCommand): void => { this.command(command); },
        })
      }
    }
    .width('100%').height('100%').backgroundColor(appearance.tokens().background)
    .padding({ top: this.topInset })
  }

  build() {
    NavDestination() {
      Column({ space: 16 }) {
        ModelPageHeader({ title: this.title(), onBack: (): void => { this.stack.pop(); } })
        Scroll() {
          Column({ space: 16 }) {
            if (this.session.canRetry() && this.session.status?.state !== 'running') {
              Text(t('Couldn’t start the computer'))
                .fontSize(typeScale.cardTitle.fontSize).fontWeight(FontWeight.Bold)
                .fontColor(appearance.tokens().destructive).width('100%')
              Text(t('Something went wrong while it was starting. Try again in a moment.'))
                .fontSize(typeScale.secondary.fontSize).fontColor(appearance.tokens().mutedForeground)
                .width('100%')
            }
            if (this.session.error) {
              Text(this.session.error).fontSize(typeScale.secondary.fontSize)
                .fontColor(appearance.tokens().mutedForeground).width('100%')
            }
            if (this.unreachable() || (this.session.status?.state === 'running'
              && this.session.screenOriginError && this.session.screenError)) {
              ActionButton({ label: t('Reconnect'), kind: 'primary', onTap: (): void => { this.reconnect(); } })
            }
            // No Upgrade link: upstream opens /billing, which is B10's Harmony destination.
            if (this.session.canRetry()) {
              ActionButton({ label: t('Try again'), kind: 'primary', busy: this.session.booting,
                onTap: (): void => { void this.session.retryBoot().catch((): void => {}); } })
            }
            this.preview()
            Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
              Text(this.controlText()).fontSize(typeScale.body.fontSize)
                .fontColor(appearance.tokens().mutedForeground).padding(8)
              if (this.session.hasControl()) {
                this.releaseActions()
              } else {
                Button(t('Take control'), { type: ButtonType.Capsule })
                  .id('computer-take-control').height(44)
                  .fontColor(appearance.tokens().foreground).backgroundColor(appearance.tokens().muted)
                  .enabled(!this.bootPending())
                  .onClick((): void => { void this.open(true); })
              }
            }.width('100%')
            if (this.session.status?.diskFullPercent !== undefined) {
              Column({ space: 8 }) {
                Text(t('Computer is {percent}% full', { 'percent': this.session.status!.diskFullPercent! }))
                  .fontSize(typeScale.body.fontSize).fontColor(appearance.tokens().warning).width('100%')
                Row({ space: 8 }) {
                  Column() {
                    ActionButton({ label: t('Dismiss'), kind: 'secondary',
                      onTap: (): void => { this.session.dismissDiskWarning(); } })
                  }.layoutWeight(1)
                  Column() {
                    ActionButton({ label: t('Clean up'), kind: 'primary', busy: this.session.cleaning,
                      onTap: (): void => { void this.session.cleanUpDisk(); } })
                  }.layoutWeight(1)
                }.width('100%')
              }.width('100%')
            }
            this.awakeRow()
            this.modePicker()
            // B08b insertion map: keep this section empty to match Expo. Update progress belongs in
            // Index after Navigation/before VoicePlayerBar; repair/home rows follow BotSettingsPage's
            // Model group; default size belongs in the computers settings destination.
          }
          .width('100%').padding({ bottom: 32 })
        }.layoutWeight(1).width('100%').scrollBar(BarState.Off).align(Alignment.Top)
      }
      .width('100%').height('100%').padding({ left: 16, right: 16, top: 12 })
      .backgroundColor(appearance.tokens().background)
      .bindContentCover($$this.computerOpen, this.fullScreen(), {
        onDisappear: (): void => {
          void this.session.closeComputer();
          this.keyboard.reset();
          this.landscape = false;
          void this.orientation.restore();
        },
      })
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
    .onShown((): void => { this.onShown(); })
  }
}
