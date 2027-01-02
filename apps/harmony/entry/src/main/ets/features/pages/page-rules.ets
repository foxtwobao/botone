// B14 list/detail helpers ported from mobile pages.ts and @rakazo/i18n/page-review.
import { t } from '../../i18n/i18n';
import type { PageSummaryView } from '../../contract/decode-pages';

export const PAGE_ACTION_WINDOW_MS = 1000;
export const PAGE_TAP_SLOP = 10;
export const PAGE_TITLE_MAX_LENGTH = 200;

export interface PageTouchPoint {
  x: number;
  y: number;
}

export function pageTapStart(start: PageTouchPoint | null, touch: PageTouchPoint): PageTouchPoint | null {
  if (start === null) return null;
  const moved = Math.hypot(touch.x - start.x, touch.y - start.y);
  return moved <= PAGE_TAP_SLOP ? start : null;
}

export function pageActionAllowed(tappedAt: number, now: number): boolean {
  if (tappedAt <= 0) return false;
  return now >= tappedAt && now - tappedAt <= PAGE_ACTION_WINDOW_MS;
}

export function sortPagesPinnedFirst(items: PageSummaryView[]): PageSummaryView[] {
  const copy: PageSummaryView[] = [];
  for (const item of items) copy.push(item);
  copy.sort((left: PageSummaryView, right: PageSummaryView): number => {
    if (left.pinned !== right.pinned) return left.pinned ? -1 : 1;
    return right.updatedAt.localeCompare(left.updatedAt);
  });
  return copy;
}

export function pageSharingLabel(visibility: string, spaceWide: boolean): string {
  if (visibility === 'people' && spaceWide) return t('Everyone in this Space');
  if (visibility === 'people') return t('Specific people');
  if (visibility === 'link') return t('Shared');
  return '';
}

/** One tap on the page arms the next action for a second (mobile usePageTap). */
export class PageTapTracker {
  private start: PageTouchPoint | null = null;
  private tappedAt: number = 0;

  down(x: number, y: number): void {
    this.start = { x: x, y: y };
  }

  move(x: number, y: number): void {
    this.start = pageTapStart(this.start, { x: x, y: y });
  }

  up(x: number, y: number, now: number): void {
    const end: PageTouchPoint = { x: x, y: y };
    const kept = pageTapStart(this.start, end);
    this.start = null;
    if (kept !== null) this.tappedAt = now;
  }

  /** Whether a page may act now; a granted action uses the tap up. */
  consume(now: number): boolean {
    if (!pageActionAllowed(this.tappedAt, now)) return false;
    this.tappedAt = 0;
    return true;
  }

  /** Whether an action may run now, without using the tap up. */
  allowed(now: number): boolean {
    return pageActionAllowed(this.tappedAt, now);
  }

  /** True when a tap happened at some point since the page opened, as list writes need. */
  tapped(): boolean {
    return this.tappedAt > 0;
  }

  reset(): void {
    this.tappedAt = 0;
    this.start = null;
  }
}

export interface PageChatTargetView {
  kind: string;
  threadKey: string;
}

export function pageChatTarget(page: PageSummaryView): PageChatTargetView | null {
  if (page.groupId) return { kind: 'group', threadKey: page.groupId };
  if (page.botId) return { kind: 'bot', threadKey: page.botId };
  return null;
}

export function pageListScopeLabel(botId: string, groupId: string): string {
  if (groupId) return t('Pages this group builds for you appear here.');
  if (botId) return t('Pages this bot builds for you appear here.');
  return t('Pages');
}
