// Chat computer request card, aligned with mobile ComputerCard: image preview while pending,
// settled folding, and only the person asked may send Skip or I'm done.
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { LengthMetrics } from '@kit.ArkUI';
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { t } from '../../i18n/i18n';
import { rpc } from '../../net/rpc';
import { errorText, RpcError } from '../../net/errors';
import { foreground } from '../../realtime/foreground';
import { plainTextFromMarkdown } from '../../thread/markdown-plain';
import { MarkdownText } from '../chat/bubble-markdown';
import {
  computerCardCanAnswer, computerCardLabel, computerPreviewBody, decodeComputerPreview,
  releaseComputerCard,
} from './computer-rules';
import type { ComputerCardReleaseRequest } from './computer-rules';

@ComponentV2
export struct ComputerCardView {
  @Param state: string = '';
  @Param text: string = '';
  @Param botId: string = '';
  @Param runId: string = '';
  @Param canRelease: boolean = false;
  @Param readOnly: boolean = false;
  @Event onOpen: () => void = (): void => {};
  @Local expanded: boolean = false;
  @Local releasing: boolean = false;
  @Local preview: image.PixelMap | null = null;
  private active = false;
  private generation = 0;
  private offForeground: (() => void) | null = null;

  aboutToAppear(): void {
    this.active = true;
    this.offForeground = foreground.subscribe((active: boolean): void => {
      if (active && this.active) void this.loadPreview();
    });
    void this.loadPreview();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.generation += 1;
    this.offForeground?.();
    this.offForeground = null;
    this.releasePreview();
  }

  @Monitor('runId')
  onRunChange(): void {
    this.expanded = false;
    void this.loadPreview();
  }

  @Monitor('state')
  onStateChange(): void {
    void this.loadPreview();
  }

  @Monitor('readOnly')
  onReadOnlyChange(): void {
    void this.loadPreview();
  }

  private pending(): boolean {
    return this.state === 'Needs you';
  }

  private open(): boolean {
    return this.pending() || this.expanded;
  }

  private label(): string {
    return t(computerCardLabel(this.state, this.canRelease));
  }

  private canAct(): boolean {
    return this.botId !== '' && !this.readOnly;
  }

  private canAnswer(): boolean {
    return computerCardCanAnswer(this.state, this.canRelease, this.botId, this.runId, this.readOnly);
  }

  private releasePreview(): void {
    this.preview?.release();
    this.preview = null;
  }

  private async loadPreview(): Promise<void> {
    const generation = ++this.generation;
    this.releasePreview();
    if (!this.pending() || this.readOnly || !this.botId || !this.runId || !foreground.foreground) return;
    const body = computerPreviewBody(this.botId, this.runId);
    try {
      const decoded = decodeComputerPreview(await rpc('computer/preview', body));
      const source = decoded?.image ?? null;
      if (source === null) return;
      const match = /^data:image\/(?:png|jpeg|webp);base64,([A-Za-z0-9+/]+={0,2})$/.exec(source);
      if (match === null) return;
      const bytes = new util.Base64Helper().decodeSync(match[1]);
      const decoder = image.createImageSource(bytes.buffer as ArrayBuffer);
      let bitmap: image.PixelMap;
      try {
        bitmap = await decoder.createPixelMap();
      } finally {
        await decoder.release();
      }
      if (!this.active || generation !== this.generation || !this.pending() || this.readOnly) {
        bitmap.release();
        return;
      }
      this.preview = bitmap;
    } catch (err) {
      // A waiting card remains actionable without its optional still.
    }
  }

  private release(reason: string): void {
    if (!this.canAnswer() || this.releasing) return;
    this.releasing = true;
    const request: ComputerCardReleaseRequest = {
      state: this.state, canRelease: this.canRelease, botId: this.botId, runId: this.runId,
      readOnly: this.readOnly, reason: reason,
    };
    releaseComputerCard(request, (body: Record<string, Object>): Promise<Object> =>
      rpc('computer/release', body)).catch((err: Error): void => {
      this.releasing = false;
      this.getUIContext().showAlertDialog({
        title: t('Could not continue'),
        message: errorText(err instanceof RpcError ? err : new RpcError(String(err))),
        confirm: { value: t('OK'), action: (): void => {} },
      });
    });
    // Success stays busy until the thread's settled block replaces this one, preventing a double answer.
  }

