import { afterEach, describe, expect, it, vi } from "vitest";
import { ConnectionSetupError } from "@rakazo/contracts";
import {
  isAllowedPlainHttpTunnelHost,
  openAiCompatPlainHttpHostSuffixes,
} from "./plain-http-tunnel-hosts.js";
import { assertHttpsForKeyedOpenAiCompatibleUrl } from "./openai-compatible-url.js";

afterEach(() => {
  vi.unstubAllEnvs();
});

describe("openAiCompatPlainHttpHostSuffixes", () => {
  it("is empty without the env", () => {
    expect(openAiCompatPlainHttpHostSuffixes({})).toEqual([]);
  });

  it("keeps only dot-prefixed non-trivial suffixes, trimmed and lowercased", () => {
    expect(
      openAiCompatPlainHttpHostSuffixes({
        RAKAZO_OPENAI_COMPAT_PLAIN_HTTP_HOSTS: " .Example-Tunnel.net , bad , . , ..tld",
      }),
    ).toEqual([".example-tunnel.net", "..tld"]);
  });
});

describe("isAllowedPlainHttpTunnelHost", () => {
  it("matches hosts under a listed suffix case-insensitively", () => {
    expect(
      isAllowedPlainHttpTunnelHost("p55200.Example-Tunnel.net", {
        RAKAZO_OPENAI_COMPAT_PLAIN_HTTP_HOSTS: ".example-tunnel.net",
      }),
    ).toBe(true);
    expect(
      isAllowedPlainHttpTunnelHost("gateway.example-tunnel.net", {
        RAKAZO_OPENAI_COMPAT_PLAIN_HTTP_HOSTS: ".example-tunnel.net",
      }),
    ).toBe(true);
  });

  it("does not match hosts that merely end with the suffix text", () => {
    const env = { RAKAZO_OPENAI_COMPAT_PLAIN_HTTP_HOSTS: ".example-tunnel.net" };
    expect(isAllowedPlainHttpTunnelHost("evilexample-tunnel.net", env)).toBe(false);
    expect(isAllowedPlainHttpTunnelHost("example-tunnel.net.evil.test", env)).toBe(false);
  });

  it("matches nothing when unset", () => {
    expect(isAllowedPlainHttpTunnelHost("p55200.example-tunnel.net", {})).toBe(false);
  });
});

describe("assertHttpsForKeyedOpenAiCompatibleUrl with a tunnel allowlist", () => {
  it("allows a keyed plain-HTTP endpoint under a listed tunnel suffix", () => {
    vi.stubEnv("RAKAZO_OPENAI_COMPAT_PLAIN_HTTP_HOSTS", ".example-tunnel.net");
    expect(() =>
      assertHttpsForKeyedOpenAiCompatibleUrl(
        new URL("http://p55200.example-tunnel.net:55200/v1"),
        "sk-key",
      ),
    ).not.toThrow();
  });

  it("still refuses keyed plain-HTTP endpoints on unlisted public hosts", () => {
    vi.stubEnv("RAKAZO_OPENAI_COMPAT_PLAIN_HTTP_HOSTS", ".example-tunnel.net");
    expect(() =>
      assertHttpsForKeyedOpenAiCompatibleUrl(new URL("http://api.example.test:55200/v1"), "sk-key"),
    ).toThrow(ConnectionSetupError);
  });

  it("keeps refusing when no allowlist is configured", () => {
    expect(() =>
      assertHttpsForKeyedOpenAiCompatibleUrl(
        new URL("http://p55200.example-tunnel.net:55200/v1"),
        "sk-key",
      ),
    ).toThrow(/must use HTTPS/);
  });
});
