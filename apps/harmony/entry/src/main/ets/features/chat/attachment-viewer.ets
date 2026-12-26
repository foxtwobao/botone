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
import { attachmentExtensionForMimeType, attachmentStoredName, artifactPreviewKind } from '../../thread/attachments';
import { cachedArtifactPath } from '../../net/artifact-cache';
import type { ArtifactRef } from '../../net/artifact-cache';
import { shouldDismissImage } from '../artifacts/artifact-rules';
import { saveArtifactToPhotos, shareArtifact } from '../artifacts/artifact-actions';
import { ImageMarkupEditor } from './image-markup';

/** The system "save as" dialog; false when the saver is dismissed without a destination. */
export async function saveFile(context: common.UIAbilityContext, path: string, name: string,
  mimeType: string, scope: string): Promise<boolean> {
  try {
    const ext = attachmentExtensionForMimeType(mimeType);
    const clean = attachmentStoredName(name, mimeType).replace(/[\\/\u0000-\u001f\u007f]/g, '_').trim();
    const stem = clean.replace(/^\.+/, '').slice(0, 76) || t('File');
    const basename = !ext || stem.toLowerCase().endsWith(ext) ? stem : `${stem}${ext}`;
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [basename];
    const uris = await new picker.DocumentViewPicker(context).save(options);
    if (uris.length === 0 || currentScope() !== scope) return false;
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

export interface AttachmentViewerItem {
  reference: ArtifactRef;
  name: string;
}

const MIN_ZOOM = 1;
const MAX_ZOOM = 5;
const DOUBLE_TAP_ZOOM = 2.5;
const PHOTO_CONTROL_FILL = '#33FFFFFF';

@ComponentV2
struct ImageSlide {
  @Param item: AttachmentViewerItem = { reference: { botId: '', groupId: '', artifactId: '', mimeType: '' }, name: '' };
  @Event onClose: () => void = (): void => {};
  @Event onZoomChange: (zoomed: boolean) => void = (_zoomed: boolean): void => {};
  @Event onReady: (path: string) => void = (_path: string): void => {};
  @Event onDismissDrag: (offset: number) => void = (_offset: number): void => {};
  @Local path: string = '';
  @Local failed: boolean = false;
  @Local zoom: number = MIN_ZOOM;
  @Local panX: number = 0;
  @Local panY: number = 0;
  @Local dismissY: number = 0;
  private active: boolean = false;
  private pinchZoom: number = MIN_ZOOM;
  private dragX: number = 0;
  private dragY: number = 0;
  private fittedWidth: number = 0;
  private fittedHeight: number = 0;
  private viewerWidth: number = 0;
  private viewerHeight: number = 0;

  aboutToAppear(): void {
    this.active = true;
    void this.load();
  }

  aboutToDisappear(): void {
    this.active = false;
  }

  private async load(): Promise<void> {
    this.failed = false;
    try {
      const context = this.getUIContext().getHostContext();
      if (!context) throw new Error('No file context');
      const path = await cachedArtifactPath(context, this.item.reference);
      if (!this.active) return;
      this.path = path;
      this.onReady(path);
    } catch (err) {
      if (this.active) this.failed = true;
    }
  }

  private dragTo(x: number, y: number): void {
    const zoomed = this.zoom > MIN_ZOOM;
    const reachX = zoomed ? Math.max(0, (this.fittedWidth * this.zoom - this.viewerWidth) / 2) : 0;
    const reachY = zoomed ? Math.max(0, (this.fittedHeight * this.zoom - this.viewerHeight) / 2) : 0;
    this.panX = Math.min(reachX, Math.max(-reachX, x));
    this.panY = Math.min(reachY, Math.max(-reachY, y));
  }

  private resetZoom(): void {
    this.zoom = MIN_ZOOM;
    this.panX = 0;
    this.panY = 0;
    this.onZoomChange(false);
  }

  build() {
    Stack() {
      if (this.failed) {
        Column({ space: 10 }) {
          Text(t('Could not load image')).fontColor(Color.White).fontSize(typeScale.body.fontSize)
          ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.load(); } })
            .constraintSize({ maxWidth: 180 })
        }
      } else if (!this.path) {
        LoadingProgress().width(28).height(28).color(Color.White)
          .accessibilityText(t('Loading image…'))
      } else {
        Image(fileUri.getUriFromPath(this.path))
          .width('100%').height('100%').objectFit(ImageFit.Contain)
          .scale({ x: this.zoom, y: this.zoom })
          .translate({ x: this.panX, y: this.panY + this.dismissY })
          .accessibilityText(this.item.name)
          .onError((): void => { this.failed = true; })
          .onComplete((event): void => {
            if (event && event.contentWidth > 0) {
              const unit = this.getUIContext().vp2px(1);
              this.fittedWidth = event.contentWidth / unit;
              this.fittedHeight = event.contentHeight / unit;
            }
          })
          .gesture(GestureGroup(GestureMode.Exclusive,
            TapGesture({ count: 2 }).onAction((): void => {
              this.getUIContext().animateTo({ duration: 200, curve: Curve.EaseOut }, (): void => {
                const next = this.zoom > MIN_ZOOM ? MIN_ZOOM : DOUBLE_TAP_ZOOM;
                this.zoom = next;
                this.dragTo(this.panX, this.panY);
                if (next === MIN_ZOOM) this.resetZoom();
                else this.onZoomChange(true);
              });
            }),
            TapGesture({ count: 1 }).onAction((): void => {
              if (this.zoom <= MIN_ZOOM) this.onClose();
            }),
            PinchGesture({ fingers: 2 })
              .onActionStart((): void => { this.pinchZoom = this.zoom; })
              .onActionUpdate((event: GestureEvent): void => {
                this.zoom = Math.min(MAX_ZOOM, Math.max(MIN_ZOOM, this.pinchZoom * event.scale));
                this.dragTo(this.panX, this.panY);
              })
              .onActionEnd((): void => {
                if (this.zoom <= 1.02) this.resetZoom();
                else this.onZoomChange(true);
              }),
            PanGesture({ fingers: 1, direction: this.zoom > MIN_ZOOM ? PanDirection.All : PanDirection.Vertical })
              .onActionStart((): void => {
                this.dragX = this.panX;
                this.dragY = this.panY;
              })
              .onActionUpdate((event: GestureEvent): void => {
                if (this.zoom > MIN_ZOOM) {
                  this.dragTo(this.dragX + event.offsetX, this.dragY + event.offsetY);
                } else {
                  this.dismissY = event.offsetY;
                  this.onDismissDrag(this.dismissY);
                }
              })
              .onActionEnd((event: GestureEvent): void => {
                if (this.zoom <= MIN_ZOOM && shouldDismissImage(event.offsetY, event.velocityY)) {
                  this.onClose();
                  return;
                }
                this.dismissY = 0;
                this.onDismissDrag(0);
              })
              .onActionCancel((): void => {
                this.dismissY = 0;
                this.onDismissDrag(0);
              }),
          ))
      }
    }
    .width('100%').height('100%').clip(true)
    .onAreaChange((_oldValue: Area, newValue: Area): void => {
      const width = newValue.width as number;
      const height = newValue.height as number;
      if (width !== this.viewerWidth || height !== this.viewerHeight) this.resetZoom();
      this.viewerWidth = width;
      this.viewerHeight = height;
    })
  }
}

