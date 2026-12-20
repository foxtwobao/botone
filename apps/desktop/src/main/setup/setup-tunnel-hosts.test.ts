import { afterEach, describe, expect, it, vi } from "vitest";
import {
  normalizeServerUrl,
  parseSetupInput,
  parseStoredSetup,
  resolveStartupTarget,
  serializeSetup,
} from "./setup-config.js";

describe("desktop plain-HTTP tunnel hosts", () => {
  const tunnel = "http://app.example-tunnel.net:8080";
  const savedTunnel = { mode: "existing", serverUrl: tunnel } as const;

  afterEach(() => vi.unstubAllEnvs());

  it("accepts a listed explicit-HTTP host and round-trips through the stored setup", () => {
    vi.stubEnv("RAKAZO_DESKTOP_PLAIN_HTTP_HOSTS", ".example-tunnel.net");
    expect(normalizeServerUrl("http://app.example-tunnel.net:8080")).toBe(tunnel);
    expect(parseSetupInput(savedTunnel)).toEqual(savedTunnel);
    expect(parseStoredSetup(serializeSetup(savedTunnel))).toEqual(savedTunnel);
    expect(normalizeServerUrl("http://x.example-tunnel.net.evil.com")).toBeNull();
  });

  it("keeps the explicit port on a listed host", () => {
    vi.stubEnv("RAKAZO_DESKTOP_PLAIN_HTTP_HOSTS", ".example-tunnel.net");
    expect(normalizeServerUrl(tunnel)).toBe(tunnel);
  });

  it("still rejects unlisted and bare-host addresses without the list", () => {
    vi.stubEnv("RAKAZO_DESKTOP_PLAIN_HTTP_HOSTS", "");
    expect(normalizeServerUrl(tunnel)).toBeNull();
    expect(normalizeServerUrl("http://notexample-tunnel.net")).toBeNull();
    expect(normalizeServerUrl("example-tunnel.net")).toBe("https://example-tunnel.net");
    vi.stubEnv("RAKAZO_DESKTOP_PLAIN_HTTP_HOSTS", ".example-tunnel.net");
    expect(normalizeServerUrl("http://notexample-tunnel.net")).toBeNull();
    expect(normalizeServerUrl("example-tunnel.net")).toBe("https://example-tunnel.net");
  });

  it("rejects the address when the list is empty, as before", () => {
    vi.stubEnv("RAKAZO_DESKTOP_PLAIN_HTTP_HOSTS", "");
    expect(normalizeServerUrl(tunnel)).toBeNull();
  });

  it("resolves a saved listed host to the app and an unlisted one to setup", () => {
    vi.stubEnv("RAKAZO_DESKTOP_PLAIN_HTTP_HOSTS", ".example-tunnel.net");
    expect(resolveStartupTarget({ saved: savedTunnel })).toEqual({
      kind: "app",
      url: tunnel,
      source: "saved",
    });
    vi.stubEnv("RAKAZO_DESKTOP_PLAIN_HTTP_HOSTS", "");
    expect(resolveStartupTarget({ saved: savedTunnel })).toEqual({ kind: "setup" });
  });

  it("refuses non-empty custom headers for a listed plain-HTTP host", () => {
    vi.stubEnv("RAKAZO_DESKTOP_PLAIN_HTTP_HOSTS", ".example-tunnel.net");
    const headers = { "CF-Access-Client-Id": "id.access", "CF-Access-Client-Secret": "secret" };
    expect(parseSetupInput({ ...savedTunnel, headers })).toBeNull();
    expect(parseSetupInput({ ...savedTunnel, headers: {} })).toEqual(savedTunnel);
    expect(parseSetupInput({ ...savedTunnel, headers: "x: y" })).toBeNull();
  });
});
