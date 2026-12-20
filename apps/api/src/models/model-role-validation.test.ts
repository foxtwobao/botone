import { listPiCatalog } from "@rakazo/adapters";
import { describe, expect, it } from "vitest";
import { owner, setupModelSettings as setup } from "./model-settings.test-support.js";

describe("model backup settings API", () => {
  it("deletes next to a retired model but still validates new rows", async () => {
    const active = { provider: "openai-compatible", modelId: "local-a" };
    const retired = { ...active, modelId: "local-b" };
    const { call, roles } = setup({
      compatible: { enabledModelIds: [active.modelId], defaultModel: active.modelId },
      existing: [
        { userId: owner.userId, ...active, position: 0 },
        { userId: owner.userId, ...retired, position: 1 },
      ],
    });

    // Deleting the preceding row moves the retired backup without changing its model.
    const kept = await call("models/setRole", { role: "main", backups: [retired] });
    expect(kept.response.status).toBe(200);
    expect(roles()).toEqual([expect.objectContaining({ ...retired, position: 1 })]);

    const saved = await call("models/setRole", { role: "main", primary: active, backups: [] });
    expect(saved.response.status).toBe(200);
    expect(roles()).toEqual([expect.objectContaining({ ...active, position: 0 })]);

    // A row the enabled list does not name is still refused.
    const refused = await call("models/setRole", {
      role: "main",
      backups: [{ provider: "openai-compatible", modelId: "local-z" }],
    });
    expect(refused.response.status).toBe(400);
    await expect(refused.response.json()).resolves.toMatchObject({
      json: { message: "Unknown model for that provider" },
    });
    expect(roles()).toEqual([expect.objectContaining({ ...active, position: 0 })]);
  });

  it("revalidates a saved CLI primary that a save demotes to a backup", async () => {
    const { call, roles, userModelRoleChoice } = setup();
    const cli = { provider: "antigravity-cli", modelId: "gemini-3-pro" };
    await userModelRoleChoice.createMany({
      data: [{ userId: owner.userId, role: "main", position: 0, ...cli, thinkingLevel: null }],
    });

    const demoted = await call("models/setRole", { role: "main", backups: [cli] });
    expect(demoted.response.status).toBe(400);
    await expect(demoted.response.json()).resolves.toMatchObject({
      json: {
        message: "Local CLI connections can only be used as the main model, not as a backup model.",
      },
    });
    expect(roles()).toEqual([expect.objectContaining({ ...cli, position: 0 })]);
  });
});

describe("role-based model settings API", () => {
  it("revalidates a repeated row whose thinking level changed to an unsupported one", async () => {
    const { call, roles } = setup();
    // A model that lists "high" but not "xhigh": the second save changes only the level.
    const entry = listPiCatalog().find(
      (e) =>
        e.provider === "openrouter" &&
        !e.placeholder &&
        e.thinkingLevels?.includes("high") &&
        !e.thinkingLevels.includes("xhigh"),
    );
    const model = { provider: entry!.provider, modelId: entry!.id };
    expect(
      (await call("models/setRole", { role: "main", primary: { ...model, thinkingLevel: "high" } }))
        .response.status,
    ).toBe(200);

    const unsupported = await call("models/setRole", {
      role: "main",
      primary: { ...model, thinkingLevel: "xhigh" },
    });
    expect(unsupported.response.status).toBe(400);
    await expect(unsupported.response.json()).resolves.toMatchObject({
      json: {
        message: `Thinking level must be one of: ${entry!.thinkingLevels!.join(", ")}`,
      },
    });
    expect(roles()).toEqual([
      expect.objectContaining({ ...model, position: 0, thinkingLevel: "high" }),
    ]);
  });
});
