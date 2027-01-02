import { Hono } from "hono";
import { afterEach, expect, it, vi } from "vitest";
import { loadForkEnv } from "./fork-features.js";
import { createModelAccountFeature } from "./model-account-setup.js";

afterEach(() => vi.unstubAllEnvs());

const env = { authUrl: "https://api.example.test", encryptionKey: "fake-signing-key" };
const connection = JSON.stringify({
  provider: "reseller",
  origin: "https://accounts.example.test",
  credential: "fake-app-key",
  baseUrl: "https://models.example.test/v1",
});
it("reads the account model's settings from the environment the API starts with", () => {
  vi.stubEnv("DATABASE_URL", "postgres://rakazo:rakazo@127.0.0.1:5433/rakazo");
  vi.stubEnv("MODEL_ACCOUNT_CONNECTION", connection);
  vi.stubEnv("PI_DEFAULT_MODEL", " account-default ");
  const loaded = loadForkEnv();
  expect(loaded.modelAccountConnection).toBe(connection);
  expect(loaded.modelAccountDefaultModel).toBe("account-default");
  vi.stubEnv("MODEL_ACCOUNT_CONNECTION", " ");
  vi.stubEnv("PI_DEFAULT_MODEL", undefined);
  const blank = loadForkEnv();
  expect(blank.modelAccountConnection).toBeUndefined();
  expect(blank.modelAccountDefaultModel).toBeUndefined();
});

it("exposes the merged account configuration to the account routes", async () => {
  const accountEnv = {
    ...env,
    webOrigin: "https://app.example.test",
    agentRuntime: "scripted" as const,
    stripeSecretKey: undefined,
    stripeWebhookSecret: undefined,
    oidc: {
      issuer: "https://identity.example.test",
      clientId: "fixture",
      clientSecret: "fake-secret",
      name: "SSO",
      scopes: [],
      allowSignupBypass: false,
    },
  };
  for (const modelAccountConnection of [undefined, " ", connection]) {
    const merged = { ...accountEnv, modelAccountConnection };
    const app = new Hono();
    createModelAccountFeature(merged).mount(app, {
      prisma: {} as never,
      auth: {} as never,
      secrets: {} as never,
    });
    const response = await app.request("/api/model-account/config");
    expect(await response.json()).toMatchObject({ enabled: modelAccountConnection === connection });
  }
});
