import { app, dialog } from "electron";
import { desktop } from "../desktop-state.js";
import { t } from "../i18n.js";
import type { PackagedTarget } from "./packaged-startup.js";
import { resolvePackagedStartupTarget } from "./packaged-startup.js";
import { probeServer } from "./probe-server.js";

/** A release retries the same server without opening the instance chooser. */
export function createFixedServerStartup(connect: (url: string) => Promise<string | null>) {
  let inProgress = false;
  return {
    busy: () => inProgress,
    async open(url: string) {
      if (inProgress) return;
      inProgress = true;
      try {
        while (!desktop.quitting) {
          const error = await connect(url);
          if (desktop.quitting) return;
          if (error === null) {
            if (process.platform !== "darwin" && desktop.mainWindow === null) app.quit();
            return;
          }
          const { response } = await dialog.showMessageBox({
            type: "warning",
            title: app.getName(),
            message: error,
            detail: url,
            buttons: [t("Retry"), t("Quit")],
            defaultId: 0,
            cancelId: 1,
            noLink: true,
          });
          if (response !== 0) {
            app.quit();
            return;
          }
        }
      } finally {
        inProgress = false;
      }
    },
  };
}

/**
 * A release that names one server opens that server on every launch and on every reopen of
 * its window, asking Retry or Quit while it cannot be reached.
 */
export function fixedServerStartup(deps: {
  open: (url: string) => Promise<void>;
  applyPendingLinks: () => void;
}) {
  let url: string | null = null;
  const startup = createFixedServerStartup(async (target) => {
    desktop.setupError = null;
    const reachability = await probeServer(target, undefined, desktop.currentSetup?.headers);
    if (!reachability.ok) return reachability.error ?? t("Could not reach that address.");
    await deps.open(target);
    return desktop.setupError;
  });
  return {
    busy: startup.busy,
    /** The packaged server is not one of the saved servers, so an earlier setup does not apply to it. */
    async resolve(userDataDir: string) {
      const target = await resolvePackagedStartupTarget(app.getAppPath(), userDataDir, {
        envUrl: process.env.RAKAZO_WEB_URL,
        saved: desktop.currentSetup,
        forceSetup: process.env.RAKAZO_FORCE_SETUP === "1",
      });
      if (target.kind === "app" && target.source === "fixed") {
        url = target.url;
        if (
          desktop.currentSetup?.mode !== "existing" ||
          desktop.currentSetup.serverUrl !== target.url
        )
          desktop.currentSetup = null;
      }
      return target;
    },
    /** Reopens the packaged server; false when the window shows another server. */
    reopen(): boolean {
      if (url === null || (desktop.currentTargetUrl ?? url) !== url) return false;
      void startup.open(url).then(deps.applyPendingLinks);
      return true;
    },
    start: (target: PackagedTarget) =>
      target.kind === "app" && target.source === "fixed" ? startup.open(target.url) : null,
  };
}

/** Fixed launches retry through the dialog. Other launches use the offline page. */
export function offlineRecoveryWindow<T extends { isDestroyed(): boolean }>(
  switching: boolean,
  win: T | null,
  fixedStartup: boolean,
): T | null {
  return !switching && !fixedStartup && win !== null && !win.isDestroyed() ? win : null;
}
