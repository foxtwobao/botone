import type { Session } from "electron";
import { app } from "electron";
import {
  configureDesktopMonitoring,
  desktopReportsErrors,
  disableDesktopMonitoring,
  refreshDesktopMonitoringUser,
} from "./monitoring.js";

let monitoringSession: Session | undefined;
let monitoringTargetUrl: string | undefined;
let stopMonitoringSession: (() => void) | undefined;

/** Point the session's cookie changes at the monitoring user refresh for the active server. */
export function activateDesktopMonitoring(url: string | undefined, targetSession?: Session) {
  if (monitoringTargetUrl === url && monitoringSession === targetSession) return;
  stopMonitoringSession?.();
  stopMonitoringSession = undefined;
  monitoringTargetUrl = url;
  monitoringSession = targetSession;
  if (!url || !targetSession) {
    disableDesktopMonitoring();
    return;
  }
  const fetchMonitoringConfig = () =>
    targetSession.fetch(new URL("/api/monitoring/config", url).href, {
      signal: AbortSignal.timeout(8_000),
    });
  const targetHost = new URL(url).hostname;
  const refreshMonitoringUser = (_event: Electron.Event, cookie?: Electron.Cookie) => {
    if (cookie?.domain) {
      const domain = cookie.domain.replace(/^\./, "");
      if (targetHost !== domain && !targetHost.endsWith(`.${domain}`)) return;
    }
    if (monitoringSession === targetSession && monitoringTargetUrl === url)
      void refreshDesktopMonitoringUser(fetchMonitoringConfig);
  };
  targetSession.cookies.on("changed", refreshMonitoringUser);
  stopMonitoringSession = () =>
    targetSession.cookies.removeListener("changed", refreshMonitoringUser);
  void configureDesktopMonitoring(fetchMonitoringConfig, {
    version: app.getVersion(),
    base: url,
    reportsErrors: desktopReportsErrors(app.isPackaged),
  });
}

/** Whether hang reports belong to the server this window opened, not one since selected. */
export function isMonitoredDesktopTarget(url: string, targetSession?: Session): boolean {
  return monitoringTargetUrl === url && monitoringSession === targetSession;
}
