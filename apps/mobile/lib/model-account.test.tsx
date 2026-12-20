// @vitest-environment jsdom
import { useLocalSearchParams } from "expo-router";
import { act } from "react";
import type { Root } from "react-dom/client";
import { createRoot } from "react-dom/client";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { useModelAccount } from "./use-model-account";

const mocks = vi.hoisted(() => ({
  status: vi.fn(),
  connect: vi.fn(),
  balance: vi.fn(),
  openAuthSessionAsync: vi.fn(),
  continueWithSso: vi.fn(),
  t: (text: string) => text,
}));
vi.mock("@rakazo/core", async (original) => ({
  ...(await original<object>()),
  createModelAccountClient: () => ({
    config: async () => ({ enabled: true }),
    status: mocks.status,
    connect: mocks.connect,
    balance: mocks.balance,
  }),
}));
vi.mock("./api/api", () => ({
  authHeaders: async () => ({}),
  currentApiBase: () => "https://app.example.test",
}));
vi.mock("./api/server-headers", () => ({ fetchServer: vi.fn() }));
vi.mock("./auth/sso", () => ({ continueWithSso: mocks.continueWithSso }));
vi.mock("./api/session", () => ({ currentSessionGeneration: () => 1 }));
vi.mock("./i18n/i18n", () => ({ useI18n: () => ({ t: mocks.t }) }));
vi.mock("./platform/app-foreground", () => ({ subscribeAppState: () => () => {} }));
vi.mock("expo-web-browser", () => ({ openAuthSessionAsync: mocks.openAuthSessionAsync }));

let account: ReturnType<typeof useModelAccount>;
function Probe({ onChanged }: { onChanged: () => void }) {
  account = useModelAccount(onChanged);
  return null;
}

let root: Root;
let container: HTMLDivElement;
beforeEach(() => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  vi.clearAllMocks();
  mocks.status.mockResolvedValue({
    enabled: true,
    linked: true,
    connected: false,
    recovery: "authorization_required",
  });
  mocks.balance.mockResolvedValue({ amount: "1.00", unit: "USD" });
  mocks.openAuthSessionAsync.mockResolvedValue({ type: "cancel" });
  container = document.createElement("div");
  document.body.appendChild(container);
  root = createRoot(container);
});
afterEach(async () => {
  await act(async () => root.unmount());
  container.remove();
  vi.unstubAllGlobals();
});

it("refreshes account settings after an uncertain authorization is recovered without opening a browser", async () => {
  mocks.status.mockResolvedValue({
    enabled: true,
    linked: true,
    connected: false,
    recovery: "authorization_unknown",
  });
  const changed = vi.fn();
  await act(async () => root.render(<Probe onChanged={changed} />));
  expect(account.status?.recovery).toBe("authorization_unknown");
  expect(mocks.connect).not.toHaveBeenCalled();
  expect(mocks.openAuthSessionAsync).not.toHaveBeenCalled();
  mocks.status.mockResolvedValue({ enabled: true, linked: true, connected: true });
  await act(async () => account.act("refresh"));
  expect(changed).toHaveBeenCalledOnce();
  expect(mocks.connect).not.toHaveBeenCalled();
  expect(mocks.openAuthSessionAsync).not.toHaveBeenCalled();
});

it("does not open authorization when its request returns after account settings unmount", async () => {
  let resolve!: (value: { connected: boolean; url: string }) => void;
  mocks.connect.mockImplementation(
    () =>
      new Promise((done) => {
        resolve = done;
      }),
  );
  const changed = vi.fn();
  await act(async () => root.render(<Probe onChanged={changed} />));
  await act(async () => {
    void account.act("connect");
  });
  const signal = mocks.connect.mock.calls[0]![1] as AbortSignal;
  await act(async () => root.render(null));
  expect(signal.aborted).toBe(true);
  await act(async () =>
    resolve({ connected: false, url: "https://gateway.example.test/authorize" }),
  );
  expect(mocks.openAuthSessionAsync).not.toHaveBeenCalled();
  expect(changed).not.toHaveBeenCalled();
});

it("links the existing account directly and then offers model authorization", async () => {
  mocks.status.mockResolvedValue({ enabled: true, linked: false, connected: false });
  const changed = vi.fn();
  await act(async () => root.render(<Probe onChanged={changed} />));
  expect(account.status?.linked).toBe(false);
  mocks.continueWithSso.mockResolvedValue(true);
  mocks.status.mockResolvedValue({ enabled: true, linked: true, connected: false });
  await act(async () => account.act("identity"));
  expect(mocks.continueWithSso).toHaveBeenCalledWith("link");
  expect(mocks.connect).not.toHaveBeenCalled();
  expect(changed).toHaveBeenCalledOnce();
  expect(account.status?.connected).toBe(false);
});

it("keeps first authorization focused and shows pending feedback without fetching balance", async () => {
  mocks.status.mockResolvedValue({ enabled: true, linked: true, connected: false });
  let finish!: (value: { connected: boolean }) => void;
  mocks.connect.mockImplementation(
    () =>
      new Promise((resolve) => {
        finish = resolve;
      }),
  );
  const changed = vi.fn();
  await act(async () => root.render(<Probe onChanged={changed} />));
  expect(account.status?.connected).toBe(false);
  expect(mocks.balance).not.toHaveBeenCalled();
  await act(async () => {
    void account.act("connect");
  });
  expect(account.busy).toBe(true);
  expect(mocks.connect).toHaveBeenCalledOnce();
  mocks.status.mockResolvedValue({ enabled: true, linked: true, connected: true });
  await act(async () => finish({ connected: true }));
  expect(changed).toHaveBeenCalledOnce();
  expect(mocks.balance).not.toHaveBeenCalled();
});

it("keeps reauthorization available after a failure or cancellation until it succeeds", async () => {
  vi.mocked(useLocalSearchParams).mockReturnValue({ modelAccountError: "authorization_required" });
  mocks.status.mockResolvedValue({ enabled: true, linked: true, connected: true });
  mocks.connect.mockRejectedValueOnce(new Error("unavailable")).mockResolvedValue({
    connected: false,
    url: "https://gateway.example.test/authorize",
  });
  const changed = vi.fn();
  await act(async () => root.render(<Probe onChanged={changed} />));
  expect(account.status?.recovery).toBe("authorization_required");
  await act(async () => account.act("connect"));
  expect(account.error).toBe("unavailable");
  expect(account.status?.recovery).toBe("authorization_required");
  await act(async () => account.act("connect"));
  expect(changed).not.toHaveBeenCalled();
  expect(account.error).toBe("authorization_required");
  mocks.connect.mockResolvedValue({ connected: true });
  await act(async () => account.act("connect"));
  expect(account.error).toBeUndefined();
  expect(account.status?.recovery).toBeUndefined();
  expect(changed).toHaveBeenCalledOnce();
});
