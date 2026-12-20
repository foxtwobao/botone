import { describe, expect, it } from "vitest";
import { loadEnv, parseExtraAuthOrigins } from "./env.js";

const tunnel = { NODE_ENV: "development", RAKAZO_DEV_PLAIN_HTTP_HOSTS: ".example-tunnel.net" };

describe("OIDC environment", () => {
  it("accepts a plain-HTTP issuer on a development tunnel host", () => {
    const oidc = {
      DATABASE_URL: "postgres://test:test@127.0.0.1:5433/test",
      OIDC_CLIENT_ID: "fake-client",
      OIDC_CLIENT_SECRET: "fake-secret",
      OIDC_ISSUER: "http://identity.example-tunnel.net",
    };
    expect(() => loadEnv({ ...oidc, NODE_ENV: "test" })).toThrow(/HTTPS/);
    expect(loadEnv({ ...oidc, ...tunnel }).oidc?.issuer).toBe(oidc.OIDC_ISSUER);
    expect(() => loadEnv({ ...oidc, ...tunnel, NODE_ENV: "production" })).toThrow(/HTTPS/);
  });
});

describe("RAKAZO_EXTRA_AUTH_ORIGINS", () => {
  it("keeps http on a development tunnel host only in development", () => {
    const origin = "http://app.example-tunnel.net";
    expect(parseExtraAuthOrigins(origin, tunnel)).toEqual([origin]);
    expect(parseExtraAuthOrigins(origin, { ...tunnel, NODE_ENV: "production" })).toEqual([]);
    expect(parseExtraAuthOrigins("http://app.other-tunnel.net", tunnel)).toEqual([]);
  });
});
