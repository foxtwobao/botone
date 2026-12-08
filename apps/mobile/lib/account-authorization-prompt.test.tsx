// @vitest-environment jsdom
import { router, usePathname } from "expo-router";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { expect, it, vi } from "vitest";

const state = vi.hoisted(() => ({
  generation: 1,
  token: "fake-token",
  config: { enabled: true, modelAccountOnly: true },
  status: { enabled: true, connected: false },
}));
vi.mock("@tanstack/react-query", () => ({
  useQuery: ({ queryKey }: { queryKey: string[] }) => ({
    data: queryKey[0] === "config" ? state.config : state.status,
  }),
}));
vi.mock("./api/api", () => ({ currentApiBase: () => "https://app.example.test" }));
vi.mock("./query/query", () => ({ queryClient: {} }));
vi.mock("./api/session", () => ({
  currentSessionGeneration: () => state.generation,
  subscribeSessionGeneration: () => () => {},
  loadSessionToken: async () => state.token,
}));
vi.mock("./model-account-client", () => ({
  modelAccountConfigQuery: () => ({ queryKey: ["config"] }),
  modelAccountStatusQuery: () => ({ queryKey: ["status"] }),
}));

import { AccountAuthorizationPrompt } from "../components/account-authorization-prompt";

it("pushes the native account screen once, preserves back navigation and skips sign-out", async () => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  const host = document.body.appendChild(document.createElement("div"));
  const root = createRoot(host);
  const render = () => act(async () => root.render(<AccountAuthorizationPrompt />));
  try {
    await render();
    expect(router.push).toHaveBeenCalledWith("/(settings)/model-account");
    expect(router.push).toHaveBeenCalledOnce();
    await render();
    expect(router.push).toHaveBeenCalledOnce();
    state.status = { enabled: true, connected: true };
    await render();
    state.status = { enabled: true, connected: false };
    vi.mocked(usePathname).mockReturnValue("/model-account");
    await render();
    expect(router.push).toHaveBeenCalledOnce();
    vi.mocked(usePathname).mockReturnValue("/thread");
    await render();
    expect(router.push).toHaveBeenCalledOnce();
    state.generation++;
    state.token = "";
    await render();
    expect(router.push).toHaveBeenCalledOnce();
  } finally {
    await act(async () => root.unmount());
    host.remove();
    vi.unstubAllGlobals();
  }
});
