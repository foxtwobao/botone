import { describe, expect, it } from "vitest";
import {
  desktopDeviceOrigin,
  desktopPlainHttpHostSuffixes,
  devPlainHttpHostSuffixes,
  isDesktopPlainHttpHost,
  isDevPlainHttpHost,
} from "./network-host.js";

describe("development plain-HTTP hosts", () => {
  const development = {
    NODE_ENV: "development",
    RAKAZO_DEV_PLAIN_HTTP_HOSTS: ".example-tunnel.net, .lab.example",
  };

  it("lists only dot-prefixed suffixes, and only in development", () => {
    expect(devPlainHttpHostSuffixes(development)).toEqual([".example-tunnel.net", ".lab.example"]);
    expect(
      devPlainHttpHostSuffixes({
        ...development,
        RAKAZO_DEV_PLAIN_HTTP_HOSTS: "example-tunnel.net,.ok.example,",
      }),
    ).toEqual([".ok.example"]);
    expect(devPlainHttpHostSuffixes({ ...development, NODE_ENV: "production" })).toEqual([]);
    expect(devPlainHttpHostSuffixes({ NODE_ENV: "development" })).toEqual([]);
  });

  it("matches loopback always and a listed suffix by host ending", () => {
    expect(isDevPlainHttpHost("127.0.0.1", development)).toBe(true);
    expect(isDevPlainHttpHost("localhost", development)).toBe(true);
    expect(isDevPlainHttpHost("App.Example-Tunnel.net", development)).toBe(true);
    expect(isDevPlainHttpHost("app.other-tunnel.net", development)).toBe(false);
    expect(isDevPlainHttpHost("notexample-tunnel.net", development)).toBe(false);
    expect(isDevPlainHttpHost("app.example-tunnel.net", { NODE_ENV: "production" })).toBe(false);
  });
});

describe("desktop plain-HTTP hosts", () => {
  const desktop = { RAKAZO_DESKTOP_PLAIN_HTTP_HOSTS: ".example-tunnel.net, .lab.example" };

  it("parses comma-separated, trimmed, lowercase, dot-prefixed entries", () => {
    expect(desktopPlainHttpHostSuffixes(desktop)).toEqual([".example-tunnel.net", ".lab.example"]);
    expect(
      desktopPlainHttpHostSuffixes({
        RAKAZO_DESKTOP_PLAIN_HTTP_HOSTS: "  .Example-Tunnel.NET ,x.example,,.ok.example",
      }),
    ).toEqual([".example-tunnel.net", ".ok.example"]);
    expect(desktopPlainHttpHostSuffixes({})).toEqual([]);
    expect(desktopPlainHttpHostSuffixes({ RAKAZO_DESKTOP_PLAIN_HTTP_HOSTS: "x.example" })).toEqual(
      [],
    );
  });

  it("drops a lone-dot entry so it whitelists nothing", () => {
    const loneDot = { RAKAZO_DESKTOP_PLAIN_HTTP_HOSTS: "." };
    expect(desktopPlainHttpHostSuffixes(loneDot)).toEqual([]);
    expect(
      desktopPlainHttpHostSuffixes({ RAKAZO_DESKTOP_PLAIN_HTTP_HOSTS: ".ok.example,." }),
    ).toEqual([".ok.example"]);
    // A lone dot would otherwise match any host typed with a trailing dot.
    expect(isDesktopPlainHttpHost("any.host.", loneDot)).toBe(false);
  });

  it("matches a listed suffix by host ending regardless of case", () => {
    expect(isDesktopPlainHttpHost("app.example-tunnel.net", desktop)).toBe(true);
    expect(isDesktopPlainHttpHost("App.Example-Tunnel.NET", desktop)).toBe(true);
    expect(isDesktopPlainHttpHost("app.other-tunnel.net", desktop)).toBe(false);
    expect(isDesktopPlainHttpHost("notexample-tunnel.net", desktop)).toBe(false);
  });

  it("stays in force when NODE_ENV is production, unlike the development list", () => {
    expect(
      isDesktopPlainHttpHost("app.example-tunnel.net", {
        ...desktop,
        NODE_ENV: "production",
      }),
    ).toBe(true);
  });

  it("lets desktopDeviceOrigin pass secure and listed hosts through and fail everything else", () => {
    const env = { RAKAZO_DESKTOP_PLAIN_HTTP_HOSTS: ".example-tunnel.net" };
    expect(desktopDeviceOrigin("https://app.example.com", env)).toBe("https://app.example.com");
    expect(desktopDeviceOrigin("http://127.0.0.1:3100", env)).toBe("http://127.0.0.1:3100");
    expect(desktopDeviceOrigin("http://app.example-tunnel.net:3100", env)).toBe(
      "http://app.example-tunnel.net:3100",
    );
    expect(desktopDeviceOrigin("http://app.example-tunnel.net:3100", {})).toBeNull();
    expect(desktopDeviceOrigin("http://192.168.1.20:3100", env)).toBeNull();
    expect(desktopDeviceOrigin(undefined, env)).toBeNull();
  });
});
