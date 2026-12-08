// @vitest-environment jsdom
import type { ModelAccountStatus } from "@rakazo/contracts";
import { router } from "expo-router";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { expect, it, vi } from "vitest";

import { useAccountAuthorizationReturn } from "./use-account-authorization-return";

it.each([true, false])("automatically returns on success with back stack=%s", (canGoBack) => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  vi.mocked(router.canGoBack).mockReturnValue(canGoBack);
  const host = document.body.appendChild(document.createElement("div"));
  const root = createRoot(host);
  function Page({ status }: { status: ModelAccountStatus }) {
    useAccountAuthorizationReturn(status);
    return null;
  }
  const render = (status: ModelAccountStatus) => act(() => root.render(<Page status={status} />));
  try {
    render({ enabled: true, connected: true });
    expect(router.canGoBack).not.toHaveBeenCalled();
    render({ enabled: true, connected: true, recovery: "authorization_required" });
    render({ enabled: true, connected: false, recovery: "authorization_pending" });
    expect(router.canGoBack).not.toHaveBeenCalled();
    render({ enabled: true, connected: true });
    expect(router.back).toHaveBeenCalledTimes(canGoBack ? 1 : 0);
    expect(router.replace).toHaveBeenCalledTimes(canGoBack ? 0 : 1);
    if (!canGoBack) expect(router.replace).toHaveBeenCalledWith("/");
    render({ enabled: true, connected: true });
    expect(router.canGoBack).toHaveBeenCalledOnce();
  } finally {
    act(() => root.unmount());
    host.remove();
    vi.unstubAllGlobals();
  }
});
