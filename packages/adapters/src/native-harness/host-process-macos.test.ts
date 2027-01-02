import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { afterEach, describe, expect, it, vi } from "vitest";
import {
  MACOS_HOST_OWNER,
  MACOS_HOST_PROBE_OK,
  probeMacosHostOwnership,
  probeSignalWithRetries,
  resolveMacosHostOwnerPath,
  spawnMacosHostCommand,
} from "./host-process-macos.js";

const roots: string[] = [];
afterEach(() => {
  for (const root of roots.splice(0)) rmSync(root, { recursive: true, force: true });
});

function tempDir(prefix: string) {
  const dir = mkdtempSync(path.join(tmpdir(), prefix));
  roots.push(dir);
  return dir;
}

function fakeExecutable(filePath: string, content: string) {
  mkdirSync(path.dirname(filePath), { recursive: true });
  writeFileSync(filePath, content, { mode: 0o755 });
  chmodSync(filePath, 0o755);
  return filePath;
}

describe("probeSignalWithRetries", () => {
  const identity = () => ({ unique: 1n });
  const instant = () => Promise.resolve();

  it("signals a settled identity on the first attempt", async () => {
    const send = vi.fn(() => true);
    expect(await probeSignalWithRetries(identity, send, 20, 25, instant)).toBe(true);
    expect(send).toHaveBeenCalledTimes(1);
  });

  it("reads fresh identities until the kernel accepts the signal", async () => {
    let failures = 2;
    const identity = vi.fn(() => ({ unique: 1n }));
    const send = vi.fn(() => {
      if (failures > 0) {
        failures -= 1;
        return false;
      }
      return true;
    });
    const pause = vi.fn(() => Promise.resolve());
    expect(await probeSignalWithRetries(identity, send, 20, 25, pause)).toBe(true);
    expect(identity).toHaveBeenCalledTimes(3);
    expect(send).toHaveBeenCalledTimes(3);
    expect(pause).toHaveBeenCalledTimes(2);
    expect(pause).toHaveBeenCalledWith(25);
  });

  it("stops when the probe target's identity disappears", async () => {
    const send = vi.fn(() => false);
    let alive = true;
    const pause = vi.fn(async () => {
      alive = false;
    });
    expect(
      await probeSignalWithRetries(() => (alive ? { unique: 1n } : undefined), send, 20, 25, pause),
    ).toBe(false);
    expect(send).toHaveBeenCalledTimes(1);
  });

  it("exhausts its budget and reports false when the kernel never accepts", async () => {
    const identity = vi.fn(() => ({ unique: 1n }));
    const send = vi.fn(() => false);
    const pause = vi.fn(() => Promise.resolve());
    expect(await probeSignalWithRetries(identity, send, 20, 25, pause)).toBe(false);
    expect(identity).toHaveBeenCalledTimes(20);
    expect(send).toHaveBeenCalledTimes(20);
  });

  it("interpolates the retry loop into a syntactically valid owner script", () => {
    expect(() => new Function(MACOS_HOST_OWNER)).not.toThrow();
  });
});

describe("macOS native host-owner resolution and probe hardening", () => {
  it("matches the probe success token emitted by the native C helper", () => {
    const source = readFileSync(
      path.resolve(
        path.dirname(fileURLToPath(import.meta.url)),
        "../../../../apps/desktop/native/host-owner/main.c",
      ),
      "utf8",
    );
    expect(source).toContain(`#define PROBE_OK_TOKEN "${MACOS_HOST_PROBE_OK}\\n"`);
  });

  it.skipIf(process.platform === "win32")(
    "resolves packaged resources and explicit overrides for rakazo-host-owner",
    () => {
      const resources = tempDir("host-owner-res-");
      const nested = fakeExecutable(
        path.join(resources, "host-owner", "rakazo-host-owner"),
        "#!/bin/sh\nexit 0\n",
      );
      expect(resolveMacosHostOwnerPath({ resourcesPath: resources, env: {} })).toBe(nested);

      const flatResources = tempDir("host-owner-flat-");
      const flat = fakeExecutable(
        path.join(flatResources, "rakazo-host-owner"),
        "#!/bin/sh\nexit 0\n",
      );
      expect(resolveMacosHostOwnerPath({ resourcesPath: flatResources, env: {} })).toBe(flat);

      expect(
        resolveMacosHostOwnerPath({
          resourcesPath: resources,
          env: { RAKAZO_HOST_OWNER_PATH: flat },
        }),
      ).toBe(flat);
      expect(
        resolveMacosHostOwnerPath({ helperPath: "", resourcesPath: resources }),
      ).toBeUndefined();
      expect(
        resolveMacosHostOwnerPath({
          helperPath: path.join(resources, "missing"),
          resourcesPath: resources,
        }),
      ).toBeUndefined();
    },
  );

  it.skipIf(process.platform !== "darwin")(
    "rejects a zero-exit probe without the explicit stdout receipt token",
    async () => {
      const dir = tempDir("host-owner-fake-");
      const silentZero = fakeExecutable(path.join(dir, "silent-zero"), "#!/bin/sh\nexit 0\n");
      const wrongToken = fakeExecutable(
        path.join(dir, "wrong-token"),
        "#!/bin/sh\nprintf 'unexpected\\n'\nexit 0\n",
      );
      expect(await probeMacosHostOwnership({ helperPath: silentZero })).toEqual({
        success: false,
        diagnostic: 'host_owner_failure {"code":"host_owner_probe_token_missing"}',
      });
      expect(await probeMacosHostOwnership({ helperPath: wrongToken })).toEqual({
        success: false,
        diagnostic: 'host_owner_failure {"code":"host_owner_probe_token_missing"}',
      });
    },
  );

  it.skipIf(process.platform !== "darwin")(
    "fails closed in Electron when the native host-owner helper is missing",
    async () => {
      expect(await probeMacosHostOwnership({ helperPath: "", electron: true })).toEqual({
        success: false,
        diagnostic: 'host_owner_failure {"code":"host_owner_binary_missing"}',
      });
      await expect(
        spawnMacosHostCommand(["/bin/true"], tmpdir(), {}, undefined, {
          helperPath: "",
          electron: true,
        }),
      ).rejects.toThrow("host_owner_binary_missing");
    },
  );

  it.skipIf(process.platform !== "darwin")(
    "keeps the plain-Node fallback working outside Electron when no helper is built",
    async () => {
      const probe = await probeMacosHostOwnership({ helperPath: "", electron: false });
      expect(probe.success, probe.diagnostic).toBe(true);
    },
  );
});
