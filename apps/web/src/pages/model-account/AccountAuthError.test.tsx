// @vitest-environment jsdom
import { i18n } from "@lingui/core";
import { act, createRef } from "react";
import { createRoot } from "react-dom/client";
import { MemoryRouter, useLocation } from "react-router-dom";
import { expect, it, vi } from "vitest";
import { queryClient } from "../../lib/query/query";
import { ComposerError } from "../shell/composer/composer-error";
import { withShellOverlay } from "../shell/shell-overlay-url";
import { modelAccountConfigQuery } from "./queries";

it("routes a rejected managed key to authorization and keeps the current chat on dismissal", async () => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  i18n.loadAndActivate({ locale: "en", messages: {} });
  queryClient.setQueryData(modelAccountConfigQuery.queryKey, {
    enabled: true,
    modelAccountOnly: true,
  });
  const host = document.body.appendChild(document.createElement("div"));
  const root = createRoot(host);
  const openConnections = vi.fn();
  function Location() {
    return <output>{useLocation().search}</output>;
  }
  try {
    await act(async () =>
      root.render(
        <MemoryRouter initialEntries={["/app?m=message"]}>
          <ComposerError
            sendError={null}
            runError={'401: {"message":"Invalid token","type":"new_api_error"}'}
            runErrorId="run"
            onRunErrorPresented={vi.fn()}
            onOpenModels={vi.fn()}
            onOpenConnections={openConnections}
            onOpenBilling={vi.fn()}
            onDismissError={vi.fn()}
            textareaRef={createRef()}
          />
          <Location />
        </MemoryRouter>,
      ),
    );
    const action = host.querySelector<HTMLButtonElement>('[data-testid="composer-error-action"]');
    expect(action?.textContent).toBe("Authorize again");
    expect(host.textContent).not.toContain("API key");
    act(() => action?.click());
    expect(openConnections).not.toHaveBeenCalled();
    const params = new URLSearchParams(host.querySelector("output")?.textContent);
    expect(params.get("settings")).toBe("models");
    expect(params.get("modelAccountError")).toBe("authorization_required");
    expect(withShellOverlay(params, null).toString()).toBe("m=message");
  } finally {
    act(() => root.unmount());
    host.remove();
    queryClient.clear();
    vi.unstubAllGlobals();
  }
});
