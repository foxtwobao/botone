import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { appContract } from "@rakazo/contracts";
import { deferred } from "@rakazo/core/test-async";
import { afterAll, describe, expect, it } from "vitest";
import type * as appConnectPort from "../entry/src/main/ets/features/integrations/oauth/app-connect-rules.ets";
import type * as connectionPort from "../entry/src/main/ets/features/integrations/oauth/connection-oauth.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const featureRoot = path.join(appRoot, "entry/src/main/ets/features/integrations");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-connection-oauth-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));
writeFileSync(
  path.join(outDir, "decode-integrations.ts"),
  readFileSync(path.join(appRoot, "entry/src/main/ets/contract/decode-integrations.ets"), "utf8")
    .replace(
      "import { asRecord } from './decode';",
      "const asRecord = (value) => value !== null && value !== undefined && typeof value === 'object' && !Array.isArray(value) ? value : null;",
    )
    .replace(
      "import { decodeApprovalRules } from './decode-approvals';",
      "const decodeApprovalRules = (value) => Array.isArray(value) ? value : null;",
    ),
);
writeFileSync(
  path.join(outDir, "connection-oauth.ts"),
  readFileSync(path.join(featureRoot, "oauth/connection-oauth.ets"), "utf8").replace(
    "../../../contract/decode-integrations",
    "./decode-integrations.ts",
  ),
);
writeFileSync(
  path.join(outDir, "catalog-rules.ts"),
  readFileSync(path.join(featureRoot, "catalog/catalog-rules.ets"), "utf8"),
);
writeFileSync(
  path.join(outDir, "app-connect-rules.ts"),
  readFileSync(path.join(featureRoot, "oauth/app-connect-rules.ets"), "utf8").replace(
    "../catalog/catalog-rules",
    "./catalog-rules.ts",
  ),
);
const connection = (await import(
  pathToFileURL(path.join(outDir, "connection-oauth.ts")).href
)) as typeof connectionPort;
const appConnect = (await import(
  pathToFileURL(path.join(outDir, "app-connect-rules.ts")).href
)) as typeof appConnectPort;

const authorizationUrl =
  "https://provider.example.com/authorize?redirect_uri=https%3A%2F%2Fapp.example.com%2Fintegrations%2Fcallback";
const callback = "https://app.example.com/integrations/callback";
const connectedRow = {
  id: "connection-1",
  connectorId: "connector-managed",
  provider: "gmail",
  displayName: "Gmail",
  status: "connected",
  capabilities: [],
  createdAt: "2026-12-27T00:00:00.000Z",
};