@ComponentV2
export struct AttachmentViewer {
  @Param item: AttachmentViewerItem = { reference: { botId: '', groupId: '', artifactId: '', mimeType: '' }, name: '' };
  @Param gallery: AttachmentViewerItem[] = [];
  @Param messageId: string = '';
  @Param threadId: string = '';
  @Event onClose: () => void = (): void => {};
  @Local currentIndex: number = 0;
  @Local path: string = '';
  @Local topInset: number = 32;
  @Local loadFailed: boolean = false;
  @Local previewFailed: boolean = false;
  @Local saving: boolean = false;
  @Local sharing: boolean = false;
  @Local zoomed: boolean = false;
  @Local marking: boolean = false;
  @Local dismissOffset: number = 0;
  private pdf: pdfViewManager.PdfController | null = null;
  private active: boolean = false;
  private generation: number = 0;

  aboutToAppear(): void {
    this.active = true;
    const at = this.items.findIndex((entry: AttachmentViewerItem): boolean =>
      entry.reference.artifactId === this.item.reference.artifactId);
    this.currentIndex = Math.max(0, at);
    void this.readInsets();
    void this.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.generation += 1;
    this.releasePdf();
  }

  private get items(): AttachmentViewerItem[] {
    return this.gallery.length > 0 ? this.gallery : [this.item];
  }

  private get current(): AttachmentViewerItem {
    return this.items[this.currentIndex] ?? this.item;
  }

  private get kind(): string {
    return artifactPreviewKind(this.current.reference.mimeType);
  }

