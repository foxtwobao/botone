import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import {
  MCP_OAUTH_CLIENT_GUIDE_URL as upstreamGuideUrl,
  mcpOAuthIssuerHint as upstreamHint,
} from "@rakazo/core";
import { afterAll, describe, expect, it } from "vitest";
import type * as issuerPort from "../entry/src/main/ets/features/approvals/mcp-oauth-issuers.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-mcp-issuer-port-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));

async function loadPort<T>(name: string): Promise<T> {
  const file = path.join(outDir, `${name}.ts`);
  mkdirSync(path.dirname(file), { recursive: true });
  writeFileSync(file, readFileSync(path.join(appRoot, `entry/src/main/ets/${name}.ets`), "utf8"));
  return (await import(pathToFileURL(file).href)) as T;
}

const port = await loadPort<typeof issuerPort>("features/approvals/mcp-oauth-issuers");

describe("Harmony MCP OAuth issuer hints match shared core", () => {
  it("resolves issuer hints and secret requirements across canonical and variant URLs", () => {
    const urls = [
      "https://accounts.google.com",
      "https://accounts.google.com/",
      "https://ACCOUNTS.GOOGLE.COM:443/o/oauth2/v2/auth",
      "https://accounts.google.com.evil.example",
      "https://www.facebook.com/ads",
      "https://www.facebook.com/ads/",
      "https://mcp.slack.com",
      "https://mcp.slack.com/",
      "https://mcp.hubspot.com",
      "https://app.asana.com",
      "https://unknown.example.com",
      "https://mcp.slack.com:8443",
      "http://mcp.slack.com",
      "not a url",
      "",
    ];
    for (const url of urls) {
      const expected = upstreamHint(url);
      const actual = port.mcpOAuthIssuerHint(url);
      expect(actual === null).toBe(expected === undefined);
      if (expected && actual) {
        expect(actual.name).toBe(expected.name);
        expect(actual.helpUrl).toBe(expected.helpUrl);
        expect(actual.requiresClientSecret).toBe(expected.requiresClientSecret);
      }
    }
    expect(port.MCP_OAUTH_CLIENT_GUIDE_URL).toBe(upstreamGuideUrl);
  });

  it("enforces secret only for confidential issuers unless the stored client ID is kept", () => {
    // Google, confidential issuer: first save without secret rejected, same stored ID allowed, new ID rejected.
    expect(
      port.mcpOAuthSecretRequirement("https://accounts.google.com", "", "cid", "").missingSecret,
    ).toBe(true);
    expect(
      port.mcpOAuthSecretRequirement("https://accounts.google.com", "cid", "cid", "").missingSecret,
    ).toBe(false);
    expect(
      port.mcpOAuthSecretRequirement("https://accounts.google.com", "cid", "cid2", "")
        .missingSecret,
    ).toBe(true);
    expect(
      port.mcpOAuthSecretRequirement("https://accounts.google.com", "cid", "cid2", "s3cret")
        .missingSecret,
    ).toBe(false);

    // Slack / Meta / unknown issuer checks.
    expect(
      port.mcpOAuthSecretRequirement("https://mcp.slack.com", "", "cid", "").requiresSecret,
    ).toBe(true);
    expect(port.mcpOAuthSecretRequirement("https://www.facebook.com/ads", "", "cid", "")).toEqual({
      requiresSecret: false,
      keepsStoredSecret: false,
      missingSecret: false,
    });
    expect(
      port.mcpOAuthSecretRequirement("https://custom.example.com", "", "cid", "").missingSecret,
    ).toBe(false);
  });
});
