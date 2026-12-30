// Differential tests execute the real ArkTS ports beside the real contracts/core/i18n functions.
import { i18n } from "@lingui/core";
import {
  applySavedComputerSize,
  BotExecutionSchema,
  ComputerSizeSettingSchema,
  ComputerStatusSchema,
  ComputerUpdateSchema,
  computerRepairAction,
  computerRepairBlocked,
  computerSizeOptions,
  ExecutionConnectionSchema,
  pickComputerSize,
  userDeviceListSchema,
} from "@rakazo/contracts";
import {
  computerUpdateNeedsAttention,
  computerUpdateStages,
  executionModelChoices,
  executionProfileChoices,
  homeVersionChoices,
  listPairedDevicesWith,
  removeUserDeviceWith,
} from "@rakazo/core";
import {
  awakeChoices,
  computerRecoveryMessage,
  computerSizeLabel,
  computerUpdateLabels,
  computerUpdateTitle,
} from "@rakazo/i18n/computer-usage";
import { describe, expect, it } from "vitest";
import { copy, devices, rules, settings } from "./computer-port-loader";

i18n.load("en", {});
i18n.activate("en");

const update = ComputerUpdateSchema.parse({
  id: "update-1",
  botId: "bot-1",
  name: "Alpha",
  mode: "dedicated",
  action: "update",
  status: "running",
  stage: "saving",
});
const sizeSettings = [
  { savedSize: null, size: null, available: [], canManage: false },
  { savedSize: null, size: "standard", available: ["standard"], canManage: true },
  { savedSize: "standard", size: "standard", available: ["standard", "large"], canManage: true },
  { savedSize: "xlarge", size: "large", available: ["standard", "large"], canManage: true },
].map((value) => ComputerSizeSettingSchema.parse(value));

const computer = ComputerStatusSchema.parse({
  botId: "bot-1",
  mode: "team",
  kind: "fake",
  state: "error",
  controlHolder: "none",
  controlBotId: null,
  takeoverRequested: false,
  screenAvailable: false,
  screenWidth: 1280,
  screenHeight: 800,
  homeRevision: null,
  busyBotName: null,
  canUpdate: true,
  terminalAvailable: true,
});

