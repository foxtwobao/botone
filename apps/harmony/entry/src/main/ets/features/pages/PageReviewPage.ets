import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t, currentLocale } from '../../i18n/i18n';
import { rpc, captureContext, type RpcContext } from '../../net/rpc';
import { errorText } from '../../net/errors';
import { decodeRows } from '../../contract/decode';
import { ModelPageHeader, ModelSettingsRow } from '../models/ui/model-controls';
import {
  decodePageComment, decodePageReview, type PageCommentView, decodeImages,
  type PageReviewView,
} from '../../contract/decode-pages';
import { buildPageViewerDocument, loadPageRuntime } from './page-document';
import { readPageImages } from './page-images';
import { PageSandboxedHtmlPreview } from '../web/sandboxed-html/PageSandboxedHtmlPreview';
import { PageTapTracker } from './page-rules';
import { PageData } from './page-data';
import { contextIsCurrent } from '../../query/query-cache';
import { capturePageScope } from './page-scope';
import type { PageListAnswer } from './page-lists';
import { trackPageTouch } from './page-touch';
import {
  pageReviewSections, pageSelectionRequest, pageStateRequest,
} from './page-bridge-rules';
import {
  pageCommentActions, pageCommentDraftState, pageCommentSubmission, pageReviewContent, type PageShownView,
  type PageCommentActionsView, type PageCommentDraftInput, type PageCommentDraftState,
  type PageCommentDraftView, type PageCommentSubmissionView, type PageReviewCommentView,
  type PageReviewSummaryView, type PageSectionAnchorView, type PageSectionChoiceView,
  type PageSelectionView,
} from './page-review-rules';
import { subscribeSpaceChange } from '../../realtime/roster';
import { installConsentDialog } from '../chat/consent-dialog';
import { newClientNonce } from '../../thread/thread-send';

