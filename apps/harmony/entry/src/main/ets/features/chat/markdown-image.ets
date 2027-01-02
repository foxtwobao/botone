// B10: a markdown image from the web (chat-ui native/images.tsx). It loads only when web images
// load automatically or the person tapped it; until then the alternative text and the host it
// comes from stand in, so nothing is requested that the reader has not agreed to.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { t } from '../../i18n/i18n';
import { sanitizeMarkdownUrl } from '../../thread/message-links';
import { httpUrl } from '../../net/link-sites';
import { markRemoteImageLoaded, remoteImageRenders } from '../../thread/markdown-images';
import { devicePreferences } from '../settings/device/device-preferences';

/** The image's current address, or empty for one the app may not follow. */
export function imageSrc(href: string): string {
  const address: string | undefined = sanitizeMarkdownUrl(href);
  if (address === undefined || (address.startsWith('http://') === false
    && address.startsWith('https://') === false)) {
    return '';
  }
  return address;
}

@ComponentV2
export struct MarkdownImage {
  @Param href: string = '';
  @Param alt: string = '';
  @Param title: string = '';
  @Param selectable: boolean = false;
  /** Bumped by the tap that loads this image: what it agreed to is not traced state. */
  @Local revision: number = 0;

  private src(): string {
    return imageSrc(this.href);
  }

  private host(): string {
    const parsed = httpUrl(this.src());
    return parsed === null ? '' : parsed.host;
  }

  private renders(): boolean {
    void this.revision;
    return remoteImageRenders(this.src(), devicePreferences.remoteImages === 'on', this.src() === '');
  }

  build() {
    Column() {
      if (this.renders()) {
        Image(this.src())
          .objectFit(ImageFit.Contain)
          .constraintSize({ maxHeight: 280 })
          .borderRadius(8)
          .alt(this.alt || this.host())
          .accessibilityText(this.alt || this.host())
          .draggable(false)
      } else {
        Row({ space: 10 }) {
          SymbolGlyph($r('sys.symbol.picture'))
            .fontSize('22vp')
            .fontColor([appearance.tokens().mutedForeground])
          Column({ space: 2 }) {
            if (this.alt) {
              Text(this.alt)
                .fontSize(typeScale.body.fontSize)
                .fontColor(appearance.tokens().foreground)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            Text(this.host())
              .fontSize(typeScale.caption.fontSize)
              .fontColor(appearance.tokens().mutedForeground)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
        }
        .constraintSize({ maxWidth: '100%' })
        .padding({ left: 12, right: 12, top: 10, bottom: 10 })
        .backgroundColor(appearance.tokens().secondary)
        .borderRadius(8)
        .accessibilityText(this.alt ? `${this.alt}, ${this.host()}` : this.host())
        .accessibilityDescription(this.title || t('Load image'))
        .onClick((): void => {
          markRemoteImageLoaded(this.src());
          this.revision += 1;
        })
      }
    }
    .width('100%')
    .margin({ top: 4, bottom: 4 })
  }
}
