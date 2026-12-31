import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ChatAvatar } from '../../uikit/avatar';
import { ModelPageHeader } from '../models/ui/model-controls';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { rpc } from '../../net/rpc';
import { RpcError, errorText } from '../../net/errors';
import { currentSessionGeneration, selectedSpaceId } from '../../net/session';
import { spaceSwitcher } from '../spaces/space-switch-controller';
import { decodeInboxSpaces, decodeSearchHits } from '../inbox/inbox-decode';
import type { InboxSpaceView } from '../inbox/inbox-organization';
import { buildSearchResults, normalizeSpaceSearchQuery, searchPreviewParts, searchResultDestination } from './search-rules';
import type { SearchResultRow } from './search-rules';
import type { SearchHitView, SearchPreviewPart } from './search-rules';
import { cachedInboxSpaces } from '../inbox/inbox-offline';

@ComponentV2
export struct SearchPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Local query: string = '';
  @Local spaces: InboxSpaceView[] = [];
  @Local hits: SearchHitView[] = [];
  @Local loading: boolean = false;
  @Local error: string = '';
  private timer: number = -1;
  private request: number = 0;
  private opening: boolean = false;

  aboutToAppear(): void {
    void this.loadSpaces();
  }

  aboutToDisappear(): void {
    this.request += 1;
    if (this.timer >= 0) clearTimeout(this.timer);
    this.timer = -1;
  }

  private async loadSpaces(): Promise<void> {
    this.error = '';
    const cached = cachedInboxSpaces();
    if (cached.length > 0) this.spaces = cached;
    try {
      const decoded = decodeInboxSpaces(await rpc('spaces/list', {}));
      if (decoded === null) throw new Error(t('Could not load spaces'));
      this.spaces = decoded;
    } catch (err) {
      this.error = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not load spaces'));
    }
  }

  private queryChanged(value: string): void {
    this.request += 1;
    this.query = value;
    this.hits = [];
    this.error = '';
    if (this.timer >= 0) clearTimeout(this.timer);
    this.timer = -1;
    if (!normalizeSpaceSearchQuery(value)) {
      this.loading = false;
      return;
    }
    this.loading = true;
    // The 200 ms debounce is upstream's only timer: a replaced query cancels the previous request.
    this.timer = setTimeout((): void => { this.timer = -1; void this.search(); }, 200);
  }

  private queryBody(q: string): Record<string, Object> {
    const body: Record<string, Object> = {};
    body['q'] = q;
    return body;
  }

  private async search(): Promise<void> {
    const q = normalizeSpaceSearchQuery(this.query);
    if (!q) return;
    const request = ++this.request;
    const generation = currentSessionGeneration();
    this.loading = true;
    this.error = '';
    try {
      const result = await rpc('search/query', this.queryBody(q));
      if (request !== this.request || generation !== currentSessionGeneration()) return;
      const decoded = decodeSearchHits(result);
      if (decoded === null) throw new Error(t('Could not search'));
      this.hits = decoded;
    } catch (err) {
      if (request === this.request && generation === currentSessionGeneration()) {
        this.error = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not search'));
        this.hits = [];
      }
    } finally {
      if (request === this.request) this.loading = false;
    }
  }

  private results(): SearchResultRow[] {
    return buildSearchResults(this.spaces, this.query, this.hits);
  }

  private async open(row: SearchResultRow): Promise<void> {
    if (this.opening) return;
    this.opening = true;
    const generation = currentSessionGeneration();
    try {
      if (row.spaceId && row.spaceId !== selectedSpaceId()) {
        if (!await spaceSwitcher.switchTo(row.spaceId)) {
          this.error = t('Could not switch spaces');
          return;
        }
        this.stack.clear();
      }
      if (generation !== currentSessionGeneration()) return;
      this.stack.pushPathByName(searchResultDestination(row), row.route);
    } catch (err) {
      this.error = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not switch spaces'));
    } finally {
      this.opening = false;
    }
  }

  @Builder
  result(row: SearchResultRow) {
    Row({ space: 12 }) {
      ChatAvatar({ kind: row.groupId ? 'group' : 'bot', name: row.title, diameter: 48 })
      Column({ space: 3 }) {
        Row({ space: 8 }) {
          Text(row.title).fontSize(typeScale.cardTitle.fontSize).fontColor(appearance.tokens().foreground)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          Text(t(row.label)).fontSize(typeScale.caption.fontSize).fontColor(appearance.tokens().mutedForeground)
        }
        .width('100%')
        this.highlightedPreview(row)
      }
      .layoutWeight(1).alignItems(HorizontalAlign.Start)
    }
    .width('100%').constraintSize({ minHeight: 64 }).padding({ left: 16, right: 16, top: 8, bottom: 8 })
      .accessibilityText(`${row.title}, ${t(row.label)}, ${row.preview}`)
      .onClick((): void => { void this.open(row); })
  }

  @Builder
  highlightedPreview(row: SearchResultRow) {
    Text() {
      ForEach(searchPreviewParts(row.preview, this.query), (part: SearchPreviewPart): void => {
        Span(part.text)
          .fontColor(part.match ? appearance.tokens().foreground : appearance.tokens().mutedForeground)
          .fontWeight(part.match ? FontWeight.Medium : FontWeight.Normal)
      }, (part: SearchPreviewPart, index: number): string => `${index}:${part.text}`)
    }
    .fontSize(typeScale.secondary.fontSize).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
  }

  build() {
    NavDestination() {
      Column() {
        ModelPageHeader({ title: t('Search'), onBack: (): void => { this.stack.pop(); } })
        Row() {
          Row() {
            TextInput({ text: this.query, placeholder: t('Search') })
              .id('search-field').accessibilityText(t('Search')).height(44).fontSize(17).width('100%')
              .backgroundColor(appearance.tokens().muted).borderRadius(22)
              .onChange((value: string): void => { this.queryChanged(value); })
              .onSubmit((): void => {
                if (this.timer >= 0) clearTimeout(this.timer);
                this.timer = -1;
                void this.search();
              })
          }
          .layoutWeight(1)
        }
        .width('100%').padding({ left: 16, right: 16, bottom: 12 })
        if (this.loading) {
          Row() { LoadingProgress().width(24).height(24).color(appearance.tokens().foreground) }
            .padding(16)
        }
        if (this.error) {
          Column({ space: 12 }) {
            ErrorText({ message: this.error })
            ActionButton({ label: t('Try again'), kind: 'secondary', onTap: (): void => { if (!this.spaces.length) void this.loadSpaces(); void this.search(); } })
          }.padding(16)
        }
        List() {
          ForEach(this.results(), (row: SearchResultRow): void => {
            ListItem() { this.result(row) }
          }, (row: SearchResultRow): string => JSON.stringify([row.key, row.title, row.preview, this.query]))
        }
        .layoutWeight(1).width('100%').scrollBar(BarState.Off)
        if (!this.loading && !this.error && this.results().length === 0) {
          Text(t('No results')).fontSize(typeScale.body.fontSize).fontColor(appearance.tokens().mutedForeground)
            .padding(24)
        }
      }
      .width('100%').height('100%').backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
  }
}
