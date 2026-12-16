import type { App, BrowserWindow } from "electron";

type Closable = Pick<BrowserWindow, "isDestroyed">;

export const pointWindows = new WeakSet<Closable>();

export function closesApp(
  closed: Closable,
  open: readonly Closable[],
  state: {
    platform: NodeJS.Platform;
    liveProbeWindows: number;
    quitting: boolean;
    /** The fork's packaged build: a Retry or Quit dialog is pending and needs no window. */
    starting?: boolean;
  },
): boolean {
  if (state.platform === "darwin" || state.quitting || state.liveProbeWindows > 0) return false;
  if (state.starting) return false;
  if (pointWindows.has(closed)) return false;
  return !open.some((win) => win !== closed && !win.isDestroyed() && !pointWindows.has(win));
}

/** The fork's packaged build keeps the app alive while its Retry or Quit dialog is pending. */
export function withStartupGuard(
  state: { liveProbeWindows: number; quitting: boolean },
  starting: () => boolean,
) {
  return {
    get liveProbeWindows() {
      return state.liveProbeWindows;
    },
    get quitting() {
      return state.quitting;
    },
    get starting() {
      return starting();
    },
  };
}

export function quitWithLastWindow(
  app: Pick<App, "on" | "quit">,
  windows: () => readonly Closable[],
  state: { liveProbeWindows: number; quitting: boolean; starting?: boolean },
) {
  app.on("window-all-closed", () => {});
  app.on("browser-window-created", (_event, created) => {
    created.once("closed", () => {
      if (closesApp(created, windows(), { ...state, platform: process.platform })) app.quit();
    });
  });
}
