import { PageTapTracker } from './page-rules';

export function trackPageTouch(tap: PageTapTracker, event: TouchEvent): void {
  if (event.type === TouchType.Cancel || event.touches.length > 1) {
    tap.reset();
    return;
  }
  const touch = event.changedTouches[0] ?? event.touches[0];
  if (touch === undefined) return;
  if (event.type === TouchType.Down) tap.down(touch.x, touch.y);
  if (event.type === TouchType.Move) tap.move(touch.x, touch.y);
  if (event.type === TouchType.Up) tap.up(touch.x, touch.y, Date.now());
}
