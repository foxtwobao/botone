import { expect, test } from "@playwright/test";
import { captureScreenshot } from "./helpers/helpers";

test("native permission submission waits for delivery and expiry never shows approval", async ({
  page,
}, testInfo) => {
  await page.goto("/e2e/fixtures/native-execution.html");
  await expect(page.getByText("Reply on the desktop that started this task.")).toBeVisible();
  await expect(page.getByRole("button", { name: "Allow once", exact: true })).toHaveCount(0);
  await page.addInitScript(() => {
    Object.assign(window, {
      rakazoDesktop: {
        harness: { ownsRun: async ({ runId }: { runId: string }) => runId === "fixture-run" },
      },
    });
  });
  await page.reload();
  await expect(page.getByRole("button", { name: "Allow once", exact: true })).toBeVisible();
  await expect(page.getByRole("button", { name: "Always allow this tool" })).toHaveCount(0);
  await captureScreenshot(page, testInfo, "native-permission-pending");
  await page.getByRole("button", { name: "Allow once", exact: true }).click();
  await expect(page.getByText("Sending…", { exact: true })).toBeVisible();
  await expect(page.getByText("Allowed once", { exact: true })).toHaveCount(0);
  await page.goto("/e2e/fixtures/native-execution.html?state=expired");
  await expect(page.getByText("No longer active", { exact: true })).toBeVisible();
  await expect(page.getByText("Allowed once", { exact: true })).toHaveCount(0);
  await captureScreenshot(page, testInfo, "native-permission-expired");
});

test("the web model picker uses the built-in runtime without agent discovery", async ({ page }) => {
  const requests: string[] = [];
  page.on("request", (request) => {
    if (request.url().includes("/rpc/executions/")) requests.push(request.url());
  });
  await page.goto("/e2e/fixtures/native-execution.html?screen=settings");
  await expect(page.getByRole("button", { name: /^Model/ })).toContainText("Space default");
  await expect(page.getByRole("combobox", { name: "Agent", exact: true })).toHaveCount(0);
  expect(requests).toEqual([]);
});
