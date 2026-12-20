// @vitest-environment jsdom

import { i18n } from "@lingui/core";
import { flush } from "@rakazo/core/test-async";
import type { ReactNode } from "react";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, beforeEach, expect, it, vi } from "vitest";

const client = vi.hoisted(() => ({
  config: vi.fn(),
  status: vi.fn(),
  balance: vi.fn(),
  connect: vi.fn(),
  revoke: vi.fn(),
  refreshModels: vi.fn(),
  settings: vi.fn(),
}));
const auth = vi.hoisted(() => ({
  useSession: vi.fn(),
  linkSocial: vi.fn(),
}));
const navigate = vi.hoisted(() => vi.fn());
const queryClient = vi.hoisted(() => ({ invalidateQueries: vi.fn(async () => undefined) }));

vi.mock("@rakazo/core", async (original) => ({
  ...(await original<object>()),
  createModelAccountClient: () => client,
}));
vi.mock("@rakazo/ui-web", () => ({
  Button: ({
    children,
    onClick,
    disabled,
  }: {
    children?: ReactNode;
    onClick?: () => void;
    disabled?: boolean;
  }) => (
    <button type="button" onClick={onClick} disabled={disabled}>
      {children}
    </button>
  ),
  SectionHeading: ({ children }: { children?: ReactNode }) => <h2>{children}</h2>,
  Spinner: () => <span aria-hidden />,
  Select: ({ children }: { children?: ReactNode }) => <div>{children}</div>,
  SelectContent: ({ children }: { children?: ReactNode }) => <div>{children}</div>,
  SelectItem: ({ children }: { children?: ReactNode }) => <div>{children}</div>,
  SelectTrigger: ({ children }: { children?: ReactNode }) => <div>{children}</div>,
  SelectValue: () => null,
}));
vi.mock("@tanstack/react-query", () => ({ useQueryClient: () => queryClient }));
vi.mock("react-router-dom", () => ({ useNavigate: () => navigate }));
vi.mock("../lib/auth/auth", () => ({ authClient: auth }));
vi.mock("../pages/model-account/AccountI18n", () => ({
  AccountI18n: ({ children }: { children: ReactNode }) => children,
}));

import { SSO_CALLBACK_PATH } from "../lib/auth/sso-flow";
import { ModelAccount } from "./ModelAccount";

const location = {
  href: "https://app.example.test/app",
  origin: "https://app.example.test",
  hostname: "app.example.test",
  pathname: "/app",
  search: "",
  hash: "",
  assign: vi.fn(),
};
let host: HTMLDivElement;
let root: ReturnType<typeof createRoot>;
let sso: {
  prepare: ReturnType<typeof vi.fn>;
  open: ReturnType<typeof vi.fn>;
  cancel: ReturnType<typeof vi.fn>;
  onComplete: ReturnType<typeof vi.fn>;
};
let popup: { close: ReturnType<typeof vi.fn>; location: { href: string } };

class FakeChannel {
  onmessage: ((event: { data: unknown }) => void) | null = null;
  close = vi.fn();
  constructor(public name: string) {}
}

beforeEach(() => {
  vi.clearAllMocks();
  i18n.load("en", {});
  i18n.activate("en");
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  vi.stubGlobal("location", location);
  vi.stubGlobal("BroadcastChannel", FakeChannel);
  popup = { close: vi.fn(), location: { href: "about:blank" } };
  vi.spyOn(window, "open").mockReturnValue(popup as unknown as Window);
  sso = {
    prepare: vi.fn(async () => ({ nonce: "native", challenge: "challenge" })),
    open: vi.fn(async () => undefined),
    cancel: vi.fn(async () => undefined),
    onComplete: vi.fn(() => () => undefined),
  };
  (window as { rakazoDesktop?: unknown }).rakazoDesktop = { sso };
  auth.useSession.mockReturnValue({ data: { user: { id: "user" } } });
  client.config.mockResolvedValue({ enabled: true, serviceName: "Model service" });
  client.balance.mockResolvedValue({ amount: "1.00", unit: "USD" });
  queryClient.invalidateQueries.mockResolvedValue(undefined);
  host = document.body.appendChild(document.createElement("div"));
  root = createRoot(host);
});

