import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t, currentLocale } from '../../i18n/i18n';
import { rpc, captureContext, type RpcContext } from '../../net/rpc';
import { errorText } from '../../net/errors';
import { ensureAiDataConsent } from '../../net/consent';
import { subscribeRpcEvents, type SseEvent, type SseHandle } from '../../net/sse';
import { ModelPageHeader } from '../models/ui/model-controls';
import type { ThreadRoute } from '../chat/thread-route';
import {
  decodePageDetail, decodePageSummary, type PageDetailView,
} from '../../contract/decode-pages';
import { buildPageViewerDocument, loadPageRuntime } from './page-document';
import { PageSandboxedHtmlPreview } from '../web/sandboxed-html/PageSandboxedHtmlPreview';
import { PageTapTracker, pageChatTarget } from './page-rules';
import { PageData } from './page-data';
import { contextIsCurrent } from '../../query/query-cache';
import { capturePageScope } from './page-scope';
import type { PageListAnswer } from './page-lists';
import { trackPageTouch } from './page-touch';
import {
  pageAskAnswer, pageAskRequest, pageCopyRequest, pageCopyResult, pageLinkRequest,
  pageReplyRequest, pageRoutineActionRequest,
  pageSelectionRequest, pageSourceRequest, pageStateRequest,
  type PageAskRequestView,
} from './page-bridge-rules';
import {
  citationKey, pageCitationText, type PageCitationView, type PageRefView,
  type PageSelectionView,
} from './page-review-rules';
import { putClipboard } from '../chat/bubble-clipboard';
import { readPageImages } from './page-images';
import { installConsentDialog } from '../chat/consent-dialog';
import { newClientNonce } from '../../thread/thread-send';
import { app } from '../../app/app-state';

/** The most passages one reply quotes (contracts MAX_REPLY_QUOTES). */
const MAX_CITATIONS = 10;

