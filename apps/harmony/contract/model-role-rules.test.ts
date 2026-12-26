import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { deferred } from "@rakazo/core/test-async";
import { afterAll, describe, expect, it } from "vitest";
import type {
  ModelRoleChoice,
  ModelRoleView,
} from "../entry/src/main/ets/contract/decode-models.ets";
import type * as controllerPort from "../entry/src/main/ets/features/models/roles/model-role-controller.ets";
import type * as rulesPort from "../entry/src/main/ets/features/models/roles/model-role-rules.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const modelsDir = path.join(appRoot, "entry/src/main/ets/features/models");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-model-roles-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));
writeFileSync(
  path.join(outDir, "model-providers.ts"),
  readFileSync(path.join(modelsDir, "model-providers.ets"), "utf8"),
);
writeFileSync(
  path.join(outDir, "model-role-rules.ts"),
  readFileSync(path.join(modelsDir, "roles/model-role-rules.ets"), "utf8").replace(
    "from '../model-providers'",
    "from './model-providers.ts'",
  ),
);
writeFileSync(
  path.join(outDir, "model-role-controller.ts"),
  readFileSync(path.join(modelsDir, "roles/model-role-controller.ets"), "utf8"),
);
const rules = (await import(
  pathToFileURL(path.join(outDir, "model-role-rules.ts")).href
)) as typeof rulesPort;
const { ModelRoleController } = (await import(
  pathToFileURL(path.join(outDir, "model-role-controller.ts")).href
)) as typeof controllerPort;

const a: ModelRoleChoice = { provider: "p", modelId: "a", credentialId: "one" };
const b: ModelRoleChoice = { provider: "p", modelId: "b", credentialId: "one" };
const c: ModelRoleChoice = { provider: "p", modelId: "c", credentialId: "two" };
const view = (primary: ModelRoleChoice | null, backups: ModelRoleChoice[]): ModelRoleView => ({
  primary,
  backups,
});

describe("Harmony ordered model roles", () => {
  it("keeps primary unchanged for fallback reorder and targets thinking to one row", () => {
    const current = view(a, [b, c]);
    expect(rules.modelRoleListPatch(current, [a, c, b])).toEqual({ backups: [c, b] });
    expect(rules.modelRoleListPatch(current, [c, a, b])).toEqual({ primary: c, backups: [a, b] });
    expect(rules.modelRoleThinkingPatch(current, b, "high")).toEqual({
      backups: [{ ...b, thinkingLevel: "high" }, c],
    });
    expect(rules.modelRoleFallbackPatch(current, { provider: "p", modelId: "gone" }, a)).toEqual(
      {},
    );
  });

  it("distinguishes connections but rejects duplicate automatic rows and moving CLI out of primary", () => {
    expect(rules.canAddModelRoleChoice(c, [a, b])).toBe(true);
    expect(rules.canAddModelRoleChoice(a, [{ provider: "p", modelId: "a" }])).toBe(false);
    expect(rules.canMoveModelRoleRow([a, b], 0, 1, 0, (row) => row === a)).toBe(false);
    expect(rules.canMoveModelRoleRow([a, b], 1, 0, 0, (row) => row === a)).toBe(false);
  });

  it("keeps an organization main model out of independent approval and computer roles", () => {
    const organization = "organization-main";
    expect(rules.modelRoleOrganizationState("main", view(a, []), organization)).toEqual({
      selectedId: organization,
      hiddenPrimaryCount: 1,
      showEmptyPrimary: false,
      showFallback: true,
    });
    expect(rules.modelRoleOrganizationState("main", view(null, []), organization)).toEqual({
      selectedId: organization,
      hiddenPrimaryCount: 0,
      showEmptyPrimary: false,
      showFallback: true,
    });
    for (const role of ["approval", "computer"]) {
      expect(rules.modelRoleOrganizationState(role, view(a, []), organization)).toEqual({
        selectedId: null,
        hiddenPrimaryCount: 0,
        showEmptyPrimary: false,
        showFallback: true,
      });
      expect(rules.modelRoleOrganizationState(role, view(null, []), organization)).toEqual({
        selectedId: null,
        hiddenPrimaryCount: 0,
        showEmptyPrimary: true,
        showFallback: false,
      });
    }
  });

  it("does not let an earlier save response overwrite a newer optimistic order", async () => {
    const first = deferred<ModelRoleView>();
    const second = deferred<ModelRoleView>();
    const patches: unknown[] = [];
    let writes = 0;
    const controller = new ModelRoleController(
      {
        load: async () => view(a, []),
        catalog: async () => [],
        save: async (patch) => {
          patches.push(patch);
          writes += 1;
          return writes === 1 ? first.promise : second.promise;
        },
      },
      "test-role-queue",
    );
    await controller.load();
    const one = controller.save(() => ({ backups: [b] }));
    const two = controller.save(() => ({ backups: [c] }));
    await Promise.resolve();
    await Promise.resolve();
    expect(patches).toHaveLength(1);
    first.resolve(view(a, [b]));
    await one;
    expect(controller.snapshot().settings?.backups).toEqual([c]);
    await Promise.resolve();
    await Promise.resolve();
    expect(patches).toHaveLength(2);
    second.resolve(view(a, [b, c]));
    await two;
    expect(controller.snapshot().settings?.backups).toEqual([b, c]);
  });

  it("drops an older load that settles after a newer read", async () => {
    const oldRead = deferred<ModelRoleView>();
    const newRead = deferred<ModelRoleView>();
    let reads = 0;
    const controller = new ModelRoleController(
      {
        load: () => (++reads === 1 ? oldRead.promise : newRead.promise),
        catalog: async () => [],
        save: async () => view(a, []),
      },
      "test-role-load",
    );
    const oldLoad = controller.load();
    const newLoad = controller.load();
    newRead.resolve(view(a, [c]));
    await newLoad;
    oldRead.resolve(view(a, [b]));
    await oldLoad;
    expect(controller.snapshot().settings?.backups).toEqual([c]);
  });
});