  @Builder
  header() {
    Row({ space: 8 }) {
      Row() {
        SymbolGlyph($r('sys.symbol.computer'))
          .fontSize('16vp').fontColor([appearance.tokens().mutedForeground])
      }
      .width(28).height(28).borderRadius(7).backgroundColor(appearance.tokens().muted)
      .justifyContent(FlexAlign.Center)
      Text(t('Computer')).fontSize(typeScale.cardTitle.fontSize)
        .fontColor(appearance.tokens().foreground)
      if (!this.open()) {
        Text(`${this.label()} · ${plainTextFromMarkdown(this.text)}`)
          .fontSize(typeScale.caption.fontSize).fontColor(appearance.tokens().mutedForeground)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      }
    }.width('100%')
  }

  build() {
    Column({ space: 10 }) {
      if (this.pending()) {
        this.header()
      } else {
        Column() {
          this.header()
        }
        .width('100%').constraintSize({ minHeight: 44 })
        .accessibilityText(`${t('Computer')}, ${this.label()}`)
        .onClick((): void => { this.expanded = !this.expanded; })
      }
      if (this.open()) {
        Text(this.label()).fontSize(typeScale.cardTitle.fontSize)
          .fontColor(appearance.tokens().foreground).width('100%')
        if (this.text) {
          Column() {
            MarkdownText({ text: this.text, color: appearance.tokens().foreground })
          }
          .width('100%').alignItems(HorizontalAlign.Start)
        }
        if (this.pending() && this.preview !== null) {
          Image(this.preview)
            .id('computer-card-preview')
            .width('100%').aspectRatio(1.6).objectFit(ImageFit.Contain)
            .borderRadius(10).borderWidth(1).borderColor(appearance.tokens().border)
            .backgroundColor(appearance.tokens().background)
            .enabled(this.canAct())
            .onClick((): void => { if (this.canAct()) this.onOpen(); })
        }
        if (this.canAct()) {
          if (this.canAnswer()) {
            Flex({
              wrap: FlexWrap.Wrap, justifyContent: FlexAlign.End,
              space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) },
            }) {
              Button(t('Skip'), { type: ButtonType.Capsule })
                .height(36).enabled(!this.releasing)
                .fontSize(typeScale.secondary.fontSize)
                .fontColor(appearance.tokens().foreground).backgroundColor(appearance.tokens().muted)
                .onClick((): void => { this.release('skipped'); })
              Button(t('I’m done'), { type: ButtonType.Capsule })
                .height(36).enabled(!this.releasing)
                .fontSize(typeScale.secondary.fontSize)
                .fontColor(appearance.tokens().foreground).backgroundColor(appearance.tokens().muted)
                .onClick((): void => { this.release('done'); })
              Button(t('Open computer'), { type: ButtonType.Capsule })
                .id('computer-card-open').height(36).enabled(!this.releasing)
                .fontSize(typeScale.secondary.fontSize)
                .fontColor(appearance.tokens().primaryForeground).backgroundColor(appearance.tokens().primary)
                .onClick((): void => { this.onOpen(); })
            }.width('100%')
          } else {
            Button(t('Open computer'), { type: ButtonType.Capsule })
              .id('computer-card-open-single').width('100%').height(46)
              .fontColor(this.pending() ? appearance.tokens().primaryForeground : appearance.tokens().foreground)
              .backgroundColor(this.pending() ? appearance.tokens().primary : appearance.tokens().muted)
              .onClick((): void => { this.onOpen(); })
          }
        }
      }
    }
    .id('computer-card')
    .width('100%').padding(12)
    .borderRadius(12).borderWidth(1).borderColor(appearance.tokens().border)
    .backgroundColor(appearance.tokens().card)
  }
}
