import { deferred } from "@rakazo/core/test-async";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { desktop } from "../desktop-state.js";
import { createFixedServerStartup, fixedServerStartup } from "./startup-connection.js";

const { showMessageBox, quit, probeServer } = vi.hoisted(() => ({
  showMessageBox: vi.fn(),
  quit: vi.fn(),
  probeServer: vi.fn(),
}));
vi.mock("electron", () => ({
  app: { getName: () => "BotONE", quit },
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
});
