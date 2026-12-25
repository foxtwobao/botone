import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import type { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { PdfView, pdfService, pdfViewManager } from '@kit.PDFKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { t } from '../../i18n/i18n';
import { currentScope } from '../../query/query-cache';
import { appearance } from '../../uikit/theme';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { typeScale } from '../../uikit/tokens.generated';
import { attachmentExtensionForMimeType, attachmentStoredName } from '../../thread/attachments';
import { cachedArtifactPath } from '../../net/artifact-cache';
import type { ArtifactRef } from '../../net/artifact-cache';

/** The system "save as" dialog; false when the saver is dismissed without a destination. */
export async function saveFile(context: common.UIAbilityContext, path: string, name: string,
  mimeType: string, scope: string): Promise<boolean> {
  try {
    // The local copy has a safe extension derived from the declared MIME, never from a path.
    const ext = attachmentExtensionForMimeType(mimeType);
    const clean = attachmentStoredName(name, mimeType).replace(/[\\/\u0000-\u001f\u007f]/g, '_').trim();
    const stem = clean.replace(/^\.+/, '').slice(0, 76) || t('File');
    const basename = !ext || stem.toLowerCase().endsWith(ext) ? stem : `${stem}${ext}`;
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [basename];
    const uris = await new picker.DocumentViewPicker(context).save(options);
    if (uris.length === 0 || currentScope() !== scope) {
      return false;
    }
    const dest = await fs.open(uris[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try {
      await fs.copyFile(path, dest.fd);
    } finally {
      await fs.close(dest);
    }
    return true;
  } catch (err) {
    throw new Error(t('Could not save'));
  }
}

/** The image viewer's zoom range, and where a double tap lands. */
const MIN_ZOOM = 1;
const MAX_ZOOM = 4;
const DOUBLE_TAP_ZOOM = 2.5;
/** White on white would hide the photo viewer's controls: they sit on a translucent disc instead. */
const PHOTO_CONTROL_FILL = '#33FFFFFF';

@ComponentV2
export struct AttachmentViewer {
  @Param reference: ArtifactRef = { botId: '', groupId: '', artifactId: '', mimeType: '' };
  @Param name: string = '';
  @Param kind: string = '';
  @Event onClose: () => void = (): void => {};
  @Local path: string = '';
  @Local topInset: number = 32;
  @Local loadFailed: boolean = false;
  @Local previewFailed: boolean = false;
  @Local saving: boolean = false;
  @Local saveStatus: string = '';
  @Local saveFailed: boolean = false;
  /** The image's zoom, 1 being fitted to the viewer. */
  @Local zoom: number = MIN_ZOOM;
  /** How far the enlarged image has been dragged from where it sat (vp). */
  @Local panX: number = 0;
  @Local panY: number = 0;
  /** The zoom a pinch started from. */
  private pinchZoom: number = MIN_ZOOM;
  /** Where the image sat when a drag started, and its fitted size inside the viewer (vp). */
  private dragX: number = 0;
  private dragY: number = 0;
  private fittedWidth: number = 0;
  private fittedHeight: number = 0;
  private viewerWidth: number = 0;
  private viewerHeight: number = 0;
  private pdf: pdfViewManager.PdfController | null = null;
  private active: boolean = false;
  private scope: string = '';
  private restoreTimer: number = -1;

  aboutToAppear(): void {
    this.active = true;
    this.scope = currentScope();
    void this.readInsets();
    void this.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    clearTimeout(this.restoreTimer);
    this.releasePdf();
  }

  private async readInsets(): Promise<void> {
    const ui = this.getUIContext();
    const context = ui.getHostContext();
    if (!context) {
      return;
    }
    try {
      const host = await window.getLastWindow(context);
      const area = host.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      if (this.active) {
        this.topInset = ui.px2vp(area.topRect.height);
      }
    } catch (err) {
      hilog.debug(0, 'Attachments', 'Could not measure the system bars');
    }
  }

  private releasePdf(): void {
    if (this.pdf !== null) {
      try {
        this.pdf.releaseDocument();
      } catch (err) {
        hilog.warn(0, 'Attachments', 'Could not release the PDF document');
      } finally {
        this.pdf = null;
      }
    }
  }

  private async load(): Promise<void> {
    this.loadFailed = false;
    this.previewFailed = false;
    this.zoom = MIN_ZOOM;
    try {
      const context = this.getUIContext().getHostContext();
      if (!context) {
        throw new Error('No file context');
      }
      const path = await cachedArtifactPath(context, this.reference);
      if (!this.active || currentScope() !== this.scope) {
        return;
      }
      if (this.kind === 'pdf' && canIUse('SystemCapability.OfficeService.PDFService.Core')) {
        try {
          const pdf = new pdfViewManager.PdfController();
          this.pdf = pdf;
          const result = await pdf.loadDocument(path);
          if (!this.active || currentScope() !== this.scope) {
            return;
          }
          this.previewFailed = result !== pdfService.ParseResult.PARSE_SUCCESS;
        } catch (err) {
          this.previewFailed = true;
        }
        if (this.previewFailed) {
          this.releasePdf();
        }
      } else if (this.kind === 'pdf') {
        this.previewFailed = true;
      }
      this.path = path;
    } catch (err) {
      if (this.active) {
        this.loadFailed = true;
      }
    }
  }

  private async save(): Promise<void> {
    if (this.saving || currentScope() !== this.scope) {
      return;
    }
    this.saving = true;
    this.saveStatus = '';
    this.saveFailed = false;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const path = await cachedArtifactPath(context, this.reference);
      if (this.active && currentScope() === this.scope
        && await saveFile(context, path, this.name, this.reference.mimeType, this.scope) && this.active) {
        this.saveStatus = t('Saved');
        clearTimeout(this.restoreTimer);
        this.restoreTimer = setTimeout((): void => {
          this.saveStatus = '';
        }, 3000);
      }
    } catch (err) {
      this.saveFailed = true;
    } finally {
      this.saving = false;
    }
  }

  /** A photo is shown on black, as any full-screen image viewer does, in both themes; the other
   *  kinds keep the page's own surface. */
  private ink(): ResourceColor {
    return this.kind === 'image' ? Color.White : appearance.tokens().foreground;
  }

  /** Moves the picture by a drag from where it sat, as far as its edges allow: the part of it that
   *  hangs outside the viewer is all there is to bring into view, so no gap opens. */
  private dragTo(x: number, y: number): void {
    const zoomed = this.zoom > MIN_ZOOM;
    const reachX = zoomed ? Math.max(0, (this.fittedWidth * this.zoom - this.viewerWidth) / 2) : 0;
    const reachY = zoomed ? Math.max(0, (this.fittedHeight * this.zoom - this.viewerHeight) / 2) : 0;
    this.panX = Math.min(reachX, Math.max(-reachX, x));
    this.panY = Math.min(reachY, Math.max(-reachY, y));
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize('16vp')
            .fontColor([this.ink()])
        }.width(44).height(44)
          .backgroundColor(this.kind === 'image' ? PHOTO_CONTROL_FILL : appearance.tokens().muted)
          .accessibilityText(t('Close')).onClick((): void => { this.onClose(); })
        Text(this.name)
          .fontSize(typeScale.body.fontSize)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.ink())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        // In the header, whose height the buttons fix: a line of its own would move the preview.
        if (this.saveFailed || this.saveStatus) {
          Text(this.saveFailed ? t('Could not save') : this.saveStatus)
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(this.saveFailed ? appearance.tokens().destructive : this.ink())
            .maxLines(1)
        }
        if (this.path && this.kind !== 'file' && !this.previewFailed) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.arrow_down'))
              .fontSize('16vp')
              .fontColor([this.ink()])
          }.width(44).height(44)
            .backgroundColor(this.kind === 'image' ? PHOTO_CONTROL_FILL : appearance.tokens().muted)
            .accessibilityText(t('Download')).enabled(!this.saving)
            .onClick((): void => { void this.save(); })
        }
      }
      .padding({ left: 12, right: 12, top: this.topInset + 8, bottom: 8 })
      .width('100%')
      if (this.loadFailed) {
        Column({ space: 10 }) {
          ErrorText({ message: t('Could not open file') })
          ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.load(); } })
        }
        .padding(24)
      } else if (!this.path) {
        LoadingProgress().width(28).height(28).color(this.ink())
          .accessibilityText(t('Downloading…'))
      } else if (this.kind === 'image' && !this.previewFailed) {
        // Pinch to zoom, double tap to toggle between fitted and enlarged, and drag the enlarged
        // picture to reach what hangs outside the viewer. The image is clipped to its own area,
        // so however far it grows the header and its close button stay clear.
        Stack() {
          Image(fileUri.getUriFromPath(this.path))
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Contain)
            .scale({ x: this.zoom, y: this.zoom })
            .translate({ x: this.panX, y: this.panY })
            .accessibilityText(this.name)
            .onError((): void => { this.previewFailed = true; })
            .onComplete((event): void => {
              if (event && event.contentWidth > 0) {
                // The picture as drawn when fitted, in vp: what there is to drag.
                const unit = this.getUIContext().vp2px(1);
                this.fittedWidth = event.contentWidth / unit;
                this.fittedHeight = event.contentHeight / unit;
              }
            })
            .gesture(GestureGroup(GestureMode.Exclusive,
              PinchGesture({ fingers: 2 })
                .onActionStart((): void => {
                  this.pinchZoom = this.zoom;
                })
                .onActionUpdate((event: GestureEvent): void => {
                  this.zoom = Math.min(MAX_ZOOM, Math.max(MIN_ZOOM, this.pinchZoom * event.scale));
                  this.dragTo(this.panX, this.panY);
                }),
              TapGesture({ count: 2 })
                .onAction((): void => {
                  this.getUIContext().animateTo({ duration: 200, curve: Curve.EaseOut }, (): void => {
                    this.zoom = this.zoom > MIN_ZOOM ? MIN_ZOOM : DOUBLE_TAP_ZOOM;
                    this.dragTo(this.panX, this.panY);
                  });
                }),
              PanGesture({ fingers: 1 })
                .onActionStart((): void => {
                  this.dragX = this.panX;
                  this.dragY = this.panY;
                })
                .onActionUpdate((event: GestureEvent): void => {
                  // Offsets are in the picture's own coordinates, which the zoom shrinks, so the
                  // picture would lag the finger without scaling them back.
                  this.dragTo(this.dragX + event.offsetX * this.zoom, this.dragY + event.offsetY * this.zoom);
                }),
            ))
        }
        .width('100%')
        .layoutWeight(1)
        .clip(true)
        .onAreaChange((_oldValue: Area, newValue: Area): void => {
          this.viewerWidth = newValue.width as number;
          this.viewerHeight = newValue.height as number;
        })
      } else if (this.kind === 'video' && !this.previewFailed) {
        Video({ src: fileUri.getUriFromPath(this.path) })
          .width('100%')
          .layoutWeight(1)
          .objectFit(ImageFit.Contain)
          .controls(true)
          .accessibilityText(this.name)
          .onError((): void => { this.previewFailed = true; })
      } else if (this.kind === 'pdf' && this.pdf !== null && !this.previewFailed) {
        PdfView({ controller: this.pdf! }).width('100%').layoutWeight(1)
      } else {
        Column({ space: 12 }) {
          if (this.previewFailed) {
            ErrorText({ message: t(this.kind === 'pdf' ? 'Could not open this PDF.' : 'No preview for this file type.') })
          }
          ActionButton({ label: t('Download'), busy: this.saving, onTap: (): void => { void this.save(); } })
        }
        .padding(24)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.kind === 'image' ? Color.Black : appearance.tokens().background)
    // The surface runs under the system bars; the header's own top inset keeps its buttons clear.
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
