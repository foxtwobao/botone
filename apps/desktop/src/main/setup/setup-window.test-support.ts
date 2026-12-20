import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { app } from "electron";
import type { Mock } from "vitest";
import { afterEach, describe, expect, it, vi } from "vitest";
import { desktop } from "../desktop-state.js";

export function testPackagedSetup(
  invoke: (channel: string, ...args: unknown[]) => unknown,
  probeServer: Mock,
) {
  it("offers the packaged default in setup after a launch failure", () => {
    const dir = mkdtempSync(path.join(tmpdir(), "setup-default-"));
    const previousStack = desktop.localStack;
    const url = "https://default.example.test";
    try {
      writeFileSync(path.join(dir, "package.json"), JSON.stringify({ defaultServerUrl: url }));
      vi.mocked(app.getAppPath).mockReturnValue(dir);
      desktop.localStack = { ...previousStack, webUrl: () => "http://localhost:45173" };
      expect(invoke("desktop.setup.state")).toMatchObject({ cloudUrl: url });
    } finally {
      vi.mocked(app.getAppPath).mockReset();
      desktop.localStack = previousStack;
      rmSync(dir, { recursive: true, force: true });
    }
  });

  describe("desktop.setup.test", () => {
    const tunnel = "http://app.example-tunnel.net:8080";
    const headers = { "CF-Access-Client-Id": "id.access", "CF-Access-Client-Secret": "secret" };
    afterEach(() => vi.unstubAllEnvs());

    it("refuses to probe a listed plain-HTTP host with credentials", async () => {
      vi.stubEnv("RAKAZO_DESKTOP_PLAIN_HTTP_HOSTS", ".example-tunnel.net");
      expect(await invoke("desktop.setup.test", tunnel, headers)).toMatchObject({ ok: false });
      expect(probeServer).not.toHaveBeenCalled();
    });

    it("probes a listed plain-HTTP host with empty headers", async () => {
      vi.stubEnv("RAKAZO_DESKTOP_PLAIN_HTTP_HOSTS", ".example-tunnel.net");
      expect(await invoke("desktop.setup.test", tunnel, {})).toEqual({ ok: true });
      expect(probeServer).toHaveBeenCalledExactlyOnceWith(tunnel, undefined, {});
    });
  });
}