  private get galleryImages(): boolean {
    return this.kind === 'image';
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
      hilog.debug(0, 'Attachments', 'Could not measure the system bars');
    }
  }

  private releasePdf(): void {
    if (this.pdf === null) return;
    try {
      this.pdf.releaseDocument();
    } catch (err) {
      hilog.warn(0, 'Attachments', 'Could not release the PDF document');
    }
    this.pdf = null;
  }

  private async load(): Promise<void> {
    const generation = ++this.generation;
    const reference = this.current.reference;
    this.loadFailed = false;
    this.previewFailed = false;
    this.path = '';
    this.releasePdf();
    try {
      const context = this.getUIContext().getHostContext();
      if (!context) throw new Error('No file context');
      const path = await cachedArtifactPath(context, reference);
      if (!this.active || generation !== this.generation) return;
      this.path = path;
      if (this.kind === 'pdf' && canIUse('SystemCapability.OfficeService.PDFService.Core')) {
        const pdf = new pdfViewManager.PdfController();
        this.pdf = pdf;
        const result = await pdf.loadDocument(path);
        if (!this.active || generation !== this.generation) return;
        this.previewFailed = result !== pdfService.ParseResult.PARSE_SUCCESS;
        if (this.previewFailed) this.releasePdf();
      } else if (this.kind === 'pdf') {
        this.previewFailed = true;
      }
    } catch (err) {
      if (this.active && generation === this.generation) this.loadFailed = true;
    }
  }

  private host(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private async resolvePath(item: AttachmentViewerItem): Promise<string> {
    const path = await cachedArtifactPath(this.host(), item.reference);
    if (this.active && this.current.reference.artifactId === item.reference.artifactId) this.path = path;
    return path;
  }

  private failure(title: string): void {
    if (!this.active) return;
    this.getUIContext().showAlertDialog({ title: title, message: t('Try again.'),
      confirm: { value: t('OK'), action: (): void => {} } });
  }

  private async saveAs(): Promise<void> {
    if (this.saving) return;
    this.saving = true;
    const scope = currentScope();
    const item = this.current;
    try {
      const path = await this.resolvePath(item);
      if (!this.active || this.current.reference.artifactId !== item.reference.artifactId) return;
      if (await saveFile(this.host(), path, item.name, item.reference.mimeType, scope)) {
        this.getUIContext().getPromptAction().showToast({ message: t('Saved') });
      }
    } catch (err) {
      this.failure(t('Could not download image'));
    } finally {
      this.saving = false;
    }
  }

  private async savePhotos(): Promise<void> {
    if (this.saving) return;
    this.saving = true;
    const item = this.current;
    try {
      const path = await this.resolvePath(item);
      if (!this.active || this.current.reference.artifactId !== item.reference.artifactId) return;
      if (await saveArtifactToPhotos(this.host(), path, item.reference.mimeType) && this.active) {
        this.getUIContext().getPromptAction().showToast({ message: t('Saved to Photos') });
      }
    } catch (err) {
      this.failure(t('Could not download image'));
    } finally {
      this.saving = false;
    }
  }

  private async share(): Promise<void> {
    if (this.sharing) return;
    this.sharing = true;
    const item = this.current;
    try {
      const path = await this.resolvePath(item);
      if (!this.active || this.current.reference.artifactId !== item.reference.artifactId) return;
      await shareArtifact(this.host(), path, item.name, item.reference.mimeType);
    } catch (err) {
      this.failure(t('Could not share image'));
    } finally {
      this.sharing = false;
    }
  }

  private selectPage(index: number): void {
    if (index === this.currentIndex || index < 0 || index >= this.items.length) return;
    this.currentIndex = index;
    this.zoomed = false;
    this.dismissOffset = 0;
    void this.load();
  }

  @Builder
  saveAsMenu() {
    Menu() {
      MenuItem({ content: t('Save as') }).onClick((): void => { void this.saveAs(); })
    }
  }

  @Builder
  header() {
    Row({ space: 6 }) {
      Button({ type: ButtonType.Circle }) {
        SymbolGlyph($r('sys.symbol.xmark')).fontSize('16vp').fontColor([Color.White])
      }
      .width(40).height(40).backgroundColor(PHOTO_CONTROL_FILL)
      .accessibilityText(t('Close image')).onClick((): void => { this.onClose(); })
      Text(this.items.length > 1 && !this.marking ? `${this.currentIndex + 1} / ${this.items.length}` : this.current.name)
        .fontSize(typeScale.secondary.fontSize)
        .fontColor(Color.White)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (!this.marking) {
        if (this.messageId && !this.messageId.startsWith('progress:') && this.current.reference.mimeType !== 'image/gif') {
          Button({ type: ButtonType.Circle }) {
            Text('✎').fontSize(20).fontColor(Color.White)
          }
          .width(40).height(40).backgroundColor(PHOTO_CONTROL_FILL)
          .accessibilityText(t('Mark up')).enabled(!!this.path && !this.loadFailed)
          .onClick((): void => { this.marking = true; })
        }
        if (this.kind === 'image' || this.kind === 'video') {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.arrow_down')).fontSize('16vp').fontColor([Color.White])
          }
          .width(40).height(40).backgroundColor(PHOTO_CONTROL_FILL)
          .accessibilityText(t('Download'))
          .enabled(!this.saving)
          .onClick((): void => { void this.savePhotos(); })
        } else {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.arrow_down')).fontSize('16vp').fontColor([Color.White])
          }
          .width(40).height(40).backgroundColor(PHOTO_CONTROL_FILL)
          .accessibilityText(t('Download')).enabled(!this.saving)
          .onClick((): void => { void this.saveAs(); })
        }
        Button({ type: ButtonType.Circle }) {
          Text('↗').fontSize(20).fontColor(Color.White)
        }
        .width(40).height(40).backgroundColor(PHOTO_CONTROL_FILL)
        .accessibilityText(t('Share')).enabled(!this.sharing)
        .onClick((): void => { void this.share(); })
        if (this.kind === 'image' || this.kind === 'video') {
          Text('⋯')
            .fontSize(20).fontColor(Color.White)
            .padding(8)
            .accessibilityText(t('More'))
            .bindMenu(this.saveAsMenu)
        }
      }
    }
    .padding({ left: 12, right: 12, top: this.topInset + 8, bottom: 8 })
    .width('100%')
  }

  build() {
    Column() {
      this.header()
      if (this.marking && this.path) {
        ImageMarkupEditor({ path: this.path, reference: this.current.reference, messageId: this.messageId,
          threadId: this.threadId, onCancel: (): void => { this.marking = false; },
          onSent: (): void => { this.onClose(); } })
          .layoutWeight(1)
      } else if (this.galleryImages) {
        Swiper() {
          ForEach(this.items, (entry: AttachmentViewerItem, index: number): void => {
            ImageSlide({ item: entry,
              onClose: (): void => { this.onClose(); },
              onReady: (path: string): void => {
                if (entry.reference.artifactId === this.current.reference.artifactId) this.path = path;
              },
              onZoomChange: (value: boolean): void => {
                if (entry.reference.artifactId === this.current.reference.artifactId) this.zoomed = value;
              },
              onDismissDrag: (offset: number): void => {
                if (entry.reference.artifactId === this.current.reference.artifactId) this.dismissOffset = offset;
              } })
          }, (entry: AttachmentViewerItem): string => entry.reference.artifactId)
        }
        .index(this.currentIndex)
        .indicator(false)
        .disableSwipe(this.zoomed)
        .onChange((index: number): void => { this.selectPage(index); })
        .layoutWeight(1)
      } else if (this.loadFailed) {
        Column({ space: 10 }) {
          ErrorText({ message: t('Could not open file') })
          ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.load(); } })
        }
        .padding(24).layoutWeight(1)
      } else if (!this.path) {
        LoadingProgress().width(28).height(28).color(Color.White)
          .accessibilityText(t('Downloading…'))
      } else if (this.kind === 'video' && !this.previewFailed) {
        Video({ src: fileUri.getUriFromPath(this.path) })
          .width('100%').layoutWeight(1).objectFit(ImageFit.Contain).controls(true)
          .accessibilityText(this.current.name).onError((): void => { this.previewFailed = true; })
      } else if (this.kind === 'pdf' && this.pdf !== null && !this.previewFailed) {
        PdfView({ controller: this.pdf! }).width('100%').layoutWeight(1)
      } else {
        Column({ space: 12 }) {
          ErrorText({ message: this.kind === 'pdf' ? t('Could not open this PDF.') : t('No preview for this file type.') })
          ActionButton({ label: t('Download'), busy: this.saving, onTap: (): void => { void this.saveAs(); } })
        }
        .padding(24).layoutWeight(1)
      }
    }
    .width('100%').height('100%')
    .backgroundColor(this.kind === 'image' || this.kind === 'video' ? Color.Black : appearance.tokens().background)
    .opacity(this.dismissOffset !== 0 ? Math.max(0, 1 - Math.abs(this.dismissOffset) / 300) : 1)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