afterEach(async () => {
  if (root) await act(async () => root.unmount());
  host.remove();
  delete (window as { rakazoDesktop?: unknown }).rakazoDesktop;
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

async function render() {
  await act(async () => {
    root.render(<ModelAccount />);
    await flush();
  });
}

const button = (label: string) =>
  [...host.querySelectorAll("button")].find((node) => node.textContent === label);

function expectSessionCallback(url: string) {
  const callback = new URL(url);
  expect(callback.origin).toBe(location.origin);
  expect(callback.pathname).toBe(SSO_CALLBACK_PATH);
  expect(callback.searchParams.get("nonce")).toBeTruthy();
  expect(url).not.toContain("rakazo://sso");
  return callback;
}

it("links identity through the same-origin session callback and treats a URL-less result as success", async () => {
  client.status
    .mockResolvedValueOnce({ enabled: true, connected: false, linked: false })
    .mockResolvedValue({ enabled: true, connected: true, linked: true });
  auth.linkSocial.mockResolvedValue({ data: null, error: null });
  await render();
  await act(async () => {
    button("Continue with SSO")!.click();
    await flush();
  });
  expect(auth.linkSocial).toHaveBeenCalledOnce();
  const request = auth.linkSocial.mock.calls[0]![0];
  expect(request).toMatchObject({ provider: "oidc", disableRedirect: true });
  expect(expectSessionCallback(request.callbackURL).searchParams.get("returnTo")).toBe(
    location.href,
  );
  expect(expectSessionCallback(request.errorCallbackURL).searchParams.get("returnTo")).toBe(
    location.href,
  );
  expect(sso.prepare).not.toHaveBeenCalled();
  expect(sso.open).not.toHaveBeenCalled();
  expect(location.assign).not.toHaveBeenCalled();
  expect(host.querySelector('[role="alert"]')).toBeNull();
  expect(host.textContent).toContain("Connected");
});

it("connects the model account through the same-origin session callback and accepts { connected: true }", async () => {
  client.status
    .mockResolvedValueOnce({ enabled: true, connected: false, linked: true })
    .mockResolvedValue({
      enabled: true,
      connected: true,
      linked: true,
      apiProtocol: "chat-completions",
    });
  client.connect.mockResolvedValue({ connected: true });
  await render();
  await act(async () => {
    button("Agree and authorize")!.click();
    await flush();
  });
  expect(client.connect).toHaveBeenCalledOnce();
  const [callbackURL, signal] = client.connect.mock.calls[0]!;
  const callback = expectSessionCallback(callbackURL);
  expect(callback.searchParams.get("returnTo")).toBe(
    `${location.origin}${location.pathname}?modelAccountAuthorization=1`,
  );
  expect(signal).toBeInstanceOf(AbortSignal);
  expect(sso.prepare).not.toHaveBeenCalled();
  expect(sso.open).not.toHaveBeenCalled();
  expect(location.assign).not.toHaveBeenCalled();
  expect(host.querySelector('[role="alert"]')).toBeNull();
  expect(host.textContent).toContain("Connected");
});

it("keeps authorization available after a failed attempt with a stale connected binding", async () => {
  vi.stubGlobal("location", {
    ...location,
    href: `${location.href}?settings=models&modelAccountError=authorization_required`,
  });
  client.status.mockResolvedValue({ enabled: true, connected: true, linked: true });
  client.connect
    .mockRejectedValueOnce(new Error("unavailable"))
    .mockResolvedValue({ connected: true });
  await render();
  expect(button("Refresh models")).toBeUndefined();
  expect(client.connect).not.toHaveBeenCalled();
  await act(async () => button("Authorize again")!.click());
  expect(client.connect).toHaveBeenCalledOnce();
  expect(host.textContent).toContain("Model account unavailable");
  expect(button("Refresh models")).toBeUndefined();
  await act(async () => button("Authorize again")!.click());
  expect(client.connect).toHaveBeenCalledTimes(2);
  expect(button("Authorize again")).toBeUndefined();
  expect(host.textContent).toContain("Connected");
});
