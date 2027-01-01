// Every B08b RPC crosses the fixture's real input/output schemas; paired devices use their real
// account HTTP route and userDeviceListSchema instead of joining the /rpc namespace.
import { createServer } from "node:http";
import type { AddressInfo } from "node:net";
import { userDeviceListSchema } from "@rakazo/contracts";
import { appContract } from "@rakazo/contracts/app-contract";
import { afterAll, beforeAll, beforeEach, describe, expect, it } from "vitest";
import type { z } from "zod";
import { seededBot } from "../scripts/bots/fixture.mjs";
import {
  configureComputer,
  configureComputerSettings,
  handleComputerHttp,
  handleComputerRpc,
  resetComputersFixture,
} from "../scripts/computers/fixture.mjs";
import { devices, rules, settings } from "./computer-port-loader";

interface ContractProcedure {
  "~orpc": { inputSchema?: z.ZodType; outputSchema?: z.ZodType };
}

function procedure(path: string): ContractProcedure {
  const value: unknown = path.split(".").reduce<unknown>((current, key) => {
    if (!current || typeof current !== "object") return undefined;
    return (current as Record<string, unknown>)[key];
  }, appContract);
  expect(value, `missing appContract.${path}`).toBeDefined();
  return value as ContractProcedure;
}

const procedures = [
  "computer.updates",
  "computer.dismissUpdate",
  "computer.reset",
  "computer.recover",
  "computer.update",
  "computer.status",
  "computer.keepAwake",
  "computer.homeVersions",
  "computer.restoreHomeVersion",
  "executions.list",
  "executions.get",
  "executions.configure",
  "cloudComputers.size.get",
  "cloudComputers.size.set",
  "bots.setComputer",
] as const;

const bots = [seededBot("bot-1", "Alpha")];
const server = createServer((req, res) => {
  let body = "";
  req.on("data", (chunk: Buffer) => {
    body += chunk.toString("utf8");
  });
  req.on("end", () => {
    if (handleComputerHttp(req, res, body)) return;
    if (handleComputerRpc(req, res, body, () => undefined)) return;
    res.writeHead(404).end();
  });
});
let base = "";

beforeAll(async () => {
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
});

beforeEach(() => {
  resetComputersFixture(bots);
});

afterAll(async () => {
  await new Promise<void>((resolve, reject) =>
    server.close((error) => (error ? reject(error) : resolve())),
  );
});

async function call(path: string, input: Record<string, unknown> = {}): Promise<unknown> {
  const contract = procedure(path)["~orpc"];
  if (contract.inputSchema) expect(contract.inputSchema.safeParse(input).success, path).toBe(true);
  else expect(input, `${path} declares no input`).toEqual({});
  const response = await fetch(`${base}/rpc/${path.replaceAll(".", "/")}`, {
    method: "POST",
    headers: { "content-type": "application/json", authorization: "Bearer fake-token" },
    body: JSON.stringify({ json: input }),
  });
  expect(response.status, path).toBe(200);
  const envelope = (await response.json()) as { json: unknown };
  return contract.outputSchema!.parse(envelope.json);
}

async function rejected(path: string, input: Record<string, unknown>): Promise<void> {
  const response = await fetch(`${base}/rpc/${path.replaceAll(".", "/")}`, {
    method: "POST",
    headers: { "content-type": "application/json", authorization: "Bearer fake-token" },
    body: JSON.stringify({ json: input }),
  });
  expect(response.status, path).toBe(400);
  expect(procedure(path)["~orpc"].inputSchema?.safeParse(input).success).toBe(false);
}

