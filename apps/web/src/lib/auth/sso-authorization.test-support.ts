import type { RakazoDesktopSsoResult } from "@rakazo/contracts";
import type { Mock } from "vitest";
import { expect, it, vi } from "vitest";
import { runSsoFlow } from "./browser-sign-in";
import type { Begin, SsoResult } from "./sso-flow";

type Desktop = {
  begin: Begin;
  callback(): string;
  location: { assign: Mock };
};

type SsoFixtures = {
  result: SsoResult;
  desktopWindow(): Desktop & {
    open: Mock;
    popup: { close: Mock };
    channels: { close: Mock }[];
    land(url?: string): void;
  };
  browserDesktop(): Desktop & {
    sso: { prepare: Mock; open: Mock; cancel: Mock };
    reports: { name: string }[];
    listening(): boolean;
    complete(result: RakazoDesktopSsoResult): void;
  };
};

export function testSsoAuthorization({ desktopWindow, browserDesktop, result }: SsoFixtures) {
  it("cancels only the owning authorization when its caller aborts", async () => {
    const { popup, channels, open } = desktopWindow();
    const controller = new AbortController();
    const begin = vi.fn(() => new Promise<never>(() => undefined));
    const flow = runSsoFlow(begin, ["/app"], {
      navigate: false,
      signal: controller.signal,
    });
    controller.abort();
    await expect(flow).resolves.toEqual({ data: null, error: null });
    expect(popup.close).toHaveBeenCalledOnce();
    expect(channels[0]?.close).toHaveBeenCalledOnce();
    await runSsoFlow(begin, ["/app"], { signal: controller.signal });
    expect(open).toHaveBeenCalledOnce();
    expect(begin).toHaveBeenCalledOnce();
  });

  it("does not cancel a newer popup when an earlier caller unmounts", async () => {
    vi.useFakeTimers();
    const { begin, popup, channels, land } = desktopWindow();
    const earlier = new AbortController();
    const first = runSsoFlow(begin, ["/app"], { signal: earlier.signal });
    await vi.advanceTimersByTimeAsync(0);
    const second = runSsoFlow(begin, ["/app"], { navigate: false });
    await first;
    await vi.advanceTimersByTimeAsync(0);
    earlier.abort();
    expect(popup.close).toHaveBeenCalledOnce();
    expect(channels[1]?.close).not.toHaveBeenCalled();
    land();
    await expect(second).resolves.toBe(result);
    expect(vi.getTimerCount()).toBe(0);
  });

  it("reports a popup's recovery error without navigating away from the original page", async () => {
    const fixture = desktopWindow();
    const flow = runSsoFlow(fixture.begin, ["/app"], { navigate: false });
    await Promise.resolve();
    await Promise.resolve();
    fixture.land(`${fixture.callback()}&error=result_unknown`);
    await expect(flow).resolves.toEqual({ data: null, error: { code: "result_unknown" } });
    expect(fixture.location.assign).not.toHaveBeenCalled();
  });

  it("does not start a native desktop sign-in for an already aborted signal", async () => {
    const desktop = browserDesktop();
    const abort = new AbortController();
    abort.abort();

    await expect(runSsoFlow(desktop.begin, ["/app"], { signal: abort.signal })).resolves.toEqual({
      data: null,
      error: null,
    });
    expect(desktop.sso.prepare).not.toHaveBeenCalled();
    expect(desktop.begin).not.toHaveBeenCalled();
    expect(desktop.location.assign).not.toHaveBeenCalled();
  });

  it("cancels a native desktop sign-in when its caller aborts", async () => {
    const desktop = browserDesktop();
    const abort = new AbortController();
    const flow = runSsoFlow(desktop.begin, ["/app"], { signal: abort.signal });
    await vi.waitFor(() => expect(desktop.sso.open).toHaveBeenCalledOnce());

    abort.abort();

    await expect(flow).resolves.toEqual({ data: null, error: null });
    expect(desktop.sso.cancel).toHaveBeenCalledExactlyOnceWith(
      new URL(desktop.callback()).searchParams.get("nonce"),
    );
    expect(desktop.location.assign).not.toHaveBeenCalled();
    expect(desktop.listening()).toBe(false);
    expect(desktop.reports.map((r) => r.name)).toEqual([
      "desktop_sso_started",
      "desktop_sso_cancelled",
    ]);
  });

  it("lands the result of a native desktop sign-in without navigating when navigate is false", async () => {
    const desktop = browserDesktop();
    const flow = runSsoFlow(desktop.begin, ["/app"], { navigate: false });
    await vi.waitFor(() => expect(desktop.sso.open).toHaveBeenCalledOnce());

    desktop.complete({ nonce: "attempt", url: "https://rakazo.example.test/app" });

    await expect(flow).resolves.toBe(result);
    expect(desktop.location.assign).not.toHaveBeenCalled();
    expect(desktop.sso.cancel).toHaveBeenCalledExactlyOnceWith("attempt");
  });

  it("returns a native desktop callback error without navigating when navigate is false", async () => {
    const desktop = browserDesktop();
    const flow = runSsoFlow(desktop.begin, ["/app"], { navigate: false });
    await vi.waitFor(() => expect(desktop.sso.open).toHaveBeenCalledOnce());

    desktop.complete({
      nonce: "attempt",
      url: "https://rakazo.example.test/app?error=access_denied",
      signedIn: false,
    });

    await expect(flow).resolves.toEqual({ data: null, error: { code: "access_denied" } });
    expect(desktop.location.assign).not.toHaveBeenCalled();
    expect(desktop.reports.at(-1)?.name).toBe("desktop_sso_return_failed");
  });

  it("uses the desktop sign-in outcome even when a successful destination already has an error", async () => {
    const desktop = browserDesktop();
    const flow = runSsoFlow(desktop.begin, ["/app"], { navigate: false });
    await vi.waitFor(() => expect(desktop.sso.open).toHaveBeenCalledOnce());
    desktop.complete({
      nonce: "attempt",
      url: "https://rakazo.example.test/app?error=old",
      signedIn: true,
    });
    await expect(flow).resolves.toBe(result);
    expect(desktop.location.assign).not.toHaveBeenCalled();
  });

  it("reports a failed native sign-in without an error code in place", async () => {
    const desktop = browserDesktop();
    const flow = runSsoFlow(desktop.begin, ["/app"], { navigate: false });
    await vi.waitFor(() => expect(desktop.sso.open).toHaveBeenCalledOnce());
    desktop.complete({ nonce: "attempt", url: "https://rakazo.example.test/app", signedIn: false });
    await expect(flow).resolves.toEqual({ data: null, error: { code: "unavailable" } });
    expect(desktop.location.assign).not.toHaveBeenCalled();
  });
}