describe("Harmony B08b pure ports", () => {
  it("matches update stages, attention and repair selection", () => {
    for (const action of ["update", "recover"] as const) {
      expect(settings.computerUpdateStages(action)).toEqual(computerUpdateStages(action));
    }
    for (const status of ["queued", "running", "interrupted", "completed", "failed"] as const) {
      const value = ComputerUpdateSchema.parse({ ...update, status });
      expect(settings.computerUpdateNeedsAttention(value)).toBe(
        computerUpdateNeedsAttention(value),
      );
    }
    for (const canUpdate of [false, true]) {
      expect(rules.computerRepairAction({ ...computer, canUpdate })).toBe(
        computerRepairAction({ canUpdate }),
      );
    }
    for (const repairBlocked of [undefined, false, true]) {
      for (const busyBotName of [null, "Beta"]) {
        for (const controlledByOther of [undefined, false, true]) {
          const value = { ...computer, repairBlocked, busyBotName, controlledByOther };
          expect(rules.computerRepairBlocked(value)).toBe(computerRepairBlocked(value));
        }
      }
    }
  });

  it("hides maintenance errors as soon as their owning branch disappears", () => {
    expect(settings.computerRepairErrorVisible(true, "repair failed")).toBe(true);
    expect(settings.computerRepairErrorVisible(false, "repair failed")).toBe(false);
    expect(settings.computerRepairErrorVisible(true, "")).toBe(false);

    expect(settings.computerRestoreErrorVisible(false, 2, "restore failed")).toBe(true);
    expect(settings.computerRestoreErrorVisible(true, 2, "restore failed")).toBe(false);
    expect(settings.computerRestoreErrorVisible(false, 0, "restore failed")).toBe(false);
    expect(settings.computerRestoreErrorVisible(false, 2, "")).toBe(false);
  });

  it("matches every size selection branch and saved projection", () => {
    for (const scope of ["account", "space"] as const) {
      expect(settings.computerSizeOptions(scope)).toEqual(computerSizeOptions(scope));
    }
    for (const setting of sizeSettings) {
      for (const value of ["account", "standard", "large", "xlarge", "invalid", ""]) {
        expect(settings.pickComputerSize(value, setting)).toEqual(pickComputerSize(value, setting));
      }
      for (const size of [null, "standard", "large", "xlarge"] as const) {
        expect(settings.applySavedComputerSize(setting, size)).toEqual(
          applySavedComputerSize(setting, size),
        );
      }
    }
    expect(settings.applySavedComputerSize(null, "standard")).toBeUndefined();
    expect(settings.applySavedComputerSize(undefined, "standard")).toBeUndefined();
  });

  it("matches execution profile labels, duplicate disambiguation, retry and models", () => {
    const connections = ExecutionConnectionSchema.array().parse([
      {
        id: "connection-1",
        computerId: "computer-1",
        label: "Office",
        online: true,
        profiles: [
          { id: "a", revision: 1, label: "Agent", engineVersion: "1", status: "ready" },
          { id: "b", revision: 2, label: "Missing", engineVersion: "1", status: "missing" },
        ],
      },
      {
        id: "connection-2",
        computerId: "computer-2",
        label: "Laptop",
        online: false,
        profiles: [
          {
            id: "c",
            revision: 3,
            label: "Agent",
            engineVersion: "2",
            status: "ready",
            defaultModel: "default-id",
            models: [{ id: "default-id", label: "Default model" }],
          },
        ],
      },
    ]);
    const configurations = [
      null,
      { connectionId: "connection-1", profileId: "a", revision: 1, model: null },
      { connectionId: "connection-2", profileId: "c", revision: 2, model: "removed-model" },
    ].map((value) => BotExecutionSchema.nullable().parse(value));
    for (const saved of configurations) {
      expect(settings.executionProfileChoices(connections, saved)).toEqual(
        executionProfileChoices(connections, saved),
      );
      const profile = executionProfileChoices(connections, saved).profile;
      for (const selected of [null, "default-id", "removed-model"]) {
        expect(settings.executionModelChoices(profile, selected, "Default", "Unavailable")).toEqual(
          executionModelChoices(profile, selected, "Default", "Unavailable"),
        );
      }
    }
  });

  it("matches home-version labels and all user-facing update/awake/size copy", () => {
    const versions = [
      { id: "home-1", savedAt: "2026-12-28T09:00:00.000Z" },
      { id: "home-2", savedAt: "2026-12-29T10:30:00.000Z" },
    ];
    for (const locale of ["en", "zh-CN", "zh-TW"]) {
      expect(settings.homeVersionChoices(versions, locale)).toEqual(
        homeVersionChoices(versions, locale),
      );
    }
    const labels = computerUpdateLabels();
    for (const stage of Object.keys(labels)) {
      expect(copy.computerUpdateStageLabel(stage)).toBe(labels[stage as keyof typeof labels]);
    }
    for (const action of ["update", "recover"] as const) {
      for (const mode of ["team", "dedicated"] as const) {
        for (const status of ["running", "failed", "interrupted"] as const) {
          const value = ComputerUpdateSchema.parse({ ...update, action, mode, status });
          expect(copy.computerUpdateTitle(value)).toBe(computerUpdateTitle(value));
          if (status !== "running") {
            expect(copy.computerRecoveryMessage(value)).toBe(computerRecoveryMessage(value));
          }
        }
      }
    }
    for (const size of ["standard", "large", "xlarge"] as const) {
      expect(copy.computerSizeLabel(size)).toBe(computerSizeLabel(size));
    }
    for (const until of [null, "2026-12-30T10:30:00.000Z"]) {
      expect(copy.awakeChoices(until)).toEqual(awakeChoices(until));
    }
  });

  it("decodes only real schema-validated wire values", () => {
    expect(settings.decodeComputerUpdates([ComputerUpdateSchema.parse(update)])).toEqual([update]);
    expect(settings.decodeComputerUpdate(ComputerUpdateSchema.parse(update))).toEqual(update);
    expect(settings.decodeComputerUpdate({ ...update, status: "unknown" })).toBeNull();
    for (const setting of sizeSettings) {
      expect(settings.decodeComputerSizeSetting(setting)).toEqual(setting);
    }
    expect(
      settings.decodeComputerSizeSetting({ ...sizeSettings[1], available: ["giant"] }),
    ).toBeNull();
    expect(settings.decodeExecutionConfiguration(null)).toBeNull();
    expect(
      settings.decodeExecutionConfiguration({
        connectionId: "connection-1",
        profileId: "a",
        revision: 0,
        model: null,
      }),
    ).toBeUndefined();
  });
});

describe("Harmony paired-device core protocol port", () => {
  it("matches list success, legacy 404 and malformed/error responses", async () => {
    const valid = userDeviceListSchema.parse({
      devices: [{ deviceId: "device 1", name: "Office", connected: true }],
      phones: [{ deviceId: "phone-1", name: "Phone" }],
    });
    for (const scenario of [
      { status: 200, body: valid },
      { status: 404, body: null },
      { status: 500, body: null },
      { status: 200, body: { devices: [{ deviceId: "broken" }] } },
    ]) {
      const request = async () => ({
        ok: scenario.status >= 200 && scenario.status < 300,
        status: scenario.status,
        readBody: async () => scenario.body,
      });
      const actual = await listPairedDevicesWith(request, "Could not load").then(
        (value) => ({ value }),
        (error: Error) => ({ error: error.message }),
      );
      const ported = await devices.listPairedDevicesWith(request, "Could not load").then(
        (value) => ({ value }),
        (error: Error) => ({ error: error.message }),
      );
      expect(ported).toEqual(actual);
      if ("value" in actual)
        expect(devices.decodeUserDeviceList(actual.value)).toEqual(actual.value);
    }
  });

  it("matches DELETE escaping and the 404-is-removed rule", async () => {
    for (const status of [200, 404, 500]) {
      const actualPaths: string[] = [];
      const portedPaths: string[] = [];
      const request = (paths: string[]) => async (path: string, method: string) => {
        expect(method).toBe("DELETE");
        paths.push(path);
        return { ok: status === 200, status, readBody: async () => null };
      };
      const actual = await removeUserDeviceWith(
        request(actualPaths),
        "device / 1",
        "Could not remove",
      ).then(
        () => "ok",
        (error: Error) => error.message,
      );
      const ported = await devices
        .removeUserDeviceWith(request(portedPaths), "device / 1", "Could not remove")
        .then(
          () => "ok",
          (error: Error) => error.message,
        );
      expect(ported).toBe(actual);
      expect(portedPaths).toEqual(actualPaths);
      expect(portedPaths).toEqual(["/api/devices/device%20%2F%201"]);
    }
  });
});
