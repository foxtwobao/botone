import { describe, expect, it } from "vitest";
import {
  accountNavigationSchema,
  isModelAccountConnectLink,
  modelAccountConnectSchema,
} from "./model-account.js";

describe("isModelAccountConnectLink", () => {
  it("allows HTTPS and plain HTTP only for loopback or the current page host", () => {
    expect(isModelAccountConnectLink("https://accounts.example.test/connect")).toBe(true);
    for (const url of [
      "http://localhost:3000/connect",
      "http://127.0.0.1:3000/connect",
      "http://[::1]:3000/connect",
    ]) {
      expect(isModelAccountConnectLink(url)).toBe(true);
    }
    expect(
      isModelAccountConnectLink("http://dev.tunnel.example/connect", "DEV.TUNNEL.EXAMPLE"),
    ).toBe(true);
    expect(
      isModelAccountConnectLink("http://unrelated.example/connect", "dev.tunnel.example"),
    ).toBe(false);
    expect(isModelAccountConnectLink("http://dev.tunnel.example/connect")).toBe(false);
  });

  it("rejects embedded credentials and protocols other than HTTP(S)", () => {
    for (const url of [
      "https://user:pass@accounts.example.test/connect",
      "http://user@localhost:3000/connect",
      "javascript:alert(1)",
      "data:text/html,connect",
      "ftp://localhost/connect",
    ]) {
      expect(isModelAccountConnectLink(url, "localhost")).toBe(false);
    }
  });
});

describe("model account response links", () => {
  it("wires the connect rules into the response schema", () => {
    for (const url of ["https://accounts.example.test/connect", "http://127.0.0.1:3000/connect"]) {
      expect(modelAccountConnectSchema.safeParse({ connected: false, url }).success).toBe(true);
    }
    for (const url of ["http://unrelated.example/connect", "javascript:alert(1)"]) {
      expect(modelAccountConnectSchema.safeParse({ connected: false, url }).success).toBe(false);
    }
  });

  it("keeps navigation destinations HTTPS-only", () => {
    const defaults = {
      homeUrl: "https://home.example.test/",
      rechargeUrl: "https://home.example.test/wallet",
    };
    for (const field of ["homeUrl", "rechargeUrl"] as const) {
      expect(
        accountNavigationSchema.safeParse({
          cookieName: "one_nav",
          defaults: { ...defaults, [field]: "http://home.example.test/" },
        }).success,
      ).toBe(false);
    }
  });
});