@ComponentV2
export struct PageReviewPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param pageId: string = '';
  @Param spaceId: string = '';
  @Param commentsFirst: boolean = false;
  @Param initialSelection: PageSelectionView | null = null;
  @Param selectionVersion: number = 0;
  @Local review: PageReviewView | null = null;
  @Local comments: PageCommentView[] = [];
  @Local html: string = '';
  @Local error: string = '';
  @Local commentError: string = '';
  @Local showComments: boolean = false;
  @Local publishing: boolean = false;
  @Local loading: boolean = false;
  @Local submitting: boolean = false;
  @Local draftId: string = '';
  @Local viewVersion: number = 0;
  @Local viewAnchor: PageCommentView | null = null;
  @Local cursor: string = '';
  @Local nextCursor: string = '';
  @Local body: string = '';
  @Local sectionValue: string = '';
  @Local sectionName: string = '';
  @Local selection: PageSelectionView | null = null;
  @Local anchors: PageSectionAnchorView[] = [];
  private generation: number = 0;
  private lastSubmission: PageCommentSubmissionView | null = null;
  private tap: PageTapTracker = new PageTapTracker();
  private data: PageData | null = null;
  @Local stateFailed: boolean = false;
  @Param dark: boolean = false;

  private offChanges: (() => void) | null = null;
  private offConsent: (() => void) | null = null;
  private initial: boolean = true;
  private commentsRead: number = 0;

  aboutToAppear(): void {
    this.showComments = this.commentsFirst;
    this.offConsent = installConsentDialog();
    this.offChanges = subscribeSpaceChange((kind: string): void => {
      if (kind === 'pages' && !this.draftId && !this.submitting && !this.loading) void this.refresh();
    });
    void this.load();
  }

  aboutToDisappear(): void {
    this.releaseDocument();
    this.offConsent?.();
    this.offChanges?.();
  }

  private releaseDocument(): void {
    this.generation += 1;
    this.data?.stop();
    this.data = null;
    this.tap.reset();
    this.html = '';
    this.anchors = [];
    this.stateFailed = false;
  }

  @Monitor('pageId', 'spaceId')
  onScopeChange(): void {
    this.review = null;
    this.comments = [];
    this.body = '';
    this.commentError = '';
    this.selection = null;
    this.nextCursor = '';
    this.cursor = '';
    this.draftId = '';
    this.viewVersion = 0;
    this.viewAnchor = null;
    this.publishing = false;
    this.submitting = false;
    void this.load();
  }

  @Monitor('dark')
  onThemeChange(): void {
    if (this.publishing || this.submitting) return;
    if (this.draftId) void this.previewDraft(this.draftId);
    else void this.load();
  }

  private async refresh(): Promise<void> {
    const generation = this.generation;
    const current = capturePageScope();
    try {
      const context = await captureContext(this.spaceId || null);
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const input: Record<string, Object> = {};
      input['pageId'] = this.pageId;
      const updated = decodePageReview(await rpc('pageReviews/get', input, { context: context }));
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      if (updated === null || updated.currentVersion !== this.review?.currentVersion) {
        await this.load();
      } else {
        await this.loadComments(context, generation);
      }
    } catch (err) {
      if (generation === this.generation && current()) this.error = errorText(err);
    }
  }

  private async load(): Promise<void> {
    this.releaseDocument();
    const generation = this.generation;
    this.loading = true;
    this.error = '';
    const current = capturePageScope();
    try {
      const context = await captureContext(this.spaceId || null);
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const input: Record<string, Object> = {};
      input['pageId'] = this.pageId;
      if (this.viewVersion > 0) input['version'] = this.viewVersion;
      const value = await rpc('pageReviews/get', input, { context: context });
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const review = decodePageReview(value as Object);
      if (review === null || review.id !== this.pageId || (this.viewVersion && review.version !== this.viewVersion)) {
        throw new Error(t("This page couldn't be shown."));
      }
      if (this.review?.version !== review.version) {
        this.selection = this.initial && review.version === this.selectionVersion ? this.initialSelection : null;
        this.sectionName = '';
        this.sectionValue = '';
        this.lastSubmission = null;
      }
      this.initial = false;
      this.review = review;
      await this.loadComments(context, generation);
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      await this.loadDocument(context, generation, review, null);
    } catch (err) {
      if (generation === this.generation && current()) this.error = errorText(err);
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  private async loadComments(context: RpcContext, generation: number): Promise<void> {
    const input: Record<string, Object> = {};
    input['pageId'] = this.pageId;
    if (this.cursor) input['cursor'] = this.cursor;
    const read = ++this.commentsRead;
    const value = await rpc('pageReviews/comments', input, { context: context });
    if (generation !== this.generation || read !== this.commentsRead || !contextIsCurrent(context)) return;
    const record = value as Record<string, Object>;
    this.comments = decodeRows(record['items'], decodePageComment) ?? [];
    const next = record['nextCursor'];
    this.nextCursor = typeof next === 'string' ? next as string : '';
  }

  private async loadDocument(context: RpcContext, generation: number, review: PageReviewView,
    revision: PageShownView | null): Promise<void> {
    const draft = this.draftId !== '';
    const content = pageReviewContent({
      page: { owner: review.owner, code: review.code, version: review.version,
        currentVersion: review.currentVersion, images: review.images },
      showingDraft: draft, draft: revision, reported: null,
    });
    const shown = content.shown;
    if (shown === null) throw new Error(t("This page couldn't be shown."));
    const pictures = readPageImages(context, this.pageId, shown.version, shown.images);
    const runtime = await loadPageRuntime(context.apiBase);
    const sources = await pictures;
    if (generation !== this.generation || !contextIsCurrent(context)) return;
    this.data = new PageData(context, this.pageId, shown.version);
    this.html = buildPageViewerDocument({
      runtime: runtime,
      code: shown.code, readerState: draft ? null : review.readerState,
      images: sources,
      theme: this.dark ? 'dark' : 'light',
      errorTitle: t("This page couldn't be shown."),
      review: !draft,
      commentLabel: !draft && review.version === review.currentVersion ? t('Comment') : undefined,
      reviewAnchor: this.viewAnchor?.section,
      reviewAnchorOccurrence: this.viewAnchor === null ? undefined : this.viewAnchor.sectionOccurrence,
      lang: currentLocale(),
      lists: true,
    });
  }

  private shownVersion(): number {
    return this.viewVersion > 0 ? this.viewVersion : (this.review?.version ?? 0);
  }

  private handleBridge = (message: Object, answer: PageListAnswer): void => {
    const data = this.data;
    if (data === null || !data.current()) return;
    const review = this.review;
    if (review === null) return;
    if (data.receiveList(message, this.tap.tapped(), answer)) return;
    if (this.draftId) return;
    const selection = pageSelectionRequest(message);
    if (selection !== null && !this.showComments && review.version === review.currentVersion
      && this.tap.consume(Date.now())) {
      this.selection = selection;
      this.commentError = '';
      this.showComments = true;
      return;
    }
    const values = pageStateRequest(message);
    if (values !== null && review.readerState !== null) data.save(values, (ok: boolean): void => { this.stateFailed = !ok; });
    const sections = pageReviewSections(message);
    if (sections !== null && review.version === this.shownVersion()) {
      this.anchors = sections;
    }
  };

  private draftState(): PageCommentDraftState {
    const input: PageCommentDraftInput = {
      sectionValue: this.sectionValue, sectionName: this.sectionName, body: this.body,
      sections: this.anchors, selection: this.selection,
    };
    return pageCommentDraftState(input);
  }

  private selectedLabel(): string {
    for (const choice of this.draftState().choices) {
      if (choice.value === this.sectionValue) return choice.label;
    }
    return '';
  }

  private async postComment(): Promise<void> {
    const review = this.review;
    const state = this.draftState();
    const anchor = state.anchor;
    if (review === null || review.version !== review.currentVersion || this.draftId
      || this.submitting || !state.ready || anchor === undefined) return;
    this.submitting = true;
    this.commentError = '';
    const draft: PageCommentDraftView = {
      version: review.version, section: anchor.section, sectionOccurrence: anchor.sectionOccurrence,
      body: `${state.prefix}${this.body.trim()}`,
    };
    // A retried post keeps its id, so the server saves the comment once.
    const submission = pageCommentSubmission(draft, this.lastSubmission, newClientNonce);
    this.lastSubmission = submission;
    const generation = this.generation;
    const current = capturePageScope();
    try {
      const context = await captureContext(this.spaceId || null);
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const input: Record<string, Object> = {};
      input['pageId'] = this.pageId;
      input['submissionId'] = submission.submissionId;
      input['version'] = submission.version;
      input['section'] = submission.section;
      if (submission.sectionOccurrence !== undefined) {
        input['sectionOccurrence'] = submission.sectionOccurrence;
      }
      input['body'] = submission.body;
      await rpc('pageReviews/comment', input, { context: context });
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      this.body = '';
      this.selection = null;
      this.lastSubmission = null;
      this.cursor = '';
      await this.loadComments(context, generation);
    } catch (err) {
      if (generation === this.generation && current()) this.commentError = errorText(err);
    } finally {
      if (generation === this.generation) this.submitting = false;
    }
  }

  private async commentWrite(proc: string, comment: PageCommentView,
    extra: Record<string, Object>): Promise<void> {
    if (this.submitting) return;
    this.submitting = true;
    this.commentError = '';
    const generation = this.generation;
    const current = capturePageScope();
    try {
      const context = await captureContext(this.spaceId || null);
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const input: Record<string, Object> = {};
      input['pageId'] = this.pageId;
      input['commentId'] = comment.id;
      for (const key of Object.keys(extra)) input[key] = extra[key];
      await rpc(proc, input, { context: context });
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      await this.loadComments(context, generation);
    } catch (err) {
      if (generation === this.generation && current()) this.commentError = errorText(err);
    } finally {
      if (generation === this.generation) this.submitting = false;
    }
  }

  private resolveComment(comment: PageCommentView, resolved: boolean): void {
    const extra: Record<string, Object> = {};
    extra['resolved'] = resolved;
    void this.commentWrite('pageReviews/resolve', comment, extra);
  }

  private askRevision(comment: PageCommentView): void {
    const extra: Record<string, Object> = {};
    if (comment.revisionId) extra['retryOf'] = comment.revisionId;
    void this.commentWrite('pageReviews/askRevision', comment, extra);
  }

  private status(comment: PageCommentView): string {
    if (comment.revisionStatus === 'published' && comment.resultVersion !== null) {
      return t('Published in revision {version}', { 'version': comment.resultVersion });
    }
    if (comment.revisionStatus === 'cancelled') return t('Request cancelled');
    if (comment.version !== this.review?.currentVersion) return t('Earlier revision');
    if (comment.revisionStatus === 'pending') return t('Bot draft requested');
    if (comment.revisionStatus === 'ready') return t('Draft ready');
    if (comment.revisionStatus === 'failed') return t("Bot couldn't draft a revision");
    return comment.resolvedAt ? t('Resolved') : '';
  }

  private actions(comment: PageCommentView): PageCommentActionsView {
    const review = this.review;
    const summary: PageReviewSummaryView = review === null
      ? { owner: false, version: 0, currentVersion: 0, canRequestRevision: false }
      : {
        owner: review.owner, version: review.version, currentVersion: review.currentVersion,
        canRequestRevision: review.canRequestRevision,
      };
    const view: PageReviewCommentView = {
      version: comment.version, mine: comment.mine, resolvedAt: comment.resolvedAt,
      section: comment.section, sectionOccurrence: comment.sectionOccurrence,
      revisionStatus: comment.revisionStatus, revisionId: comment.revisionId,
    };
    return pageCommentActions(summary, view);
  }

  private async previewDraft(requestId: string): Promise<void> {
    if (this.review?.owner !== true || this.publishing || this.submitting) return;
    this.draftId = requestId;
    this.loading = true;
    this.error = '';
    this.releaseDocument();
    const generation = this.generation;
    const current = capturePageScope();
    try {
      const context = await captureContext(this.spaceId || null);
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const input: Record<string, Object> = {};
      input['pageId'] = this.pageId;
      input['requestId'] = requestId;
      const value = await rpc('pageReviews/draft', input, { context: context });
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const record = value as Record<string, Object>;
      const code = record['code'];
      const images = decodeImages(record['images']);
      const review = this.review;
      if (typeof code !== 'string' || images === null || review === null) {
        throw new Error(t("This page couldn't be shown."));
      }
      this.showComments = false;
      await this.loadDocument(context, generation, review, { code: code, images: images, version: review.version });
    } catch (err) {
      if (generation === this.generation && current()) this.error = errorText(err);
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  private async publishDraft(): Promise<void> {
    if (this.publishing || !this.draftId || this.loading || !this.html || !this.review?.owner) return;
    this.publishing = true;
    this.error = '';
    const generation = this.generation;
    const current = capturePageScope();
    try {
      const context = await captureContext(this.spaceId || null);
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const input: Record<string, Object> = {};
      input['pageId'] = this.pageId;
      input['requestId'] = this.draftId;
      await rpc('pageReviews/publish', input, { context: context });
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      this.draftId = '';
      this.viewVersion = 0;
      this.viewAnchor = null;
      this.showComments = true;
      this.publishing = false;
      this.cursor = '';
      await this.load();
    } catch (err) {
      if (generation === this.generation && current()) this.error = errorText(err);
    } finally {
      if (generation === this.generation) this.publishing = false;
    }
  }

  private backToComments(): void {
    if (this.publishing) return;
    this.draftId = '';
    this.showComments = true;
    void this.load();
  }

  private showVersion(version: number, comment: PageCommentView | null): void {
    if (this.submitting || this.publishing) return;
    this.viewVersion = version;
    this.viewAnchor = comment;
    this.draftId = '';
    this.showComments = false;
    this.selection = null;
    void this.load();
  }

  @Builder
  sectionMenu(choices: PageSectionChoiceView[]) {
    Menu() {
      ForEach(choices, (choice: PageSectionChoiceView): void => {
        MenuItem({ content: choice.label })
          .selected(choice.value === this.sectionValue)
          .onClick((): void => { this.sectionValue = choice.value; })
      }, (choice: PageSectionChoiceView): string => choice.value)
    }
  }

  @Builder
  commentCard(comment: PageCommentView) {
    Column({ space: 4 }) {
      Text(comment.section)
        .fontSize(typeScale.secondary.fontSize)
        .fontWeight(FontWeight.Medium)
        .fontColor(appearance.tokens().foreground)
        .width('100%')
      Text(comment.author ?? t('Deleted account'))
        .fontSize(typeScale.caption.fontSize)
        .fontColor(appearance.tokens().mutedForeground)
        .width('100%')
      if (this.status(comment)) {
        Text(this.status(comment)).fontSize(typeScale.caption.fontSize).fontColor(appearance.tokens().mutedForeground)
      }
      Text(comment.body)
        .fontSize(typeScale.body.fontSize)
        .fontColor(appearance.tokens().foreground)
        .width('100%')
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
        Text(t('Revision {version}', { 'version': comment.version }))
          .fontSize(typeScale.caption.fontSize)
          .fontColor(appearance.tokens().link)
          .constraintSize({ minHeight: 44 })
          .onClick((): void => { this.showVersion(comment.version, comment); })
        if (this.actions(comment).canResolve) {
          Text(comment.resolvedAt ? t('Reopen') : t('Resolve'))
            .fontSize(typeScale.caption.fontSize)
            .fontColor(appearance.tokens().link)
            .constraintSize({ minHeight: 44 })
            .onClick((): void => { this.resolveComment(comment, comment.resolvedAt === null); })
        }
        if (this.actions(comment).canAsk) {
          Text(t('Ask bot to revise'))
            .fontSize(typeScale.caption.fontSize)
            .fontColor(appearance.tokens().link)
            .constraintSize({ minHeight: 44 })
            .onClick((): void => { this.askRevision(comment); })
        }
        if (this.actions(comment).draftId !== null) {
          Text(t('Preview draft'))
            .fontSize(typeScale.caption.fontSize)
            .fontColor(appearance.tokens().link)
            .constraintSize({ minHeight: 44 })
            .onClick((): void => {
              const id = this.actions(comment).draftId;
              if (id !== null) void this.previewDraft(id);
            })
        }
      }
      .width('100%')
    }
    .width('100%')
    .padding(10)
    .backgroundColor(appearance.tokens().card)
    .borderRadius(10)
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    NavDestination() {
      Column({ space: 10 }) {
        ModelPageHeader({
          title: this.draftId
            ? t('Draft revision')
            : this.showComments ? t('Comments') : (this.review?.title ?? t('Page')),
          actionLabel: this.draftId
            ? t('Publish revision') : this.showComments ? t('View page') : t('Comments'),
          actionBusy: this.publishing,
          actionEnabled: this.review !== null && !this.loading && !this.submitting && (!this.draftId || this.html.length > 0),
          onBack: (): void => { this.stack.pop(); },
          onAction: (): void => {
            if (this.draftId) {
              void this.publishDraft();
            } else {
              this.showComments = !this.showComments;
            }
          },
        })
        ErrorText({ message: this.error })
        if (this.stateFailed) {
          ErrorText({ message: t("Your changes aren't saved. Check your connection.") })
        }
        if (this.viewVersion > 0 && !this.draftId) {
          Row({ space: 12 }) {
            Text(t('Revision {version}', { 'version': this.viewVersion }))
              .fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().mutedForeground)
              .layoutWeight(1)
            Text(t('Back to latest'))
              .fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().link)
              .constraintSize({ minHeight: 44 })
              .onClick((): void => { this.showVersion(0, null); })
          }
          .width('100%')
        }
        if (this.draftId) {
          ActionButton({ label: t('Back to comments'), kind: 'secondary', disabled: this.publishing,
            onTap: (): void => { this.backToComments(); } })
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
            .visibility(this.showComments ? Visibility.None : Visibility.Visible)
            .onTouch((event: TouchEvent): void => { trackPageTouch(this.tap, event); })
        } else if (this.error && !this.draftId) {
          ActionButton({ label: t('Try again'), kind: 'secondary', onTap: (): void => { void this.load(); } })
        }
        if (this.showComments && !this.draftId && !this.loading) {
          Scroll() {
            Column({ space: 10 }) {
              if (this.review !== null && this.review.version === this.review.currentVersion && !this.draftId) {
                if (this.selection !== null) {
                  ModelSettingsRow({ title: this.selection.text, chevron: false, interactive: false })
                } else if (this.draftState().choices.length > 0) {
                  ModelSettingsRow({
                    title: t('Section'),
                    detail: this.selectedLabel() || t('Choose a section'), interactive: false,
                    chevron: true,
                  })
                    .bindMenu(this.sectionMenu(this.draftState().choices))
                } else {
                  TextInput({ text: $$this.sectionName, placeholder: t('Section name') })
                    .height(44)
                    .fontSize(typeScale.body.fontSize)
                    .backgroundColor(appearance.tokens().card)
                    .borderRadius(10)
                    .maxLength(200)
                    .accessibilityText(t('Section name'))
                }
                TextInput({ text: $$this.body, placeholder: t('Write a comment') })
                  .height(88)
                  .fontSize(typeScale.body.fontSize)
                  .backgroundColor(appearance.tokens().card)
                  .borderRadius(10)
                  .maxLength(this.draftState().maxLength)
                  .accessibilityText(t('Comment'))
                ActionButton({
                  label: t('Post comment'), kind: 'primary', busy: this.submitting,
                  disabled: !this.draftState().ready,
                  onTap: (): void => { void this.postComment(); },
                })
              }
              ErrorText({ message: this.commentError })
              if (this.comments.length === 0) {
                Text(t('No comments yet.'))
                  .fontSize(typeScale.secondary.fontSize)
                  .fontColor(appearance.tokens().mutedForeground)
              }
              ForEach(this.comments, (comment: PageCommentView): void => {
                this.commentCard(comment)
              }, (comment: PageCommentView): string => `${JSON.stringify(comment)}-${this.review?.currentVersion}`)
              if (this.cursor) {
                ActionButton({
                  label: t('Newest comments'), kind: 'secondary', disabled: this.submitting,
                  onTap: (): void => { this.cursor = ''; void this.load(); },
                })
              }
              if (this.nextCursor) {
                ActionButton({
                  label: t('Older comments'), kind: 'secondary', disabled: this.submitting,
                  onTap: (): void => { this.cursor = this.nextCursor; void this.load(); },
                })
              }
            }
            .width('100%')
          }
          .layoutWeight(1)
        }
      }
      .padding(16)
      .width('100%')
      .height('100%')
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
  }
}
