import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { rpc, captureContext } from '../../net/rpc';
import { capturePageScope } from './page-scope';
import { errorText } from '../../net/errors';
import { decodeRows } from '../../contract/decode';
import { ModelPageHeader, ModelSettingsRow } from '../models/ui/model-controls';
import type { ThreadRoute } from '../chat/thread-route';
import { decodeSharedPage, type SharedPageRow } from '../../contract/decode-pages';
import { subscribeSpaceChange } from '../../realtime/roster';
import { contextIsCurrent } from '../../query/query-cache';

@ComponentV2
export struct SharedPagesPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param spaceId: string = '';
  @Local items: SharedPageRow[] = [];
  @Local error: string = '';
  @Local loading: boolean = false;
  @Local nextCursor: string = '';
  private generation: number = 0;

  private offChanges: (() => void) | null = null;

  aboutToAppear(): void {
    this.offChanges = subscribeSpaceChange((kind: string): void => {
      if (kind === 'pages') void this.load();
    });
    void this.load();
  }

  aboutToDisappear(): void {
    this.generation += 1;
    this.offChanges?.();
    this.offChanges = null;
  }

  @Monitor('spaceId')
  onScopeChange(): void {
    this.items = [];
    this.nextCursor = '';
    void this.load();
  }

  private async load(more: boolean = false): Promise<void> {
    const generation = ++this.generation;
    const cursor = more ? this.nextCursor : '';
    this.loading = true;
    this.error = '';
    const current = capturePageScope();
    try {
      const input: Record<string, Object> = {};
      if (cursor) input['cursor'] = cursor;
      const context = await captureContext(this.spaceId || null);
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const value = await rpc('pageReviews/list', input, { context: context });
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const record = value as Record<string, Object>;
      const rows = decodeRows(record['items'], decodeSharedPage) ?? [];
      this.items = more ? this.items.concat(rows) : rows;
      const next = record['nextCursor'];
      this.nextCursor = typeof next === 'string' ? next as string : '';
    } catch (err) {
      if (generation === this.generation && current()) this.error = errorText(err);
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  private open(row: SharedPageRow): void {
    const route: ThreadRoute = {
      botId: '', groupId: '', title: row.title, pageId: row.id, spaceId: this.spaceId,
    };
    this.stack.pushPathByName('pageReview', route);
  }

  build() {
    NavDestination() {
      Column({ space: 12 }) {
        ModelPageHeader({ title: t('Pages shared with you'), onBack: (): void => { this.stack.pop(); } })
        ErrorText({ message: this.error })
        if (this.loading && this.items.length === 0) {
          LoadingProgress().width(28).height(28).color(appearance.tokens().foreground)
        }
        if (this.items.length === 0 && !this.loading && !this.error) {
          Text(t('No pages shared with you yet.'))
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .padding(16)
        }
        Scroll() {
          Column() {
            ForEach(this.items, (row: SharedPageRow): void => {
              ModelSettingsRow({
                title: row.title, chevron: true,
                onTap: (): void => { this.open(row); },
              })
            }, (row: SharedPageRow): string => row.id)
            if (this.nextCursor) {
              ActionButton({
                label: t('Show more'), kind: 'secondary', busy: this.loading,
                onTap: (): void => { void this.load(true); },
              })
            }
          }
          .width('100%')
        }
        .layoutWeight(1)
      }
      .padding(16)
      .width('100%')
      .height('100%')
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
  }
}
