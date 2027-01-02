// @vitest-environment ctrl-dom
import { i18n } from "@lingui/core";
import type { Bot, DesktopHostSelection } from "@rakazo/contracts";
import { QueryClient } from "@tanstack/react-query";
import { act, createRef } from "react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { createQueryRoot } from "../../../lib/query/query-root.test-support";
import { ExecutionModelSection } from "../bots/execution-model-section";
import { ComposerModelPicker, ModelFallbackButton } from "./execution-model-picker";

const bot = { id: "helper" } as Bot;
const profile = {
  id: "agent",
  revision: 2,
  label: "Device agent",
  status: "ready",
  models: [
    { id: "one", label: "First" },
    { id: "two", label: "Second" },
  ],
};
let root: ReturnType<typeof createQueryRoot>;
let container: HTMLDivElement;
let reads: string[];

beforeEach(() => {
  i18n.loadAndActivate({ locale: "en", messages: {} });
  vi.stubGlobal(
    "ResizeObserver",
    class {
      observe() {}
      unobserve() {}
      disconnect() {}
    },
  );
  Element.prototype.scrollIntoView = () => undefined;
  reads = [];
  vi.stubGlobal("fetch", async (request: Request) => {
    const route = new URL(request.url).pathname;
    reads.push(route);
    if (route === "/rpc/me") return Response.json({ json: { spaceId: "space" } });
    throw new Error(`Unexpected request ${route}`);
  });
  container = document.createElement("div");
  document.body.append(container);
  root = createQueryRoot(
    container,
    new QueryClient({ defaultOptions: { queries: { retry: false, staleTime: Infinity } } }),
  );
});

afterEach(() => {
  act(() => root.unmount());
  root.queryClient.clear();
  container.remove();
  delete window.rakazoDesktop;
  vi.unstubAllGlobals();
});

const trigger = () =>
  vi.waitFor(() => {
    const button = container.querySelector<HTMLButtonElement>('button[aria-label^="Model"]');
    if (!button) throw new Error("Waiting for model selection");
    return button;
  });
async function pickModel(label: string) {
  const option = await vi.waitFor(() => {
    const option = document.querySelector<HTMLElement>(`[role="option"][aria-label^="${label}"]`);
    if (!option) throw new Error("Waiting for the agent's catalog");
    return option;
  });
  act(() => option.click());
}

it("changes the device model without reading or writing the cloud configuration", async () => {
  const local: DesktopHostSelection = {
    profileId: "device",
    workspace: "/project",
    target: "computer",
  };
  const profiles = vi.fn(async () => [{ ...profile, id: "device" }]);
  const configure = vi.fn(async () => ({ ...local, model: "two" }));
  window.rakazoDesktop = {
    harness: { selection: async () => local, profiles, configure },
  } as unknown as typeof window.rakazoDesktop;
  act(() =>
    root.render(
      <>
        <ComposerModelPicker bot={bot} onSaved={vi.fn()} onConnect={vi.fn()} />
        <ModelFallbackButton bot={bot} onBotSaved={vi.fn()} onRetryRun={vi.fn()} fallback="Retry" />
      </>,
    ),
  );
  const button = await trigger();
  expect(profiles).not.toHaveBeenCalled();
  expect(container.textContent).toContain("Retry");
  act(() => button.click());
  await pickModel("Second");
  await vi.waitFor(() => expect(button.textContent).toContain("Second"));
  expect(configure).toHaveBeenCalledWith({
    spaceId: "space",
    botId: bot.id,
    profileId: "device",
    model: "two",
  });
  expect(reads).toEqual(["/rpc/me"]);
});

function renderSettings(ownerId?: string) {
  act(() =>
    root.render(
      <ExecutionModelSection
        ids="settings"
        botId={bot.id}
        ownerId={ownerId}
        expanded
        containerRef={createRef()}
        choices={[]}
        value=""
        onModelChange={vi.fn()}
        thinkingOptions={[]}
        thinkingLevel="medium"
        onThinkingLevelChange={vi.fn()}
      />,
    ),
  );
}

it("clears a shared bot's old device selection without discovering agents or editing the bot", async () => {
  const profiles = vi.fn(async () => [profile]);
  const configure = vi.fn(async () => null);
  window.rakazoDesktop = {
    harness: {
      selection: async () => ({ profileId: profile.id, target: "computer" }),
      profiles,
      configure,
    },
  } as unknown as typeof window.rakazoDesktop;
  act(() =>
    root.render(
      <ComposerModelPicker
        bot={{ ...bot, ownerId: "other" }}
        open
        onSaved={vi.fn()}
        onConnect={vi.fn()}
      />,
    ),
  );
  expect((await trigger()).disabled).toBe(true);
  renderSettings("other");
  const clear = await vi.waitFor(() => {
    const button = container.querySelector<HTMLButtonElement>("button");
    if (!button || button.disabled || !button.textContent?.includes("Reset"))
      throw new Error("Waiting for the local reset");
    return button;
  });
  expect(container.querySelector("select")).toBeNull();
  act(() => clear.click());
  await vi.waitFor(() => expect(container.textContent).not.toContain("Reset"));
  expect(configure).toHaveBeenCalledWith({ spaceId: "space", botId: bot.id, profileId: null });
  expect(profiles).not.toHaveBeenCalled();
  expect(reads).toEqual(["/rpc/me"]);
});