describe("Harmony B08b fixture contract", () => {
  it("proves every consumed procedure exists with the declared input/output boundary", () => {
    for (const path of procedures) {
      const contract = procedure(path)["~orpc"];
      expect(contract.outputSchema, path).toBeDefined();
      if (path === "computer.updates") expect(contract.inputSchema).toBeUndefined();
      else expect(contract.inputSchema, path).toBeDefined();
    }
  });

  it("validates the store's update action through the real procedure too", async () => {
    const update = settings.decodeComputerUpdate(
      (await call("computer.update", { botId: "bot-1" })) as object,
    );
    expect(update?.action).toBe("update");
    expect(settings.decodeComputerUpdates((await call("computer.updates")) as object)).toEqual([
      update,
    ]);
    await call("computer.dismissUpdate", { id: update!.id });
    expect(await call("computer.updates")).toEqual([]);
  });

  it("round-trips execution choices, explicit null, conflict and confirmed configuration", async () => {
    expect(await call("executions.get", { botId: "bot-1" })).toBeNull();
    const list = await call("executions.list", { botId: "bot-1" });
    expect(settings.decodeExecutionConnections(list as object)?.[0]?.profiles[0]?.label).toBe(
      "Fixture Agent",
    );
    configureComputerSettings({ executionConflict: true });
    const configuration = {
      connectionId: "connection-fixture",
      profileId: "fixture-agent",
      revision: 1,
      model: null,
    };
    const conflict = await fetch(`${base}/rpc/executions/configure`, {
      method: "POST",
      headers: { "content-type": "application/json", authorization: "Bearer fake-token" },
      body: JSON.stringify({ json: { botId: "bot-1", configuration, stopActiveRuns: false } }),
    });
    expect(conflict.status).toBe(409);
    expect(
      await call("executions.configure", { botId: "bot-1", configuration, stopActiveRuns: true }),
    ).toEqual({
      ok: true,
    });
    const saved = await call("executions.get", { botId: "bot-1" });
    expect(settings.decodeExecutionConfiguration(saved as object)).toEqual(configuration);
  });

  it("round-trips account size, home versions, recovery, dismiss and reset", async () => {
    const initial = await call("cloudComputers.size.get", { scope: "account" });
    expect(settings.decodeComputerSizeSetting(initial as object)?.savedSize).toBe("standard");
    await call("cloudComputers.size.set", { scope: "account", size: "large" });
    expect(
      settings.decodeComputerSizeSetting(
        (await call("cloudComputers.size.get", { scope: "account" })) as object,
      )?.size,
    ).toBe("large");
    configureComputerSettings({ cloud: null });
    expect(await call("cloudComputers.size.get", { scope: "account" })).toBeNull();

    const versions = await call("computer.homeVersions", { botId: "bot-1" });
    expect(settings.decodeHomeVersions(versions as object)).toHaveLength(2);
    expect(
      await call("computer.restoreHomeVersion", { botId: "bot-1", versionId: "home-version-1" }),
    ).toEqual({ ok: true });
    const recovery = settings.decodeComputerUpdate(
      (await call("computer.recover", { botId: "bot-1" })) as object,
    );
    expect(recovery?.action).toBe("recover");
    expect(settings.decodeComputerUpdates((await call("computer.updates")) as object)).toEqual([
      recovery,
    ]);
    await call("computer.dismissUpdate", { id: recovery!.id });
    expect(await call("computer.updates")).toEqual([]);
    configureComputer({ botId: "bot-1", state: "error", canUpdate: false });
    expect(
      rules.decodeComputerStatus((await call("computer.reset", { botId: "bot-1" })) as object)
        ?.state,
    ).toBe("stopped");
    expect((await call("computer.status", { botId: "bot-1" })) as { state: string }).toMatchObject({
      state: "stopped",
    });
  });

  it("rejects malformed RPC inputs at the real schema boundary", async () => {
    await rejected("cloudComputers.size.set", { scope: "account", size: null });
    await rejected("cloudComputers.size.set", { scope: "account", size: "giant" });
    await rejected("executions.configure", {
      botId: "bot-1",
      configuration: null,
      stopActiveRuns: "yes",
    });
    await rejected("computer.dismissUpdate", { id: "" });
    await rejected("computer.keepAwake", { botId: "bot-1", computerId: "computer-1", hours: 2 });
  });

  it("uses schema-validated GET /api/devices and real encoded DELETE routes including 404", async () => {
    const listed = await fetch(`${base}/api/devices`, {
      headers: { authorization: "Bearer fake-token" },
    });
    expect(listed.status).toBe(200);
    const body = userDeviceListSchema.parse(await listed.json());
    expect(devices.decodeUserDeviceList(body)).toEqual(body);
    expect(body.devices.map((device) => device.connected)).toEqual([true, false]);

    const encoded = await fetch(`${base}/api/devices/${encodeURIComponent("device-office")}`, {
      method: "DELETE",
      headers: { authorization: "Bearer fake-token" },
    });
    expect(encoded.status).toBe(200);
    configureComputerSettings({ removeStatus: 404 });
    const missing = await fetch(`${base}/api/devices/${encodeURIComponent("device-offline")}`, {
      method: "DELETE",
      headers: { authorization: "Bearer fake-token" },
    });
    expect(missing.status).toBe(404);
    const after = userDeviceListSchema.parse(
      await (
        await fetch(`${base}/api/devices`, { headers: { authorization: "Bearer fake-token" } })
      ).json(),
    );
    expect(after.devices).toEqual([]);
  });
});
