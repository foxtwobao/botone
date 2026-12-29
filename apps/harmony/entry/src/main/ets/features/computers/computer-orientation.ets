// Full-screen computer orientation. Every exit calls restore, and restoration clears its
// captured window before awaiting so a late close cannot rotate a later page.
import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';

export interface ComputerOrientationHost {
  read: () => number;
  apply: (orientation: number) => Promise<void>;
}

export class ComputerOrientationController {
  private host: ComputerOrientationHost | null = null;
  private previous: number | null = null;
  private pending: Promise<void> = Promise.resolve();

  private enqueue(action: () => Promise<void>): Promise<void> {
    const next = this.pending.then(action, action);
    this.pending = next.catch((): void => {});
    return next;
  }

  async landscape(host: ComputerOrientationHost): Promise<boolean> {
    if (this.host === null) {
      this.host = host;
      this.previous = host.read();
    }
    const applied = await this.enqueue(async (): Promise<void> => {
      if (this.host !== host) return;
      await host.apply(2); // window.Orientation.LANDSCAPE
    }).then((): boolean => this.host === host).catch((): boolean => false);
    if (!applied) await this.restore();
    return applied;
  }

  async restore(): Promise<void> {
    const host = this.host;
    const previous = this.previous;
    this.host = null;
    this.previous = null;
    if (host === null || previous === null) return;
    try {
      // Queue behind an in-flight rotation, so a late close always leaves the original orientation.
      await this.enqueue(async (): Promise<void> => { await host.apply(previous); });
    } catch (err) {
      // The window may already be destroyed; no reference or pending retry survives.
    }
  }
}

export async function computerOrientationHost(context: common.Context): Promise<ComputerOrientationHost | null> {
  try {
    const host = await window.getLastWindow(context);
    return {
      read: (): number => host.getPreferredOrientation(),
      apply: async (orientation: number): Promise<void> => {
        await host.setPreferredOrientation(orientation as window.Orientation);
      },
    };
  } catch (err) {
    return null;
  }
}
