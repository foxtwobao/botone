// @vitest-environment jsdom

import { i18n } from "@lingui/core";
import { act } from "react";
import { MemoryRouter } from "react-router-dom";
import { expect, it, vi } from "vitest";
import { createQueryRoot } from "../../lib/query/query-root.test-support";

it.each(["account", "space"] as const)(
  "offers only account credentials even when the server lists ordinary connections (%s)",
  async (scope) => {
    const provider = "openai-compatible";
    const credentialId = "external-fixture";
    const primary = { provider, modelId: "account-model", credentialId };
    const backup = { ...primary, modelId: "account-backup" };
    const account = { provider, credentialIds: [credentialId] };
    const replies: Record<string, unknown> = {
      "/api/auth/get-session": { user: { id: "user-1" }, session: { id: "session" } },
      "/api/model-account/config": { enabled: true, modelAccountOnly: true },
      "/api/model-account/status": { enabled: true, connected: true, credentialId },
      "/api/model-account/balance": { amount: "1.00", unit: "USD" },
      "/rpc/me": {
        userId: "user-1",
        spaceId: "space-1",
        defaultModel: primary.modelId,
        needsModel: false,
      },
      "/rpc/bots/list": [],
      "/rpc/models/role": { primary, backups: [] },
      "/rpc/models/credentials": [
        {
          id: credentialId,
          provider,
          label: "Model account",
          enabledModelIds: [primary.modelId, backup.modelId],
        },
        { id: "personal", provider, label: "Personal", enabledModelIds: ["personal-only"] },
      ],
      "/rpc/models/forRole": [
        { ...account, id: primary.modelId, label: "Account model" },
        { ...account, id: backup.modelId, label: "Account backup" },
        { provider: "openrouter", id: "hosted", label: "Hosted fixture", managed: true },
      ],
    };
    const saved = vi.fn();
    vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
    vi.stubGlobal(
      "ResizeObserver",
      class {
        observe() {}
        unobserve() {}
        disconnect() {}
      },
    );
    Element.prototype.scrollIntoView = () => {};
    i18n.loadAndActivate({ locale: "en", messages: {} });
    vi.stubGlobal("fetch", async (input: Request | string) => {
      const path = new URL(typeof input === "string" ? input : input.url, window.location.origin)
        .pathname;
      if (path === "/rpc/models/setRole" && input instanceof Request) {
        const { json } = await input.json();
        saved(json);
        return Response.json({ json });
      }
      if (!Object.hasOwn(replies, path)) throw new Error(`Unexpected request: ${path}`);
      return Response.json(path.startsWith("/rpc/") ? { json: replies[path] } : replies[path]);
    });
    const host = document.body.appendChild(document.createElement("div"));
    const root = createQueryRoot(host);
    try {
      // The account client captures fetch when its module loads.
      const { ModelSettingsOverlay } = await import("../model-settings/ModelSettingsOverlay");
      await act(async () =>
        root.render(
          <MemoryRouter>
            <ModelSettingsOverlay embedded scope={scope} onClose={() => undefined} />
          </MemoryRouter>,
        ),
      );
      const add = () =>
        host.querySelector<HTMLButtonElement>(
          '[data-testid="model-role-main"] button[aria-label="Add fallback"]',
        );
      await vi.waitFor(() => expect(add()?.disabled).toBe(false));
      expect(host.textContent).not.toContain("Add provider");
      expect(host.textContent).not.toContain("Providers");
      expect(host.querySelector('input[placeholder*="key"]')).toBeNull();
      await act(async () => add()!.click());
      const options = [...document.querySelectorAll<HTMLElement>('[role="option"]')];
      expect(options.map((option) => option.textContent)).toEqual(["Account backup"]);
      await act(async () => options[0]!.click());
      expect(saved).toHaveBeenCalledWith(
        expect.objectContaining({ scope, role: "main", backups: [backup] }),
      );
    } finally {
      act(() => root.unmount());
      host.remove();
      vi.unstubAllGlobals();
    }
  },
);
