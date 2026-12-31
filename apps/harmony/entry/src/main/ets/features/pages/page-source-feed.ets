// Mirrors createPageSourceFeed. Only an incoming server tick can trigger an automatic read.
export class PageSourceFeed {
  private reading: number = 0;
  private sequence: number = 0;
  private lastAt: number = 0;
  private failures: number = 0;
  private stopped: boolean = false;

  begin(askedByPage: boolean, now: number): number {
    if (askedByPage) this.stopped = false;
    this.reading += 1;
    this.lastAt = now;
    return ++this.sequence;
  }

  finish(sequence: number, error?: string): boolean {
    this.reading = Math.max(0, this.reading - 1);
    if (sequence !== this.sequence) return false;
    this.failures = error === undefined ? 0 : this.failures + 1;
    this.stopped = error === 'not_connected' || error === 'forbidden';
    return true;
  }

  acts(everySeconds: number, hidden: boolean, now: number): boolean {
    if (hidden || this.stopped || this.reading > 0) return false;
    const every = everySeconds * 1000;
    const gap = Math.min(every * Math.pow(2, this.failures), Math.max(every, 3600000));
    return now - this.lastAt >= gap * 0.9;
  }
}

export function pageSourceErrorOf(code: string): string {
  if (code === 'PAGE_SOURCE_NOT_CONNECTED') return 'not_connected';
  if (code === 'PAGE_SOURCE_FORBIDDEN') return 'forbidden';
  if (code === 'PAGE_SOURCE_TOO_LARGE') return 'too_large';
  if (code === 'PAGE_SOURCE_RATE_LIMITED') return 'rate_limited';
  return 'failed';
}
