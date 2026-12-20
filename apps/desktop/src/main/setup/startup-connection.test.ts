import { EventEmitter } from "node:events";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { deferred } from "@rakazo/core/test-async";
import type { App } from "electron";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { desktop } from "../desktop-state.js";
import { quitWithLastWindow } from "../windows/app-lifetime.js";
import {
  createFixedServerStartup,
  fixedServerStartup,
  offlineRecoveryWindow,
} from "./startup-connection.js";

const { getAppPath, showMessageBox, quit, probeServer } = vi.hoisted(() => ({
  getAppPath: vi.fn(),
  showMessageBox: vi.fn(),
  quit: vi.fn(),
  probeServer: vi.fn(),
}));
vi.mock("electron", () => ({
  app: { getAppPath, getName: () => "BotONE", quit },
  dialog: { showMessageBox },
}));
vi.mock("../desktop-state.js", () => ({
  desktop: { quitting: false, mainWindow: {}, setupError: null, currentSetup: null },
}));
vi.mock("../i18n.js", () => ({ t: (text: string) => text }));
vi.mock("./probe-server.js", () => ({ probeServer }));

describe("fixed-server startup", () => {
  const url = "https://app.example.com";
  const error = "Timed out reaching that address.";

  beforeEach(() => {
    showMessageBox.mockReset();
    quit.mockReset();
    probeServer.mockReset();
  });

  it("opens the packaged server without a dialog when reachable", async () => {
    const connect = vi.fn().mockResolvedValue(null);

    await createFixedServerStartup(connect).open(url);

    expect(connect).toHaveBeenCalledExactlyOnceWith(url);
    expect(showMessageBox).not.toHaveBeenCalled();
    expect(quit).not.toHaveBeenCalled();
  });

  it("offers one retry dialog and retries the same server", async () => {
    const answer = deferred<{ response: number }>();
    const connect = vi.fn().mockResolvedValueOnce(error).mockResolvedValueOnce(null);
    const startup = createFixedServerStartup(connect);
    showMessageBox.mockReturnValueOnce(answer.promise);

    const opening = startup.open(url);
    await vi.waitFor(() =>
      expect(showMessageBox).toHaveBeenCalledExactlyOnceWith(
        expect.objectContaining({ detail: url, message: error, buttons: ["Retry", "Quit"] }),
      ),
    );
    await startup.open(url);
    expect(startup.busy()).toBe(true);
    expect(connect).toHaveBeenCalledExactlyOnceWith(url);
    answer.resolve({ response: 0 });
    await opening;

    expect(connect.mock.calls).toEqual([[url], [url]]);
    expect(startup.busy()).toBe(false);
  });

  it("quits when the user dismisses the retry dialog", async () => {
    const connect = vi.fn().mockResolvedValue(error);
    showMessageBox.mockResolvedValue({ response: 1 });

    await createFixedServerStartup(connect).open(url);

    expect(connect).toHaveBeenCalledExactlyOnceWith(url);
    expect(quit).toHaveBeenCalledOnce();
  });

  it("retries a fixed server whose probe passes but whose app document fails to load", async () => {
    const answer = deferred<{ response: number }>();
    showMessageBox.mockReturnValueOnce(answer.promise);
    probeServer.mockResolvedValue({ ok: true });
    const open = vi
      .fn()
      .mockImplementationOnce(async () => {
        desktop.setupError = "Page failed to load.";
      })
      .mockImplementationOnce(async () => {
        desktop.setupError = null;
      });
    const startup = fixedServerStartup({ open, applyPendingLinks: vi.fn() });

    const starting = startup.start({ kind: "app", url, source: "fixed" });
    await vi.waitFor(() =>
      expect(showMessageBox).toHaveBeenCalledExactlyOnceWith(
        expect.objectContaining({
          detail: url,
          message: "Page failed to load.",
          buttons: ["Retry", "Quit"],
        }),
      ),
    );
    expect(probeServer).toHaveBeenCalledOnce();
    expect(startup.busy()).toBe(true);

    answer.resolve({ response: 0 });
    await starting;
    expect(open).toHaveBeenCalledTimes(2);
    expect(startup.busy()).toBe(false);
  });

  it("keeps a fixed-server launch failure out of offline recovery", () => {
    const win = { isDestroyed: () => false };
    expect(offlineRecoveryWindow(false, win, false)).toBe(win);
    expect(offlineRecoveryWindow(false, win, true)).toBeNull();
    expect(offlineRecoveryWindow(true, win, false)).toBeNull();
    expect(offlineRecoveryWindow(false, null, false)).toBeNull();
    win.isDestroyed = () => true;
    expect(offlineRecoveryWindow(false, win, false)).toBeNull();
  });

  it("keeps the last window guard active only through the retry dialog and reconnect", async () => {
    const events = Object.assign(new EventEmitter() as EventEmitter & Pick<App, "on">, { quit });
    const closeLast = () => {
      const window = Object.assign(new EventEmitter(), { isDestroyed: () => true });
      events.emit("browser-window-created", {}, window);
      window.emit("closed");
    };
    const answer = deferred<{ response: number }>();
    showMessageBox.mockReturnValueOnce(answer.promise);
    const startup = createFixedServerStartup(
      vi.fn().mockResolvedValueOnce(error).mockResolvedValueOnce(null),
    );
    quitWithLastWindow(events, () => [], desktop, startup.busy);
    const opening = startup.open(url);
    await vi.waitFor(() => expect(showMessageBox).toHaveBeenCalledOnce());
    vi.stubGlobal("process", Object.create(process, { platform: { value: "linux" } }));
    try {
      closeLast();
      expect(quit).not.toHaveBeenCalled();
      answer.resolve({ response: 0 });
      await opening;
      closeLast();
      expect(quit).toHaveBeenCalledOnce();
    } finally {
      vi.unstubAllGlobals();
    }
  });

  const headers = { "X-Proxy-Token": "test-value" };
  it.each([
    { mode: "existing", serverUrl: url, headers },
    { mode: "existing", serverUrl: "https://other.example.com", headers },
    { mode: "new", serverUrl: "http://localhost:45173" },
  ] as const)(
    "uses only matching saved settings on launch and reopen with $serverUrl saved",
    async (saved) => {
      const dir = mkdtempSync(path.join(tmpdir(), "fixed-server-"));
      const open = vi.fn().mockResolvedValue(undefined);
      const applyPendingLinks = vi.fn();
      try {
        writeFileSync(
          path.join(dir, "package.json"),
          JSON.stringify({ defaultServerUrl: url, startAtDefaultServer: true }),
        );
        getAppPath.mockReturnValue(dir);
        vi.stubEnv("RAKAZO_WEB_URL", undefined);
        vi.stubEnv("RAKAZO_FORCE_SETUP", undefined);
        desktop.currentSetup = saved;
        probeServer.mockResolvedValue({ ok: true });
        const startup = fixedServerStartup({ open, applyPendingLinks });
        const target = await startup.resolve(dir);
        expect(desktop.currentSetup).toEqual(saved.serverUrl === url ? saved : null);
        await startup.start(target);
        expect(startup.reopen()).toBe(true);
        await vi.waitFor(() => expect(applyPendingLinks).toHaveBeenCalledOnce());
        const expected = [url, undefined, saved.serverUrl === url ? headers : undefined];
        expect(probeServer.mock.calls).toEqual([expected, expected]);
        expect(open.mock.calls).toEqual([[url], [url]]);
        desktop.currentTargetUrl = "https://switched.example.com";
        expect(startup.reopen()).toBe(false);
      } finally {
        desktop.currentSetup = null;
        desktop.currentTargetUrl = null;
        getAppPath.mockReset();
        vi.unstubAllEnvs();
        rmSync(dir, { recursive: true, force: true });
      }
    },
  );
});
