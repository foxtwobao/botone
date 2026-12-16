// @vitest-environment jsdom
import { useLocalSearchParams, useSegments } from "expo-router";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, expect, it, vi } from "vitest";

const state = vi.hoisted(() => ({
  me: {
    data: undefined as { modelAccountOnly?: boolean } | undefined,
    error: null as Error | null,
    refetch: vi.fn(),
  },
}));
vi.mock("./api/api", () => ({ rpc: () => ({}) }));
vi.mock("@tanstack/react-query", () => ({ useQuery: () => state.me }));
vi.mock("./model-account-client", () => ({ modelAccountConfigQuery: () => ({}) }));
vi.mock("./query/query", () => ({ queryClient: {}, rpcQuery: () => ({}) }));
vi.mock("./i18n/i18n", () => ({
  useI18n: () => ({ t: (text: string) => text }),
  t: (text: string) => text,
}));

import type { ModelAccountRouteGuard } from "./model-account-route-guard";
import { useModelAccountRouteGuard } from "./model-account-route-guard";
import { closeModelConnection, openModelConnection } from "./models/model-connection-request";

afterEach(() => {
  document.body.innerHTML = "";
  vi.unstubAllGlobals();
});
it("blocks old model routes until policy is known and preserves space on redirect", () => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  const segments = (route: string) =>
    vi
      .mocked(useSegments)
      .mockReturnValue(["(settings)", route] as unknown as ReturnType<typeof useSegments>);
  vi.mocked(useLocalSearchParams).mockReturnValue({ spaceId: "space-fixture" });
  segments("models");
  const host = document.body.appendChild(document.createElement("div"));
  const root = createRoot(host);
  let guard!: ModelAccountRouteGuard;
  function Page() {
    guard = useModelAccountRouteGuard();
    return <output>{guard.kind}</output>;
  }
  const render = () => act(() => root.render(<Page />));
  try {
    render();
    expect(guard!.kind).toBe("loading");
    state.me.error = new Error("offline");
    render();
    expect(guard!.kind).toBe("failed");
    state.me = { ...state.me, data: { modelAccountOnly: true }, error: null };
    for (const route of ["models", "model-connection"]) {
      segments(route);
      render();
      expect(guard).toEqual({
        kind: "redirect",
        href: { pathname: "/model-account", params: { spaceId: "space-fixture" } },
      });
    }
    const requestId = openModelConnection({
      provider: "fixture",
      credentialId: null,
      makeDefault: false,
      target: { scope: "space", spaceId: "other-space" },
    });
    segments("model-connection");
    vi.mocked(useLocalSearchParams).mockReturnValue({ requestId });
    render();
    expect(guard).toEqual({
      kind: "redirect",
      href: { pathname: "/model-account", params: { spaceId: "other-space" } },
    });
    closeModelConnection(requestId);
    state.me.data = { modelAccountOnly: false };
    render();
    expect(guard!.kind).toBe("children");
    segments("language");
    state.me.data = undefined;
    render();
    expect(guard!.kind).toBe("children");
  } finally {
    act(() => root.unmount());
  }
});