describe("Harmony managed connection OAuth", () => {
  it("accepts only exact deployment callback URLs and parses provider errors", () => {
    const callbacks = connection.connectionOAuthCallbacks(
      authorizationUrl,
      "https://api.example.com",
    );
    expect(callbacks).toEqual(["https://api.example.com/integrations/callback", callback]);
    expect(
      connection.connectionOAuthCallbackMatches(`${callback}?code=fake&state=fake`, callbacks),
    ).toBe(true);
    expect(
      connection.connectionOAuthCallbackMatches(
        "https://evil.example.com/integrations/callback?code=fake",
        callbacks,
      ),
    ).toBe(false);
    expect(
      connection.connectionOAuthCallbackMatches(
        "https://app.example.com/integrations/callback/other",
        callbacks,
      ),
    ).toBe(false);
    expect(
      connection.connectionOAuthCallbacks("https://provider.example.com", "http://10.0.2.2:8787"),
    ).toEqual(["http://10.0.2.2:8787/integrations/callback"]);
    expect(
      connection.connectionOAuthCallbacks(
        "https://provider.example.com",
        "http://evil.example.com",
      ),
    ).toEqual([]);
    expect(connection.connectionOAuthCallbackError(`${callback}?error=access_denied`)).toBe(
      "access_denied",
    );
  });

  it("closes a verified callback and publishes only the server-connected row", async () => {
    let completes = 0;
    const controller = new connection.ConnectionOAuthController(async (procedure, input) => {
      if (procedure === "connections/begin") {
        expect(appContract.connections.begin["~orpc"].inputSchema.safeParse(input).success).toBe(
          true,
        );
        return { connectionId: "connection-1", authorizationUrl };
      }
      expect(procedure).toBe("connections/complete");
      expect(appContract.connections.complete["~orpc"].inputSchema.safeParse(input).success).toBe(
        true,
      );
      completes += 1;
      return completes === 1 ? { ...connectedRow, status: "pending" } : connectedRow;
    });
    expect(
      await controller.begin(
        "connections/begin",
        {
          connectorId: "connector-managed",
          provider: "gmail",
          displayName: "Gmail",
        },
        "https://app.example.com",
      ),
    ).toBe(true);
    expect(controller.callback(`${callback}?code=fake&state=server-owned`)).toBe(true);
    expect(await controller.settled()).toBe(true);
    expect(controller.snapshot().status).toBe("connected");
    expect(controller.snapshot().row?.status).toBe("connected");
    expect(completes).toBe(2);
  });

  it("cancels a denied callback and its outstanding timer without another completion", async () => {
    let completes = 0;
    const controller = new connection.ConnectionOAuthController(async (procedure) => {
      if (procedure === "connections/begin")
        return { connectionId: "connection-1", authorizationUrl };
      completes += 1;
      return { ...connectedRow, status: "pending" };
    });
    await controller.begin(
      "connections/begin",
      { provider: "gmail", displayName: "Gmail" },
      "https://app.example.com",
    );
    expect(controller.callback(`${callback}?error=access_denied`)).toBe(true);
    expect(await controller.settled()).toBe(false);
    expect(controller.snapshot().error).toBe(connection.CONNECTION_OAUTH_DENIED);
    expect(completes).toBe(1);
  });

  it("isolates a late begin response and a late callback from a cancelled generation", async () => {
    const started = deferred<Record<string, object>>();
    let completes = 0;
    const controller = new connection.ConnectionOAuthController(async (procedure) => {
      if (procedure === "connections/begin") return started.promise;
      completes += 1;
      return connectedRow;
    });
    const beginning = controller.begin(
      "connections/begin",
      { provider: "gmail", displayName: "Gmail" },
      "https://app.example.com",
    );
    controller.cancel();
    started.resolve({ connectionId: "connection-1", authorizationUrl });
    expect(await beginning).toBe(false);
    expect(controller.snapshot().open).toBe(false);
    expect(controller.callback(`${callback}?code=late`)).toBe(false);
    expect(completes).toBe(0);
  });

  it("does not let a late completion overwrite a newer cancelled attempt", async () => {
    const completing = deferred<Record<string, object>>();
    const controller = new connection.ConnectionOAuthController(async (procedure) => {
      if (procedure === "connections/begin")
        return { connectionId: "connection-1", authorizationUrl };
      return completing.promise;
    });
    await controller.begin(
      "connections/begin",
      { provider: "gmail", displayName: "Gmail" },
      "https://app.example.com",
    );
    const settled = controller.settled();
    controller.cancel();
    completing.resolve(connectedRow);
    expect(await settled).toBe(false);
    expect(controller.snapshot().status).toBe("idle");
    expect(controller.snapshot().row).toBeNull();
  });
});

describe("Harmony app device flow", () => {
  it("polls within the provider interval and completes with schema-valid requests", async () => {
    let polls = 0;
    const controller = new appConnect.DeviceFlowController(
      async (procedure, input) => {
        if (procedure === "capabilities/deviceFlow/begin") {
          expect(
            appContract.capabilities.deviceFlow.begin["~orpc"].inputSchema.safeParse(input).success,
          ).toBe(true);
          return {
            sessionToken: "device-1",
            userCode: "FAKE-CODE",
            verificationUri: "https://example.com/device",
            expiresIn: 60,
            interval: 1,
          };
        }
        expect(
          appContract.capabilities.deviceFlow.poll["~orpc"].inputSchema.safeParse(input).success,
        ).toBe(true);
        polls += 1;
        return polls === 1
          ? { status: "pending" }
          : { status: "connected", install: { id: "install-1" } };
      },
      async () => true,
    );
    expect(await controller.begin("fixture-device")).toBe(true);
    expect(await controller.settled()).toBe(true);
    expect(controller.snapshot().connected).toBe(true);
    expect(polls).toBe(2);
  });

  it("surfaces denial and ignores a connected response arriving after cancellation", async () => {
    const denied = new appConnect.DeviceFlowController(
      async (procedure) =>
        procedure === "capabilities/deviceFlow/begin"
          ? {
              sessionToken: "device-1",
              userCode: "FAKE-CODE",
              verificationUri: "https://example.com/device",
              expiresIn: 60,
              interval: 1,
            }
          : { status: "denied" },
      async () => true,
    );
    await denied.begin("fixture-device");
    expect(await denied.settled()).toBe(false);
    expect(denied.snapshot().error).toBe("denied");

    const polling = deferred<Record<string, object>>();
    const cancelled = new appConnect.DeviceFlowController(
      async (procedure) =>
        procedure === "capabilities/deviceFlow/begin"
          ? {
              sessionToken: "device-1",
              userCode: "FAKE-CODE",
              verificationUri: "https://example.com/device",
              expiresIn: 60,
              interval: 1,
            }
          : polling.promise,
      async () => true,
    );
    await cancelled.begin("fixture-device");
    const settled = cancelled.settled();
    cancelled.cancel();
    polling.resolve({ status: "connected" });
    expect(await settled).toBe(false);
    expect(cancelled.snapshot().connected).toBe(false);
  });
});
