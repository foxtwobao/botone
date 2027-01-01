import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { appContract } from "@rakazo/contracts/app-contract";
import { deferred, flush } from "@rakazo/core/test-async";
import { afterAll, describe, expect, it, vi } from "vitest";
import type * as appConnectPort from "../entry/src/main/ets/features/integrations/oauth/app-connect-rules.ets";
import type * as connectionPort from "../entry/src/main/ets/features/integrations/oauth/connection-oauth.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const featureRoot = path.join(appRoot, "entry/src/main/ets/features/integrations");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-connection-oauth-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));
writeFileSync(
  path.join(outDir, "decode-plugins.ts"),
  readFileSync(
    path.join(appRoot, "entry/src/main/ets/contract/decode-plugins.ets"),
    "utf8",
  ).replace(
    "import { asRecord } from './decode';",
    "const asRecord = (value) => value !== null && value !== undefined && typeof value === 'object' && !Array.isArray(value) ? value : null;",
  ),
);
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
const connectedRow = {
  id: "connection-1",
  connectorId: "connector-managed",
  provider: "gmail",
  displayName: "Gmail",
  status: "connected",
  capabilities: [],
  createdAt: "2026-12-27T00:00:00.000Z",
};
const beginInput = {
  connectorId: "connector-managed",
  provider: "gmail",
  displayName: "Gmail",
};
const open = async () => true;

