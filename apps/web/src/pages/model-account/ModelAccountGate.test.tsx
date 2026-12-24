// @vitest-environment jsdom

import type { ModelAccountConfig, SettingsScope } from "@rakazo/contracts";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, beforeEach, expect, it, vi } from "vitest";

const config = vi.hoisted(() => ({
  data: undefined as ModelAccountConfig | undefined,
  error: null as Error | null,
  isFetching: false,
  refetch: vi.fn(),
}));
vi.mock("@tanstack/react-query", () => ({ useQuery: () => config }));
vi.mock("./ModelAccountSettings", () => ({
  ModelAccountSettings: ({ scope }: { scope: string }) => <p>Account {scope}</p>,
}));
vi.mock("../onboarding/model-step", () => ({ ModelStep: () => <p>Original model form</p> }));
vi.mock("../../components/PageLoading", () => ({ PageLoading: () => <p>Loading</p> }));
vi.mock("../../components/ModelAccountOnboarding", () => ({
  ModelAccountOnboarding: ({ onReady }: { onReady: () => void }) => (
    <button type="button" onClick={onReady}>
      Account setup
    </button>
  ),
}));
vi.mock("../../lib/query/user-error", () => ({ errorText: (error: Error) => error.message }));

import { ModelSettingsEntry } from "./ModelSettingsEntry";
import { ModelStep } from "./ModelStep";

let host: HTMLDivElement;
let root: ReturnType<typeof createRoot>;

beforeEach(() => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  host = document.body.appendChild(document.createElement("div"));
  root = createRoot(host);
  config.data = undefined;
  config.error = null;
});

afterEach(() => {
  act(() => root.unmount());
  host.remove();
  vi.unstubAllGlobals();
});

it("waits for policy, handles errors and selects the account or upstream page", () => {
  const render = (scope: SettingsScope) =>
    act(() =>
      root.render(
        <ModelSettingsEntry fallback={<p>Ordinary</p>} scope={scope} onClose={() => undefined} />,
      ),
    );
  render("space");
  expect(host.textContent).toBe("Loading");
  config.error = new Error("offline");
  render("space");
  expect(host.querySelector('[role="alert"]')).not.toBeNull();
  expect(host.textContent).not.toContain("Ordinary");
  config.error = null;
  config.data = { enabled: false, modelAccountOnly: true };
  render("space");
  expect(host.textContent).toBe("Account space");
  config.data = { enabled: true, modelAccountOnly: false };
  render("account");
  expect(host.textContent).toBe("Ordinary");
});

it("isolates loading and retry from other steps and selects the existing form for ordinary mode", async () => {
  const ready = vi.fn();
  function Page({ step }: { step: string }) {
    if (step !== "model") return <p>Original step</p>;
    return <ModelStep classic={false} fieldId="model" model={{} as never} onReady={ready} />;
  }
  const render = (step: string) => act(() => root.render(<Page step={step} />));
  render("survey");
  expect(host.textContent).toBe("Original step");
  render("model");
  expect(host.textContent).toBe("Loading");
  config.error = new Error("offline");
  render("model");
  expect(host.querySelector('[role="alert"]')?.textContent).toBe("offline");
  expect(host.textContent).not.toContain("Original model form");
  await act(async () => host.querySelector("button")!.click());
  expect(config.refetch).toHaveBeenCalledOnce();
  config.error = null;
  config.data = { enabled: false, modelAccountOnly: false };
  render("model");
  expect(host.textContent).toBe("Original model form");
  config.data = { enabled: true, modelAccountOnly: true };
  render("model");
  expect(host.textContent).toBe("Account setup");
  await act(async () => host.querySelector("button")!.click());
  expect(ready).toHaveBeenCalledOnce();
  render("bot");
  expect(host.textContent).toBe("Original step");
});
