import type { common } from '@kit.AbilityKit';
import { fileUri } from '@kit.CoreFileKit';
import { PdfView, pdfService, pdfViewManager } from '@kit.PDFKit';
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { formatActivityRelativeTime } from '../../i18n/dates';
import { currentScope } from '../../query/query-cache';
import { ArtifactDetailStore } from '../../stores/artifact-detail-store';
import type { ArtifactView } from '../../contract/decode-artifacts';
import { MarkdownText } from '../chat/bubble-markdown';
import { AttachmentViewer, saveFile } from '../chat/attachment-viewer';
import type { AttachmentViewerItem } from '../chat/attachment-viewer';
import { SandboxedHtmlPreview } from '../web/sandboxed-html/SandboxedHtmlPreview';
import { parseArtifactGallery } from './artifact-rules';
import type { ArtifactGalleryTarget } from './artifact-rules';
import { saveArtifactToPhotos, shareArtifact } from './artifact-actions';

@ComponentV2
struct PdfArtifactPreview {
  @Param path: string = '';
  @Local failed: boolean = false;
  private pdf: pdfViewManager.PdfController | null = null;
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    void this.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.release();
  }

  @Monitor('path')
  onPathChange(): void {
    void this.load();
  }

  private release(): void {
    if (this.pdf === null) return;
    try {
      this.pdf.releaseDocument();
    } catch (err) {
      // The document was already released by the renderer.
    }
    this.pdf = null;
  }

  private async load(): Promise<void> {
    this.release();
    this.failed = false;
    if (!this.path || !canIUse('SystemCapability.OfficeService.PDFService.Core')) {
      this.failed = true;
      return;
    }
    const path = this.path;
    const controller = new pdfViewManager.PdfController();
    this.pdf = controller;
    try {
      const result = await controller.loadDocument(path);
      if (!this.active || path !== this.path) return;
      this.failed = result !== pdfService.ParseResult.PARSE_SUCCESS;
      if (this.failed) this.release();
    } catch (err) {
      if (this.active && path === this.path) {
        this.failed = true;
        this.release();
      }
    }
  }

  build() {
    if (this.failed || this.pdf === null) {
      Text(t('Could not open this PDF.'))
        .fontSize(typeScale.body.fontSize)
        .fontColor(appearance.tokens().mutedForeground)
        .textAlign(TextAlign.Center)
        .width('100%')
        .padding(24)
    } else {
      PdfView({ controller: this.pdf! }).width('100%').height('100%')
    }
  }
}