describe("Harmony managed connection OAuth", () => {
  it("opens the system browser and publishes only a server-connected row", async () => {
    let completes = 0;
    let opened = "";
    const controller = new connection.ConnectionOAuthController(
      async (procedure, input) => {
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
      },
      async (url) => {
        opened = url;
        return true;
      },
      null,
      async () => true,
    );
    expect(await controller.begin("connections/begin", beginInput)).toBe(true);
    expect(opened).toBe(authorizationUrl);
    expect(await controller.settled()).toBe(true);
    expect(controller.snapshot().status).toBe("connected");
    expect(controller.snapshot().row?.status).toBe("connected");
    expect(completes).toBe(2);
  });

  it("reports a browser open failure without starting completion polling", async () => {
    let completes = 0;
    const controller = new connection.ConnectionOAuthController(
      async (procedure) => {
        if (procedure === "connections/begin")
          return { connectionId: "connection-1", authorizationUrl };
        completes += 1;
        return connectedRow;
      },
      async () => false,
    );
    expect(await controller.begin("connections/begin", beginInput)).toBe(false);
    expect(controller.snapshot().error).toBe(connection.CONNECTION_OAUTH_OPEN_FAILED);
    expect(controller.snapshot().status).toBe("idle");
    expect(completes).toBe(0);
  });

  it("keeps the catalog timeout pending after 45 completion reads", async () => {
    let completes = 0;
    const controller = new connection.ConnectionOAuthController(
      async (procedure) => {
        if (procedure === "connections/begin")
          return { connectionId: "connection-1", authorizationUrl };
        completes += 1;
        return { ...connectedRow, status: "pending" };
      },
      open,
      null,
      async () => true,
    );
    await controller.begin("connections/begin", beginInput);
    expect(await controller.settled()).toBe(false);
    expect(controller.snapshot().status).toBe(connection.CONNECTION_OAUTH_PENDING);
    expect(controller.snapshot().slow).toBe(false);
    expect(completes).toBe(45);
  });

  it("connects a prompt during its initial 60-read window", async () => {
    const controller = new connection.ConnectionOAuthController(
      async (procedure) => {
        if (procedure === "connections/begin")
          return { connectionId: "connection-1", authorizationUrl };
        return connectedRow;
      },
      open,
      null,
      async () => true,
    );
    await controller.begin("connections/begin", beginInput, true);
    expect(await controller.settled()).toBe(true);
    expect(controller.snapshot().slow).toBe(false);
  });

  it("keeps a slow prompt alive and completes on a later foreground read", async () => {
    const slow = deferred<void>();
    const registered = deferred<void>();
    const initialReturn = deferred<void>();
    let back = () => {};
    let ready = false;
    let returnReads = 0;
    let subscriptions = 0;
    let controller: connectionPort.ConnectionOAuthController;
    controller = new connection.ConnectionOAuthController(
      async (procedure) => {
        if (procedure === "connections/begin")
          return { connectionId: "connection-1", authorizationUrl };
        if (controller.snapshot().slow) {
          returnReads += 1;
          if (returnReads === 3) initialReturn.resolve();
        }
        return ready ? connectedRow : { ...connectedRow, status: "pending" };
      },
      open,
      (read) => {
        back = read;
        registered.resolve();
        return () => {
          subscriptions += 1;
        };
      },
      async () => true,
    );
    controller.subscribe(() => {
      if (controller.snapshot().slow) slow.resolve();
    });
    await controller.begin("connections/begin", beginInput, true);
    await slow.promise;
    await registered.promise;
    await initialReturn.promise;
    await Promise.resolve();
    await Promise.resolve();
    ready = true;
    back();
    expect(await controller.settled()).toBe(true);
    expect(controller.snapshot().status).toBe("connected");
    expect(returnReads).toBeGreaterThan(3);
    expect(subscriptions).toBe(1);
  });

  it.each(["connect", "cancel"])(
    "settles overlapping poll and foreground waits on %s",
    async (action) => {
      vi.useFakeTimers();
      try {
        let ready = false;
        const controller = new connection.ConnectionOAuthController(async (procedure) => {
          if (procedure === "connections/begin")
            return { connectionId: connectedRow.id, authorizationUrl };
          return ready ? connectedRow : { ...connectedRow, status: "pending" };
        }, open);
        await controller.begin("connections/begin", beginInput, true);
        await vi.advanceTimersByTimeAsync(0);
        const polled = controller.settled();
        // Normally sequential (packages/core/src/integrations/connection-catalog.ts:204-210).
        // Force an overlap to check per-wait cleanup like packages/core/src/primitives/async.ts:1-15.
        const foreground = controller as unknown as {
          generation: number;
          waitForReturn(generation: number, connectionId: string): Promise<boolean>;
        };
        const returned = foreground.waitForReturn(foreground.generation, connectedRow.id);
        await vi.advanceTimersByTimeAsync(0);
        expect(vi.getTimerCount()).toBe(2);

        if (action === "cancel") controller.cancel();
        else {
          ready = true;
          await vi.advanceTimersByTimeAsync(2_000);
        }
        expect(vi.getTimerCount()).toBe(0);
        expect(await Promise.all([polled, returned])).toEqual([ready, ready]);
      } finally {
        vi.useRealTimers();
      }
    },
  );

  it("settles a replaced poll without waiting for its injected delay", async () => {
    const wait = deferred<boolean>();
    const controller = new connection.ConnectionOAuthController(
      async (procedure) => {
        if (procedure === "connections/begin")
          return { connectionId: connectedRow.id, authorizationUrl };
        return { ...connectedRow, status: "pending" };
      },
      open,
      null,
      () => wait.promise,
    );
    await controller.begin("connections/begin", beginInput, true);
    await flush();
    const replaced = controller.settled();
    await controller.begin("connections/begin", beginInput, true);
    expect(await Promise.race([replaced, flush()])).toBe(false);
    controller.cancel();
    wait.resolve(true);
  });

  it("cancels a slow prompt, its foreground listener and all later reads", async () => {
    const registered = deferred<void>();
    const slow = deferred<void>();
    let back = () => {};
    let completes = 0;
    let subscriptions = 0;
    const controller = new connection.ConnectionOAuthController(
      async (procedure) => {
        if (procedure === "connections/begin")
          return { connectionId: "connection-1", authorizationUrl };
        completes += 1;
        return { ...connectedRow, status: "pending" };
      },
      open,
      (read) => {
        back = read;
        registered.resolve();
        return () => {
          subscriptions += 1;
        };
      },
      async () => true,
    );
    controller.subscribe(() => {
      if (controller.snapshot().slow) slow.resolve();
    });
    await controller.begin("connections/begin", beginInput, true);
    await slow.promise;
    await registered.promise;
    controller.cancel();
    expect(await controller.settled()).toBe(false);
    const afterCancel = completes;
    back();
    await Promise.resolve();
    expect(completes).toBe(afterCancel);
    expect(subscriptions).toBe(1);
    expect(controller.snapshot().status).toBe("idle");
  });

  it.each([
    ["timer", "cancel"],
    ["timer", "begin"],
    ["deferred", "cancel"],
    ["deferred", "begin"],
  ])(
    "does not retry the old connection after a foreground %s resolves before %s",
    async (source, action) => {
      vi.useFakeTimers();
      try {
        const wait = deferred<boolean>();
        let connectionId = "old";
        let oldReads = 0;
        const controller = new connection.ConnectionOAuthController(
          async (procedure, input) => {
            if (procedure === "connections/begin") return { connectionId, authorizationUrl };
            if (procedure === "connections/complete" && input.connectionId === "old") {
              oldReads += 1;
              return { ...connectedRow, id: "old", status: "pending" };
            }
            return connectedRow;
          },
          open,
          null,
          source === "timer" ? null : () => (oldReads <= 60 ? Promise.resolve(true) : wait.promise),
        );
        await controller.begin("connections/begin", beginInput, true);
        const previous = controller.settled();
        await vi.advanceTimersByTimeAsync(59 * 2_000);
        expect(controller.snapshot().slow).toBe(true);
        expect(oldReads).toBe(61);

        // Resolve the wait, then invalidate the attempt before the foreground loop resumes.
        if (source === "timer") vi.advanceTimersByTime(2_000);
        else wait.resolve(true);
        await Promise.resolve();
        if (action === "cancel") controller.cancel();
        else {
          connectionId = connectedRow.id;
          await controller.begin("connections/begin", beginInput, true);
        }
        await vi.advanceTimersByTimeAsync(0);
        expect(oldReads).toBe(61);
        expect(await previous).toBe(false);
      } finally {
        vi.useRealTimers();
      }
    },
  );

  it("isolates late begin and completion responses from a cancelled generation", async () => {
    const started = deferred<Record<string, object>>();
    let opened = 0;
    const beginningController = new connection.ConnectionOAuthController(
      async () => started.promise,
      async () => {
        opened += 1;
        return true;
      },
    );
    const beginning = beginningController.begin("connections/begin", beginInput);
    beginningController.cancel();
    started.resolve({ connectionId: "connection-1", authorizationUrl });
    expect(await beginning).toBe(false);
    expect(opened).toBe(0);

    const completing = deferred<Record<string, object>>();
    const controller = new connection.ConnectionOAuthController(async (procedure) => {
      if (procedure === "connections/begin")
        return { connectionId: "connection-1", authorizationUrl };
      return completing.promise;
    }, open);
    await controller.begin("connections/begin", beginInput);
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
