import { describe, expect, it, vi } from "vitest";
import { MACOS_HOST_OWNER, probeSignalWithRetries } from "./host-process-macos.js";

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
