import { afterEach, expect, it, vi } from "vitest";
import { createAuth } from "./index.js";

const baseURL = "https://auth.example.test";
const webOrigin = "https://web.example.test";
const apiUrl = "https://api.example.test:3100";
const tunnel = "http://tunnel.example.test";

afterEach(() => vi.unstubAllEnvs());

it.each([
  ["development", [tunnel], tunnel, tunnel],
  ["development", [tunnel], apiUrl, apiUrl],
  ["development", [tunnel], webOrigin, webOrigin],
  ["development", [tunnel], "https://other.example.test", baseURL],
  ["development", [], apiUrl, baseURL],
  ["production", [tunnel], tunnel, baseURL],
] as const)(
  "routes auth callbacks in %s with extra origins %j via %s to %s",
  async (mode, extra, forwarded, expected) => {
    vi.stubEnv("NODE_ENV", mode);
    vi.stubEnv("AUTH_RATE_LIMIT_ENABLED", "false");
    const proxy = new URL(forwarded);
    const auth = createAuth({} as never, {
      secret: "offline-auth-secret-at-least-32-characters",
      baseURL,
      webOrigin,
      apiUrl,
      extraOrigins: [...extra],
      signupsEnabled: undefined,
      signupAllowlist: undefined,
    });
    // A callback without state redirects locally and never contacts the provider.
    const response = await auth.handler(
      new Request(`${baseURL}/api/auth/callback/oidc`, {
        headers: {
          "x-forwarded-host": proxy.host,
          "x-forwarded-proto": proxy.protocol.slice(0, -1),
        },
      }),
    );
    expect(response.status).toBe(302);
    expect(new URL(response.headers.get("location")!).origin).toBe(expected);
  },
);