@ComponentV2
export struct ArtifactPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param artifactId: string = '';
  /** Optional deep-link version number; exact=true instead treats artifactId as a version id. */
  @Param version: number = 0;
  @Param exact: boolean = false;
  @Param gallery: string = '';
  /** Chat attachments present the same detail as a cover rather than a nav destination. */
  @Param presented: boolean = false;
  @Event onClose: () => void = (): void => {};
  @Local store: ArtifactDetailStore = new ArtifactDetailStore();
  @Local activeId: string = '';
  @Local viewingImage: boolean = false;
  @Local actionBusy: boolean = false;
  private targets: ArtifactGalleryTarget[] = [];
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.targets = this.exact ? [] : parseArtifactGallery(this.gallery);
    this.activeId = this.artifactId;
    this.store.hostContext = this.getUIContext().getHostContext() ?? null;
    this.store.open(this.activeId, this.version, this.exact);
    this.store.start();
    void this.store.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.store.stop();
  }

  @Monitor('store.deleted')
  onDeleted(): void {
    if (this.store.deleted && this.active) this.close();
  }

  private close(): void {
    if (this.presented) this.onClose();
    else if (this.stack.size() > 0) this.stack.pop();
  }

  private title(): string {
    return this.store.artifact?.name ?? this.targets.find((target): boolean => target.id === this.activeId)?.name ?? '';
  }

  private pagerEnabled(): boolean {
    return this.targets.length > 1 && this.targets.some((target): boolean => target.id === this.activeId);
  }

  private currentIndex(): number {
    return Math.max(0, this.targets.findIndex((target): boolean => target.id === this.activeId));
  }

  private selectPage(index: number): void {
    const target = this.targets[index];
    if (!target || target.id === this.activeId) return;
    this.activeId = target.id;
    this.store.open(target.id);
    void this.store.load();
  }

  private viewerItem(): AttachmentViewerItem {
    const artifact = this.store.artifact;
    return {
      reference: {
        botId: artifact?.botId ?? '', groupId: artifact?.groupId ?? '', artifactId: artifact?.id ?? '',
        mimeType: artifact?.mimeType ?? '', byId: true,
      },
      name: artifact?.name ?? '',
    };
  }

  private host(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private toast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (err) {
      // Feedback is best-effort after the system action has already completed.
    }
  }

  private async saveAs(): Promise<void> {
    const preview = this.store.preview;
    const artifact = this.store.artifact;
    if (!preview || !artifact || this.actionBusy) return;
    this.actionBusy = true;
    const scope = currentScope();
    try {
      if (await saveFile(this.host(), preview.path, artifact.name, artifact.mimeType, scope)) this.toast(t('Saved'));
    } catch (err) {
      this.toast(t('Could not download this artifact'));
    } finally {
      this.actionBusy = false;
    }
  }

  private async share(): Promise<void> {
    const preview = this.store.preview;
    const artifact = this.store.artifact;
    if (!preview || !artifact || this.actionBusy) return;
    this.actionBusy = true;
    try {
      await shareArtifact(this.host(), preview.path, artifact.name, artifact.mimeType);
    } catch (err) {
      this.toast(t('Could not share this artifact'));
    } finally {
      this.actionBusy = false;
    }
  }

  private async savePhotos(): Promise<void> {
    const preview = this.store.preview;
    const artifact = this.store.artifact;
    if (!preview || !artifact || this.actionBusy) return;
    this.actionBusy = true;
    try {
      if (await saveArtifactToPhotos(this.host(), preview.path, artifact.mimeType)) this.toast(t('Saved to Photos'));
    } catch (err) {
      this.toast(t('Could not download this artifact'));
    } finally {
      this.actionBusy = false;
    }
  }

  private confirmDelete(): void {
    const artifact = this.store.artifact;
    if (artifact === null) return;
    const names: Record<string, string | number> = {};
    names['name'] = artifact.name;
    const counts: Record<string, string | number> = {};
    counts['count'] = this.store.versions.length;
    this.getUIContext().showAlertDialog({
      title: t('Delete "{name}"?', names),
      message: this.store.versions.length > 1
        ? t('This deletes all {count} versions of this artifact. This can\'t be undone.', counts)
        : t('This can\'t be undone.'),
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Delete'), fontColor: appearance.tokens().destructive,
          action: (): void => {
            void this.store.remove().then((ok: boolean): void => {
              if (!ok) this.toast(this.store.deleteError || t('Could not delete this artifact'));
            });
          } },
      ],
    });
  }

  @Builder
  moreMenu() {
    Menu() {
      MenuItem({ content: t('Save as') }).onClick((): void => { void this.saveAs(); })
      MenuItem({ content: t('Share') }).onClick((): void => { void this.share(); })
      MenuItem({ content: t('Delete') })
        .contentFontColor(appearance.tokens().destructive)
        .onClick((): void => { this.confirmDelete(); })
    }
  }

  @Builder
  header() {
    Row({ space: 10 }) {
      SymbolGlyph($r('sys.symbol.chevron_left'))
        .fontSize('24vp')
        .fontColor([appearance.tokens().foreground])
        .padding(8)
        .accessibilityText(t('Back'))
        .onClick((): void => { this.close(); })
      Text(this.title())
        .fontSize(typeScale.headline.fontSize)
        .fontWeight(FontWeight.Medium)
        .fontColor(appearance.tokens().foreground)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (this.store.preview !== null && this.store.artifact !== null
        && (this.store.preview.kind === 'image' || this.store.preview.kind === 'video')) {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.arrow_down')).fontSize('17vp')
            .fontColor([appearance.tokens().foreground])
        }
          .width(40)
          .height(40)
          .backgroundColor(appearance.tokens().muted)
          .accessibilityText(t('Download'))
          .enabled(!this.actionBusy)
          .onClick((): void => { void this.savePhotos(); })
      }
      if (this.store.preview !== null) {
        Text('⋯')
          .fontSize(22)
          .fontColor(appearance.tokens().foreground)
          .padding(8)
          .accessibilityText(t('More'))
          .bindMenu(this.moreMenu)
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 48 })
  }

  @Builder
  versionPicker() {
    if (this.store.versions.length > 1 && this.store.artifact !== null) {
      Row({ space: 5 }) {
        Text(`v${this.store.artifact.version} (${formatActivityRelativeTime(this.store.artifact.createdAt, Date.now())})`)
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().foreground)
        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize('12vp')
          .fontColor([appearance.tokens().mutedForeground])
      }
      .padding({ left: 12, right: 12, top: 7, bottom: 7 })
      .backgroundColor(appearance.tokens().muted)
      .borderRadius(16)
      .accessibilityText(t('Versions'))
      .bindMenu(this.versionsMenu)
    }
  }

  @Builder
  versionsMenu() {
    Menu() {
      ForEach(this.store.versions, (version: ArtifactView): void => {
        MenuItem({ content: `v${version.version} (${formatActivityRelativeTime(version.createdAt, Date.now())})` })
          .selected(version.id === this.store.artifact?.id)
          .selectIcon(true)
          .onClick((): void => { void this.store.selectVersion(version.id); })
      }, (version: ArtifactView): string => version.id)
    }
  }

  @Builder
  previewBody() {
    if (this.store.error) {
      Column({ space: 12 }) {
        ErrorText({ message: this.store.error })
        if (!this.store.unavailable) {
          ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.store.load(); } })
        }
      }
      .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(24)
    } else if (this.store.loading || this.store.preview === null) {
      LoadingProgress().width(30).height(30).color(appearance.tokens().foreground)
        .layoutWeight(1)
    } else if (this.store.preview!.kind === 'html') {
      SandboxedHtmlPreview({ html: this.store.preview!.text })
        .layoutWeight(1)
        .borderRadius(18)
        .clip(true)
    } else if (this.store.preview!.kind === 'markdown') {
      Scroll() {
        MarkdownText({ text: this.store.preview!.text, color: appearance.tokens().foreground, selectable: true })
          .width('100%')
          .padding(20)
      }
      .layoutWeight(1).width('100%').align(Alignment.TopStart)
    } else if (this.store.preview!.kind === 'text') {
      Scroll() {
        Text(this.store.preview!.text)
          .fontFamily('monospace')
          .fontSize(typeScale.secondary.fontSize)
          .lineHeight(typeScale.secondary.lineHeight)
          .fontColor(appearance.tokens().foreground)
          .copyOption(CopyOptions.LocalDevice)
          .width('100%')
          .padding(20)
      }
      .layoutWeight(1).width('100%').align(Alignment.TopStart)
    } else if (this.store.preview!.kind === 'image') {
      Image(fileUri.getUriFromPath(this.store.preview!.path))
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Contain)
        .backgroundColor(appearance.tokens().muted)
        .accessibilityText(this.title())
        .onClick((): void => { this.viewingImage = true; })
        .layoutWeight(1)
    } else if (this.store.preview!.kind === 'video') {
      Video({ src: fileUri.getUriFromPath(this.store.preview!.path) })
        .width('100%').height('100%').objectFit(ImageFit.Contain).controls(true)
        .accessibilityText(this.title())
        .layoutWeight(1)
    } else if (this.store.preview!.kind === 'pdf') {
      PdfArtifactPreview({ path: this.store.preview!.path }).layoutWeight(1)
    } else {
      Column({ space: 14 }) {
        Text(this.store.preview!.kind === 'too-large'
          ? t('This file is too large to preview. Share it to open it in another app.') : t('No preview for this file type.'))
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .textAlign(TextAlign.Center)
        ActionButton({ label: t('Share'), kind: 'secondary', onTap: (): void => { void this.share(); } })
      }
      .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(24)
    }
  }

  @Builder
  content() {
    Column({ space: 8 }) {
      this.header()
      Row() {
        this.versionPicker()
      }
      .width('100%')
      .constraintSize({ minHeight: 4 })
      if (this.pagerEnabled()) {
        Swiper() {
          ForEach(this.targets, (target: ArtifactGalleryTarget): void => {
            Column() {
              if (target.id === this.activeId) this.previewBody()
            }
            .width('100%').height('100%')
          }, (target: ArtifactGalleryTarget): string => target.id)
        }
        .index(this.currentIndex())
        .indicator(false)
        .disableSwipe(false)
        .onChange((index: number): void => { this.selectPage(index); })
        .layoutWeight(1)
      } else {
        this.previewBody()
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, bottom: 16 })
    .backgroundColor(appearance.tokens().background)
    .bindContentCover($$this.viewingImage, this.imageViewer())
  }

  @Builder
  imageViewer() {
    AttachmentViewer({ item: this.viewerItem(), onClose: (): void => { this.viewingImage = false; } })
  }

  build() {
    if (this.presented) {
      this.content()
    } else {
      NavDestination() {
        this.content()
      }
      .hideTitleBar(true)
      .backgroundColor(appearance.tokens().background)
    }
  }
}