@ComponentV2
export struct PagePage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param pageId: string = '';
  @Param widgetOpen: string = '';
  @Param spaceId: string = '';
  @Local html: string = '';
  @Local title: string = '';
  @Local error: string = '';
  @Local loading: boolean = false;
  @Local pinned: boolean = false;
  @Local chatPinned: boolean = false;
  @Local citations: PageCitationView[] = [];
  @Local editingIndex: number = -1;
  @Local commentDraft: string = '';
  @Local detail: PageDetailView | null = null;
  private generation: number = 0;
  private askSequence: number = 0;
  private cancelAsk: (() => void) | null = null;
  private visible: boolean = false;
  private activeAsk: SseHandle | null = null;
  private offConsent: (() => void) | null = null;
  private tap: PageTapTracker = new PageTapTracker();
  private data: PageData | null = null;
  private context: RpcContext | null = null;
  @Local stateFailed: boolean = false;
  @Param dark: boolean = false;

  aboutToAppear(): void {
    this.offConsent = installConsentDialog();
  }

  aboutToDisappear(): void {
    this.leave();
    this.offConsent?.();
    this.offConsent = null;
  }

  private leave(): void {
    this.visible = false;
    this.generation += 1;
    this.releaseDocument();
  }

  private releaseDocument(): void {
    this.cancelAsk?.();
    this.cancelAsk = null;
    this.askSequence += 1;
    this.activeAsk?.close();
    this.activeAsk = null;
    this.data?.stop();
    this.data = null;
    this.context = null;
    this.tap.reset();
    this.html = '';
    this.detail = null;
  }

  @Monitor('pageId', 'spaceId')
  onScopeChange(): void {
    this.citations = [];
    this.commentDraft = '';
    this.editingIndex = -1;
    this.title = '';
    this.onDocumentChange();
  }

  @Monitor('widgetOpen', 'dark')
  onDocumentChange(): void {
    if (this.visible) void this.load();
  }

  private pinnedContext(): RpcContext | null {
    return this.context !== null && contextIsCurrent(this.context) ? this.context : null;
  }

  private async load(): Promise<void> {
    const generation = ++this.generation;
    this.releaseDocument();
    this.stateFailed = false;
    this.loading = true;
    this.error = '';
    const current = capturePageScope();
    try {
      // Without a native widget binding a URL cannot choose a Space. A new launch still reloads.
      const context = await captureContext(this.widgetOpen ? null : (this.spaceId || null));
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const input: Record<string, Object> = {};
      input['pageId'] = this.pageId;
      const value = await rpc('pages/get', input, { context: context });
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const page = decodePageDetail(value as Object);
      if (page === null || page.id !== this.pageId) throw new Error(t("This page couldn't be shown."));
      const viewer = page.viewerSpaceId ? await captureContext(page.viewerSpaceId) : context;
      if (generation !== this.generation || !contextIsCurrent(context) || !contextIsCurrent(viewer)) return;
      this.context = viewer;
      this.detail = page;
      this.title = page.title;
      this.pinned = page.pinned;
      this.chatPinned = page.chatPinned;
      // Pictures never fail the page, so both reads start together and are awaited one by one.
      const pictures = readPageImages(viewer, page.id, page.version, page.images);
      const runtime = await loadPageRuntime(context.apiBase);
      const images = await pictures;
      if (generation !== this.generation || !contextIsCurrent(viewer)) return;
      this.data = new PageData(viewer, page.id, page.version);
      const chat = pageChatTarget(page) !== null;
      this.html = buildPageViewerDocument({
        runtime: runtime,
        code: page.code, readerState: page.readerState,
        images: images,
        theme: this.dark ? 'dark' : 'light',
        errorTitle: t("This page couldn't be shown."),
        commentLabel: chat ? t('Cite') : t('Comment'),
        reply: chat,
        ask: chat && page.abilities.indexOf('ask') >= 0,
        runRoutine: page.botId !== null && page.groupId === null && page.visibility === 'private',
        live: true,
        lists: true,
        lang: currentLocale(),
      });
    } catch (err) {
      if (generation === this.generation && current()) this.error = errorText(err);
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  private async setPin(destination: string, pinned: boolean): Promise<void> {
    const generation = this.generation;
    let scope: RpcContext | null = null;
    try {
      const input: Record<string, Object> = {};
      input['pageId'] = this.pageId;
      input['pinned'] = pinned;
      input['destination'] = destination;
      const context = this.pinnedContext();
      if (context === null) return;
      scope = context;
      const value = await rpc('pages/pin', input, { context: context });
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const summary = decodePageSummary(value as Object);
      if (summary !== null) {
        this.pinned = summary.pinned;
        this.chatPinned = summary.chatPinned;
      }
    } catch (err) {
      if (generation === this.generation && (scope === null || contextIsCurrent(scope))) this.error = t('Could not update pin');
    }
  }

  private openReview(comments: boolean = false, selection: PageSelectionView | null = null): void {
    const route: ThreadRoute = {
      botId: '', groupId: '', title: this.title, pageId: this.pageId, spaceId: this.context?.headers['x-rakazo-space-id'] ?? this.spaceId,
    };
    route.pageComments = comments;
    if (selection !== null) {
      route.pageSelection = selection;
      route.version = this.detail?.version;
    }
    this.stack.pushPathByName('pageReview', route);
  }

  private openShare(): void {
    const route: ThreadRoute = {
      botId: '', groupId: '', title: this.title, pageId: this.pageId, spaceId: this.context?.headers['x-rakazo-space-id'] ?? this.spaceId,
    };
    this.stack.pushPathByName('pageShare', route);
  }

  /** The page's chat receives the text in its composer; the person sends it. */
  private openConversation(text: string): void {
    const detail = this.detail;
    if (detail === null || pageChatTarget(detail) === null || text.trim().length === 0) return;
    const route: ThreadRoute = {
      botId: detail.groupId ? '' : detail.botId ?? '', groupId: detail.groupId ?? '', title: '', pageId: this.pageId,
      spaceId: this.context?.headers['x-rakazo-space-id'] ?? (this.spaceId || undefined), share: { text: text, files: [] },
      pageRef: { id: detail.id, title: detail.title },
    };
    const names = this.stack.getAllPathName();
    const index = names.length - 2;
    if (index >= 0 && names[index] === 'chat') {
      const below = this.stack.getParamByIndex(index) as ThreadRoute;
      if (below && !below.readOnly && below.botId === route.botId && below.groupId === route.groupId
        && (!below.spaceId || !route.spaceId || below.spaceId === route.spaceId)) {
        below.share = route.share;
        below.pageRef = route.pageRef;
        this.stack.pop();
        return;
      }
    }
    this.stack.replacePathByName('chat', route);
  }

  private askBot(ask: PageAskRequestView, answer: PageListAnswer): void {
    const detail = this.detail;
    if (detail === null || (detail.botId === null && detail.groupId === null)) {
      answer(pageAskAnswer(ask.id, null));
      return;
    }
    this.cancelAsk?.();
    const sequence = ++this.askSequence;
    this.activeAsk?.close();
    this.activeAsk = null;
    const target: Record<string, Object> = {};
    if (detail.groupId !== null) {
      target['groupId'] = detail.groupId;
    } else if (detail.botId !== null) {
      target['botId'] = detail.botId;
    }
    const input: Record<string, Object> = {};
    input['pageId'] = this.pageId;
    input['text'] = ask.text;
    input['clientNonce'] = newClientNonce();
    const fail = (): void => {
      // A refused consent, a failed gate or a failed stream is answered at once.
      if (sequence !== this.askSequence) return;
      this.cancelAsk = null;
      if (this.data?.current()) answer(pageAskAnswer(ask.id, null));
    };
    const context = this.pinnedContext();
    if (context === null || !this.data?.current()) return;
    this.cancelAsk = fail;
    void ensureAiDataConsent('pages/ask', target, context).then((): void => {
      if (sequence !== this.askSequence || !this.data?.current()) return;
      let reply: string | null = null;
      const handle = subscribeRpcEvents(context.apiBase, 'pages/ask', input, context.headers,
        (event: SseEvent): void => {
          if (sequence !== this.askSequence) return;
          if (event['kind'] === 'answer') {
            const textValue = event['text'];
            if (typeof textValue === 'string' && textValue.length <= 20000) reply = textValue;
          }
        });
      this.activeAsk = handle;
      void handle.done.then((): void => {
        if (sequence !== this.askSequence) return;
        this.activeAsk = null;
        this.cancelAsk = null;
        if (this.data?.current()) answer(pageAskAnswer(ask.id, reply));
      }, (): void => {
        if (sequence !== this.askSequence) return;
        this.activeAsk = null;
        fail();
      });
    }).catch((): void => fail());
  }

  private showNotice(message: string): void {
    this.getUIContext().showAlertDialog({
      title: message,
      message: '',
      autoCancel: true,
      buttons: [
        { value: t('Done'), fontColor: appearance.tokens().link, action: (): void => {} },
      ],
    });
  }

  private async runRoutine(detail: PageDetailView, routineId: string, revision: string): Promise<void> {
    const generation = this.generation;
    const input: Record<string, Object> = {};
    input['pageId'] = this.pageId;
    input['version'] = detail.version;
    input['routineId'] = routineId;
    input['revision'] = revision;
    input['clientNonce'] = newClientNonce();
    let scope: RpcContext | null = null;
    try {
      const context = this.pinnedContext();
      if (context === null) return;
      scope = context;
      await rpc('routines/runFromPage', input, { context: context });
      if (generation === this.generation && contextIsCurrent(context)) this.showNotice(t('Routine started'));
    } catch (err) {
      if (generation === this.generation && (scope === null || contextIsCurrent(scope))) this.showNotice(t('Could not run routine'));
    }
  }

  private confirmRoutine(detail: PageDetailView, routineId: string, name: string,
    revision: string): void {
    const generation = this.generation;
    this.getUIContext().showAlertDialog({
      title: t('Run this routine?'),
      message: name,
      autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Run now'), fontColor: appearance.tokens().link, action: (): void => {
          if (generation === this.generation) void this.runRoutine(detail, routineId, revision);
        } },
      ],
    });
  }

  private requestRoutine(routineId: string): void {
    const detail = this.detail;
    if (detail === null) return;
    const generation = this.generation;
    const input: Record<string, Object> = {};
    input['pageId'] = this.pageId;
    input['version'] = detail.version;
    input['routineId'] = routineId;
    const context = this.pinnedContext();
    if (context === null) return;
    void rpc('pages/routineAction', input, { context: context }).then((value: Object): void => {
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const record = value as Record<string, Object>;
      const name = typeof record['name'] === 'string' ? record['name'] as string : '';
      const revision = typeof record['revision'] === 'string' ? record['revision'] as string : '';
      if (name.length > 0 && revision.length > 0) {
        this.confirmRoutine(detail, routineId, name, revision);
      }
    }, (): void => {
      if (generation === this.generation && contextIsCurrent(context)) {
        this.showNotice(t('Could not open this routine'));
      }
    });
  }

  /** A passage the person cited in the page's own chat; the same passage is not quoted twice. */
  private addCitation(selection: PageSelectionView): void {
    const detail = this.detail;
    if (detail === null) return;
    const ref: PageRefView = { id: detail.id, title: detail.title };
    const citation: PageCitationView = { page: ref, anchor: selection.anchor, text: selection.text };
    const key = citationKey(citation);
    const existing = this.citations.findIndex((item: PageCitationView): boolean => citationKey(item) === key);
    if (existing >= 0) {
      this.editCitation(existing);
      return;
    }
    if (this.citations.length >= MAX_CITATIONS) {
      this.showNotice(t('A reply can quote up to {MAX_REPLY_QUOTES} passages.',
        { 'MAX_REPLY_QUOTES': MAX_CITATIONS }));
      return;
    }
    this.citations = this.citations.concat([citation]);
    this.editCitation(this.citations.length - 1);
  }

  private editCitation(index: number): void {
    this.editingIndex = index;
    this.commentDraft = this.citations[index].comment ?? '';
  }

  private updateComment(text: string): void {
    const current = this.citations[this.editingIndex];
    if (current === undefined) return;
    this.commentDraft = text;
    const next = this.citations.slice();
    next[this.editingIndex] = { page: current.page, anchor: current.anchor, text: current.text, comment: text };
    this.citations = next;
  }

  private removeCitation(index: number): void {
    this.citations = this.citations.filter((_item: PageCitationView, at: number): boolean => at !== index);
    if (this.citations.length) this.editCitation(Math.min(index, this.citations.length - 1));
    else this.editingIndex = -1;
  }

  private openConversationAction(): void {
    const text = pageCitationText(this.citations, this.pageId);
    this.citations = [];
    this.editingIndex = -1;
    this.commentDraft = '';
    this.openConversation(text);
  }

  private handleBridge = (message: Object, answer: PageListAnswer): void => {
    const data = this.data;
    if (data === null || !data.current()) return;
    const detail = this.detail;
    if (detail === null) return;
    const now = Date.now();
    const allowed = this.tap.allowed(now);
    // List reads need no tap; a list change needs a tap on the page since it opened.
    if (data.receiveList(message, this.tap.tapped(), answer)) return;
    const source = pageSourceRequest(message);
    if (source !== null) {
      data.source(source.id, answer);
      return;
    }
    const ask = pageAskRequest(message);
    if (ask !== null) {
      // A page waits on every question, so one it may not send is answered at once.
      if (!allowed || (detail.botId === null && detail.groupId === null)
        || detail.abilities.indexOf('ask') < 0) {
        answer(pageAskAnswer(ask.id, null));
        return;
      }
      this.tap.consume(now);
      this.askBot(ask, answer);
      return;
    }
    const values = pageStateRequest(message);
    if (values !== null && detail.readerState !== null) {
      data.save(values, (ok: boolean): void => { this.stateFailed = !ok; });
      return;
    }
    if (!allowed) return;
    const selection = pageSelectionRequest(message);
    if (selection !== null) {
      this.tap.consume(now);
      if (detail.botId !== null || detail.groupId !== null) {
        this.addCitation(selection);
      } else {
        this.openReview(true, selection);
      }
      return;
    }
    const reply = pageReplyRequest(message);
    if (reply !== null && pageChatTarget(detail) !== null) {
      this.tap.consume(now);
      this.openConversation(reply);
      return;
    }
    const routineId = pageRoutineActionRequest(message);
    if (routineId !== null && detail.botId !== null && detail.groupId === null
      && detail.visibility === 'private') {
      this.tap.consume(now);
      this.requestRoutine(routineId);
      return;
    }
    const copy = pageCopyRequest(message);
    if (copy !== null) {
      this.tap.consume(now);
      void putClipboard(copy.text).then((ok: boolean): void => {
        answer(pageCopyResult(copy.id, ok));
      });
      return;
    }
    const link = pageLinkRequest(message);
    if (link !== null) {
      this.tap.consume(now);
      const generation = this.generation;
      this.getUIContext().showAlertDialog({
        title: t('Open external link?'), message: link, autoCancel: true,
        buttons: [
          { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
          { value: t('Open link'), fontColor: appearance.tokens().link, action: (): void => {
            if (generation === this.generation && data.current()) void app.openExternal(link);
          } },
        ],
      });
    }
  };

  @Builder
  pinMenu() {
    Menu() {
      if (this.detail !== null && (this.detail.botId !== null || this.detail.groupId !== null)) {
        MenuItem({ content: t('In chat') })
          .selected(this.chatPinned)
          .onClick((): void => { void this.setPin('chat', !this.chatPinned); })
      }
      MenuItem({ content: t('In chat list') })
        .selected(this.pinned)
        .onClick((): void => { void this.setPin('sidebar', !this.pinned); })
    }
  }

  @Builder
  citationChip(citation: PageCitationView, index: number) {
    Row({ space: 4 }) {
      Text(citation.comment !== undefined && citation.comment.trim() ? citation.comment : citation.text)
        .fontSize(typeScale.secondary.fontSize)
        .fontColor(appearance.tokens().foreground)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ minWidth: 44, minHeight: 44, maxWidth: 160 })
        .padding({ left: 10, top: 8, bottom: 8 })
        .onClick((): void => { this.editCitation(index); })
      SymbolGlyph($r('sys.symbol.xmark'))
        .fontSize('14vp')
        .fontColor([appearance.tokens().mutedForeground])
        .padding({ right: 8 })
        .width(44)
        .height(44)
        .accessibilityText(t('Remove'))
        .onClick((): void => { this.removeCitation(index); })
    }
    .backgroundColor(appearance.tokens().card)
    .borderRadius(12)
    .margin({ right: 8 })
  }

  build() {
    NavDestination() {
      Column({ space: 8 }) {
        ModelPageHeader({
          title: this.title || t('Page'),
          actionLabel: t('Review page'),
          actionEnabled: this.detail !== null,
          onBack: (): void => { this.stack.pop(); },
          onAction: (): void => { this.openReview(); },
        })
        ErrorText({ message: this.error })
        if (this.stateFailed) {
          ErrorText({ message: t("Your changes aren't saved. Check your connection.") })
        }
        if (this.loading) {
          LoadingProgress().width(28).height(28).color(appearance.tokens().foreground)
        } else if (this.html) {
          PageSandboxedHtmlPreview({
            html: this.html,
            canvasColor: appearance.tokens().background,
            onBridge: this.handleBridge,
            onFailure: (): void => { this.releaseDocument(); this.error = t("This page couldn't be shown."); },
          })
            .layoutWeight(1)
            .onTouch((event: TouchEvent): void => { trackPageTouch(this.tap, event); })
          if (this.citations.length > 0) {
            Column({ space: 8 }) {
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.citations, (citation: PageCitationView, index: number): void => {
                    this.citationChip(citation, index)
                  }, (citation: PageCitationView): string => `${citationKey(citation)}-${citation.comment ?? ''}`)
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
              TextInput({ text: this.commentDraft, placeholder: t('Add a comment') })
                .onChange((value: string): void => { this.updateComment(value); })
                .height(44)
                .fontSize(typeScale.body.fontSize)
                .backgroundColor(appearance.tokens().card)
                .borderRadius(10)
              ActionButton({
                label: t('Open conversation'), kind: 'primary',
                onTap: (): void => { this.openConversationAction(); },
              })
            }
            .width('100%')
          }
          Row({ space: 12 }) {
            Row() {
              Text(t('Pin'))
                .fontSize(typeScale.body.fontSize)
                .fontColor(appearance.tokens().link)
                .padding({ left: 8, right: 8 })
            }
            .constraintSize({ minHeight: 44 })
            .accessibilityText(t('Pin'))
            .bindMenu(this.pinMenu)
            .layoutWeight(1)
            ActionButton({ label: t('Comments'), kind: 'secondary', onTap: (): void => { this.openReview(true); } })
              .layoutWeight(1)
            ActionButton({ label: t('Share'), kind: 'secondary', onTap: (): void => { this.openShare(); } })
              .layoutWeight(1)
          }
          .width('100%')
        } else {
          ActionButton({ label: t('Try again'), kind: 'secondary', onTap: (): void => { void this.load(); } })
        }
      }
      .width('100%')
      .height('100%')
      .padding(16)
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .onShown((): void => { this.visible = true; void this.load(); })
    .onHidden((): void => { this.leave(); })
  }
}
