import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { afterEach, describe, expect, it, vi } from "vitest";
import { inspectHostHarness } from "./host-adapter.js";
import * as hostProcess from "./host-process.js";
import * as hostProcessOwner from "./host-process-owner.js";

const real = hostProcessOwner.hostProcessOwnershipAvailable;
const probe = vi.fn();
const probing = () => probe as unknown as typeof execFile;
afterEach(() => {
  vi.restoreAllMocks();
  vi.clearAllMocks();
});

describe("host descendant ownership admission", () => {
  it("rejects platforms without an owner and keeps Windows on its existing Job path", async () => {
    const launch = vi.spyOn(hostProcess, "launchHostProcess");
    expect(await real("freebsd")).toBe(false);
    expect(await real("win32")).toBe(true);
    expect(probe).not.toHaveBeenCalled();
    expect(launch).not.toHaveBeenCalled();
  });

  it.each(["missing interpreter", "pidfd unavailable", "subreaper unavailable", "probe timeout"])(
    "rejects Linux admission on %s",
    async (diagnostic) => {
      probe.mockImplementation((_file, _args, _options, callback) =>
        callback(new Error(diagnostic)),
      );
      const launch = vi.spyOn(hostProcess, "launchHostProcess");
      vi.spyOn(hostProcessOwner, "hostProcessOwnershipAvailable").mockResolvedValue(false);
      expect(await real("linux", probing())).toBe(false);
      // inspectHostHarness() reads the real platform, and probes the host its own way off Linux.
      if (process.platform === "linux") {
        const adapter = await inspectHostHarness();
        expect(adapter.profile.status).toBe("unsupported");
        await expect(adapter.launch("/fixture/workspace", "this-device")).rejects.toThrow(
          "unavailable",
        );
      }
      expect(launch).not.toHaveBeenCalled();
    },
  );

  it.skipIf(process.platform !== "linux")(
    "probes the actual required pidfd operations before a command can launch",
    async () => {
      const exec = promisify(execFile);
      probe.mockImplementation((_file, _args, _options, callback) => callback(null));
      expect(await real("linux", probing())).toBe(true);
      const program = probe.mock.calls[0]![1][3] as string;
      await exec("/usr/bin/python3", ["-I", "-u", "-c", program, "probe"], {
        env: {},
        timeout: 3000,
      });
      for (const prefix of [
        "import os; del os.pidfd_open",
        "import signal; del signal.pidfd_send_signal",
        "import os; os.pidfd_open = lambda _: (_ for _ in ()).throw(PermissionError())",
      ]) {
        await expect(
          exec("/usr/bin/python3", ["-I", "-u", "-c", `${prefix}\n${program}`, "probe"], {
            env: {},
            timeout: 3000,
          }),
        ).rejects.toThrow();
      }
    },
  );
});
