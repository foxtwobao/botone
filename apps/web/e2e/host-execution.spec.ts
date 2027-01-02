import { expect, test } from "@playwright/test";
import type { DesktopHostBridge, DesktopHostSelection } from "@rakazo/contracts";
import { captureScreenshot } from "./helpers/helpers";

test.beforeEach(async ({ page }) => {
  await page.addInitScript(() => {
    let selection: DesktopHostSelection | null = null;
    const harness = {
      profiles: async () => [
        {
          id: "device-account",
          label: "Device account",
          status: "ready",
          models: [{ id: "fixture-model", label: "Device model" }],
        },
      ],
      selection: async () => selection,
      configure: async (input: Parameters<DesktopHostBridge["configure"]>[0]) => {
        selection = input.profileId
          ? {
              profileId: input.profileId,
              target: input.target ?? selection?.target ?? "workspace",
              model: input.model === undefined ? selection?.model : (input.model ?? undefined),
              workspace: "/workspace/sample-project",
            }
          : null;
        return selection;
      },
      stop: async () => {},
      disconnect: async () => {},
    };
    Object.assign(window, { rakazoDesktop: { platform: "win32", harness } });
  });
});

test("device agents disclose a workspace or remote computer only after selection", async ({
  page,
}, testInfo) => {
  await page.goto("/e2e/fixtures/native-execution.html?screen=settings");
  const agent = page.getByRole("combobox", { name: "Agent", exact: true });
  const target = page.getByRole("combobox", { name: "Work on", exact: true });
  await expect(target).toHaveCount(0);
  await expect(agent.locator("option")).toHaveCount(2);
  await agent.selectOption("device-account");
  await expect(target).toHaveValue("workspace");
  await expect(page.getByRole("button", { name: "Change workspace", exact: true })).toHaveText(
    "sample-project",
  );
  const model = page.getByRole("button", { name: /^Model/ });
  await model.click();
  await page.getByRole("option", { name: "Device model", exact: true }).click();
  await expect(model).toContainText("Device model");
  await captureScreenshot(page, testInfo, "host-local-workspace");
  await target.selectOption("computer");
  await expect(target).toHaveValue("computer");
  await expect(page.getByRole("button", { name: "Change workspace", exact: true })).toHaveCount(0);
  await captureScreenshot(page, testInfo, "host-remote-computer");
  await agent.selectOption("");
  await expect(target).toHaveCount(0);
  await expect(page.getByRole("button", { name: /^Model/ })).toBeVisible();
  await expect(agent).toHaveValue("");
});

test("a busy local task prevents resetting the device choice", async ({ page }) => {
  await page.goto("/e2e/fixtures/native-execution.html?screen=settings");
  const agent = page.getByRole("combobox", { name: "Agent", exact: true });
  await agent.selectOption("device-account");
  await expect(agent).toHaveValue("device-account");
  await page.evaluate(() => {
    window.rakazoDesktop!.harness!.configure = async () => {
      throw new Error("Stop the current local task before changing its agent");
    };
  });
  await agent.selectOption("");
  await expect(page.getByRole("alert")).toBeVisible();
  await expect(agent).toHaveValue("device-account");
});

test("a declined native directory dialog preserves the built-in choice", async ({ page }) => {
  await page.addInitScript(() => {
    window.rakazoDesktop!.harness!.configure = async () => null;
  });
  await page.goto("/e2e/fixtures/native-execution.html?screen=settings");
  const agent = page.getByRole("combobox", { name: "Agent", exact: true });
  await agent.selectOption("device-account");
  await expect(agent).toHaveValue("");
  await expect(page.getByRole("combobox", { name: "Work on", exact: true })).toHaveCount(0);
});
