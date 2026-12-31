// B14 inbox strip: the pages pinned in the chat list (pins/list), each opening its page.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { t } from '../../i18n/i18n';
import { rpc, captureContext } from '../../net/rpc';
import { decodeRows } from '../../contract/decode';
import { decodeSidebarPin, decodeSharedPage, type SharedPageRow, type SidebarPinView } from '../../contract/decode-pages';
import { contextIsCurrent } from '../../query/query-cache';
import { subscribeSpaceSelection, subscribeSession } from '../../net/session';
import { subscribeSpaceChange } from '../../realtime/roster';
import type { ThreadRoute } from '../chat/thread-route';

@ComponentV2
export struct PinnedPagesStrip {
  @Param stack: NavPathStack = new NavPathStack();
  @Param botId: string = '';
  @Param groupId: string = '';
  @Param spaceId: string = '';
  @Local chatPins: SharedPageRow[] = [];
  @Local pins: SidebarPinView[] = [];
  private off: (() => void) | null = null;
  private generation: number = 0;
  private offSpace: (() => void) | null = null;
  private offSession: (() => void) | null = null;

  private clear(): void {
    this.generation += 1;
    this.pins = [];
    this.chatPins = [];
  }

  aboutToAppear(): void {
    this.offSpace = subscribeSpaceSelection((): void => {
      this.clear();
      if (!this.botId && !this.groupId) void this.load();
    });
    this.offSession = subscribeSession((): void => { this.clear(); });
    this.off = subscribeSpaceChange((kind: string): void => {
      if (kind === 'pages') void this.load();
    });
    void this.load();
  }

  aboutToDisappear(): void {
    this.generation += 1;
    this.offSpace?.();
    this.offSession?.();
    this.off?.();
    this.off = null;
  }

  @Monitor('botId', 'groupId', 'spaceId')
  onScopeChange(): void {
    this.clear();
    void this.load();
  }

  private async load(): Promise<void> {
    const generation = ++this.generation;
    try {
      const context = await captureContext(this.spaceId || null);
      if (this.botId || this.groupId) {
        const input: Record<string, Object> = {};
        if (this.groupId) input['groupId'] = this.groupId;
        else input['botId'] = this.botId;
        const pages = await rpc('pages/chatPins', input, { context: context });
        if (generation !== this.generation || !contextIsCurrent(context)) return;
        this.chatPins = decodeRows(pages, decodeSharedPage) ?? [];
        return;
      }
      const value = await rpc('pins/list', {}, { context: context });
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const rows = decodeRows(value as Object, decodeSidebarPin) ?? [];
      // Collections stay out until their own screen exists; a page pin opens its page.
      this.pins = rows.filter((pin: SidebarPinView): boolean => pin.pageId.length > 0);
    } catch (err) {
      // The chat list below still loads; the strip shows the last pins it read.
    }
  }

  private open(pin: SidebarPinView): void {
    const route: ThreadRoute = {
      botId: '', groupId: '', title: pin.pageTitle, pageId: pin.pageId, spaceId: this.spaceId,
    };
    this.stack.pushPathByName('page', route);
  }

  private confirmUnpin(pin: SidebarPinView): void {
    this.getUIContext().showAlertDialog({
      title: t('Unpin'),
      message: pin.pageTitle,
      autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Unpin'), fontColor: appearance.tokens().link, action: (): void => {
          void this.unpin(pin);
        } },
      ],
    });
  }

  private async unpin(pin: SidebarPinView): Promise<void> {
    const generation = ++this.generation;
    try {
      const input: Record<string, Object> = {};
      input['pageId'] = pin.pageId;
      const context = await captureContext(this.spaceId || null);
      await rpc('pins/unpin', input, { context: context });
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      this.pins = this.pins.filter((item: SidebarPinView): boolean => item.pinId !== pin.pinId);
    } catch (err) {
      // The pin stays; the list re-reads on the next Space change.
    }
  }

  @Builder
  chatMenu() {
    Menu() {
      ForEach(this.chatPins, (page: SharedPageRow): void => {
        MenuItem({ content: page.title })
          .onClick((): void => {
            const route: ThreadRoute = {
              botId: this.botId, groupId: this.groupId, title: page.title, pageId: page.id,
              spaceId: this.spaceId,
            };
            this.stack.pushPathByName('page', route);
          })
      }, (page: SharedPageRow): string => page.id)
    }
  }

  build() {
    if (this.chatPins.length > 0) {
      Row() {
        SymbolGlyph($r('sys.symbol.doc_text'))
          .fontSize('22vp')
          .fontColor([appearance.tokens().foreground])
      }
      .width(44)
      .height(44)
      .justifyContent(FlexAlign.Center)
      .accessibilityText(t('Pinned pages'))
      .bindMenu(this.chatMenu)
    } else if (this.pins.length > 0) {
      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.pins, (pin: SidebarPinView): void => {
            Text(pin.pageTitle)
              .fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().foreground)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: 220, minHeight: 44 })
              .padding({ left: 12, right: 12, top: 8, bottom: 8 })
              .backgroundColor(appearance.tokens().card)
              .borderRadius(12)
              .accessibilityText(`${pin.pageTitle}, ${t('Pinned')}`)
              .accessibilityDescription(t('Unpin'))
              .onClick((): void => { this.open(pin); })
              .gesture(LongPressGesture().onAction((): void => { this.confirmUnpin(pin); }))
          }, (pin: SidebarPinView): string => `${pin.pinId}-${pin.pageTitle}`)
        }
        .padding({ left: 16, right: 16, top: 4, bottom: 4 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
    }
  }
}
