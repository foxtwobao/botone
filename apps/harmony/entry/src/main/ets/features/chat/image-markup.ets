import { fileUri } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import type { ArtifactRef } from '../../net/artifact-cache';
import { fitImageSize } from '../../thread/attachments';
import { newClientNonce } from '../../thread/thread-send';
import { IMAGE_MARK_NOTE_MAX_LENGTH, imageMarkAnchor, imageMarkPointAt, ImageMarkupModel } from '../artifacts/image-markup-model';
import { sendImageMarkup } from '../artifacts/image-markup-send';
import type { ImageMark, ImageMarkPoint, ImageMarkTool } from '../artifacts/image-markup-model';

const MARK_COLOR = '#ff3b30';
const MARK_EDGE = '#ffffff';

@ComponentV2
export struct ImageMarkupEditor {
  @Param path: string = '';
  @Param reference: ArtifactRef = { botId: '', groupId: '', artifactId: '', mimeType: '' };
  @Param messageId: string = '';
  @Event onCancel: () => void = (): void => {};
  @Event onSent: () => void = (): void => {};
  @Local revision: number = 0;
  @Local sending: boolean = false;
  @Local areaWidth: number = 0;
  @Local areaHeight: number = 0;
  @Local naturalWidth: number = 1;
  @Local naturalHeight: number = 1;
  @Local imageFailed: boolean = false;
  private model: ImageMarkupModel = new ImageMarkupModel();
  private markedNonce: string = '';
  private sendNonce: string = '';
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    void this.readSize();
  }

  aboutToDisappear(): void {
    this.active = false;
  }

  private async readSize(): Promise<void> {
    try {
      const source = image.createImageSource(this.path);
      const size = (await source.getImageInfo()).size;
      await source.release();
      if (this.active) {
        this.naturalWidth = size.width;
        this.naturalHeight = size.height;
      }
    } catch (err) {
      if (this.active) this.imageFailed = true;
    }
  }

  private fittedWidth(): number {
    return fitImageSize(this.naturalWidth, this.naturalHeight, this.areaWidth, this.areaHeight).width;
  }

  private fittedHeight(): number {
    return fitImageSize(this.naturalWidth, this.naturalHeight, this.areaWidth, this.areaHeight).height;
  }

  private changedMarks(): void {
    this.markedNonce = '';
    this.sendNonce = '';
    this.revision += 1;
  }

  // The pointer-independent model is plain; revision is its notification to each Builder scope.
  @Computed get visibleMarks(): ImageMark[] {
    void this.revision;
    return this.model.shown;
  }

  @Computed get marks(): ImageMark[] {
    void this.revision;
    return this.model.marks;
  }

  @Computed get currentTool(): ImageMarkTool {
    void this.revision;
    return this.model.tool;
  }

  @Computed get message(): string {
    void this.revision;
    return this.model.message;
  }

  private point(event: GestureEvent): ImageMarkPoint {
    const finger = event.fingerList[0];
    return imageMarkPointAt(finger?.localX ?? 0, finger?.localY ?? 0, this.fittedWidth(), this.fittedHeight());
  }

  private commands(mark: ImageMark): string {
    const width = this.fittedWidth();
    const height = this.fittedHeight();
    if (mark.kind === 'stroke') {
      return (mark.points ?? []).map((point: ImageMarkPoint, index: number): string =>
        `${index === 0 ? 'M' : 'L'}${point[0] * width} ${point[1] * height}`).join(' ');
    }
    if (mark.kind === 'box') {
      const from = mark.from ?? [0, 0];
      const to = mark.to ?? from;
      const x = Math.min(from[0], to[0]) * width;
      const y = Math.min(from[1], to[1]) * height;
      return `M${x} ${y} H${Math.max(from[0], to[0]) * width} V${Math.max(from[1], to[1]) * height} H${x} Z`;
    }
    return '';
  }

  private async send(): Promise<void> {
    if (this.sending || !this.model.message || this.marks.length === 0) return;
    this.sending = true;
    if (!this.markedNonce) this.markedNonce = newClientNonce();
    if (!this.sendNonce) this.sendNonce = newClientNonce();
    try {
      const sent = await sendImageMarkup(this.reference, this.model, this.messageId,
        this.markedNonce, this.sendNonce, (): boolean => this.active);
      if (sent && this.active) this.onSent();
    } catch (err) {
      if (this.active) {
        this.getUIContext().showAlertDialog({ title: t('Could not send'), message: t('Try again.'),
          confirm: { value: t('OK'), action: (): void => {} } });
      }
    } finally {
      this.sending = false;
    }
  }

  @Builder
  toolPicker() {
    Row({ space: 4 }) {
      ForEach(['stroke', 'box', 'pin'] as ImageMarkTool[], (tool: ImageMarkTool): void => {
        Text(tool === 'stroke' ? t('Draw') : tool === 'box' ? t('Box') : t('Pin'))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(this.currentTool === tool ? appearance.tokens().foreground : appearance.tokens().mutedForeground)
          .textAlign(TextAlign.Center)
          .padding({ top: 8, bottom: 8 })
          .layoutWeight(1)
          .borderRadius(9)
          .backgroundColor(this.currentTool === tool ? appearance.tokens().background : Color.Transparent)
          .onClick((): void => {
            this.model.setTool(tool);
            this.revision += 1;
          })
      }, (tool: ImageMarkTool): string => tool)
    }
    .layoutWeight(1)
    .padding(4)
    .backgroundColor(appearance.tokens().muted)
    .borderRadius(12)
  }

  @Builder
  markLayer(mark: ImageMark, index: number) {
    if (mark.kind !== 'pin') {
      Path()
        .commands(this.commands(mark))
        .fill(Color.Transparent)
        .stroke(MARK_EDGE)
        .strokeWidth(6)
        .strokeLineCap(LineCapStyle.Round)
        .strokeLineJoin(LineJoinStyle.Round)
        .width(this.fittedWidth()).height(this.fittedHeight())
      Path()
        .commands(this.commands(mark))
        .fill(Color.Transparent)
        .stroke(MARK_COLOR)
        .strokeWidth(3)
        .strokeLineCap(LineCapStyle.Round)
        .strokeLineJoin(LineJoinStyle.Round)
        .width(this.fittedWidth()).height(this.fittedHeight())
    }
    Text(String(index + 1))
      .fontSize(12)
      .fontWeight(FontWeight.Medium)
      .fontColor(MARK_EDGE)
      .textAlign(TextAlign.Center)
      .width(24).height(24)
      .backgroundColor(MARK_COLOR)
      .border({ width: 2, color: MARK_EDGE, radius: 12 })
      .position({ x: imageMarkAnchor(mark)[0] * this.fittedWidth() - 12,
        y: imageMarkAnchor(mark)[1] * this.fittedHeight() - 12 })
  }

  build() {
    Column() {
      Stack() {
        if (!this.imageFailed && this.areaWidth > 0 && this.areaHeight > 0) {
          Stack() {
            Image(fileUri.getUriFromPath(this.path))
              .width(this.fittedWidth()).height(this.fittedHeight())
              .objectFit(ImageFit.Fill)
              .onError((): void => { this.imageFailed = true; })
            ForEach(this.visibleMarks, (mark: ImageMark, index: number): void => {
              this.markLayer(mark, index)
            }, (mark: ImageMark, index: number): string => `${index}:${mark.kind}:${this.revision}`)
          }
          .width(this.fittedWidth()).height(this.fittedHeight())
          .gesture(PanGesture({ fingers: 1, distance: 0 })
            .onActionStart((event: GestureEvent): void => {
              if (!this.sending && this.model.start(this.point(event))) this.revision += 1;
            })
            .onActionUpdate((event: GestureEvent): void => {
              this.model.extend(this.point(event));
              this.revision += 1;
            })
            .onActionEnd((): void => {
              if (this.model.finish(true)) this.changedMarks();
              else this.revision += 1;
            })
            .onActionCancel((): void => {
              this.model.finish(false);
              this.revision += 1;
            }))
        } else if (this.imageFailed) {
          Text(t('Could not load image')).fontColor(Color.White)
        } else {
          LoadingProgress().width(28).height(28).color(Color.White)
        }
      }
      .width('100%')
      .layoutWeight(1)
      .alignContent(Alignment.Center)
      .onAreaChange((_old: Area, area: Area): void => {
        this.areaWidth = area.width as number;
        this.areaHeight = area.height as number;
      })
      Column({ space: 10 }) {
        if (this.marks.length > 0) {
          Scroll() {
            Column({ space: 8 }) {
              ForEach(this.marks, (_mark: ImageMark, index: number): void => {
                Row({ space: 8 }) {
                  Text(String(index + 1))
                    .fontSize(12).fontColor(MARK_EDGE).textAlign(TextAlign.Center)
                    .width(24).height(24).backgroundColor(MARK_COLOR)
                    .border({ width: 2, color: MARK_EDGE, radius: 12 })
                  TextInput({ text: this.model.notes[index] ?? '', placeholder: t('What should change?') })
                    .layoutWeight(1)
                    .height(42)
                    .maxLength(IMAGE_MARK_NOTE_MAX_LENGTH)
                    .fontSize(typeScale.body.fontSize)
                    .fontColor(appearance.tokens().foreground)
                    .placeholderColor(appearance.tokens().faintForeground)
                    .backgroundColor(appearance.tokens().background)
                    .accessibilityText(`${t('Note')} ${index + 1}`)
                    .enabled(!this.sending)
                    .onChange((value: string): void => {
                      this.model.setNote(index, value);
                      this.sendNonce = '';
                      this.revision += 1;
                    })
                }
                .width('100%')
              }, (_mark: ImageMark, index: number): string => `${index}`)
            }
          }
          .width('100%')
          .constraintSize({ maxHeight: 160 })
          .scrollBar(BarState.Off)
        }
        Row({ space: 8 }) {
          this.toolPicker()
          Text(t('Undo'))
            .fontSize(typeScale.body.fontSize)
            .fontColor(appearance.tokens().foreground)
            .opacity(this.marks.length > 0 && !this.sending ? 1 : 0.4)
            .accessibilityText(t('Undo'))
            .onClick((): void => {
              if (this.marks.length > 0 && !this.sending) {
                this.model.undo();
                this.changedMarks();
              }
            })
          Text(t('Clear'))
            .fontSize(typeScale.body.fontSize)
            .fontColor(appearance.tokens().foreground)
            .opacity(this.marks.length > 0 && !this.sending ? 1 : 0.4)
            .accessibilityText(t('Clear'))
            .onClick((): void => {
              if (this.marks.length > 0 && !this.sending) {
                this.model.clear();
                this.changedMarks();
              }
            })
        }
        .width('100%')
        Row({ space: 10 }) {
          ActionButton({ label: t('Cancel'), kind: 'secondary', disabled: this.sending,
            onTap: (): void => { this.onCancel(); } }).layoutWeight(1)
          ActionButton({ label: t('Send'), busy: this.sending,
            disabled: this.imageFailed || !this.message || this.marks.length === 0,
            onTap: (): void => { void this.send(); } }).layoutWeight(1)
        }
        .width('100%')
      }
      .padding(12)
      .margin({ left: 12, right: 12, bottom: 8 })
      .backgroundColor(appearance.tokens().card)
      .borderRadius(16)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
  }
}
