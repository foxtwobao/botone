import { describe, expect, it } from "vitest";
import { navigation } from "./computer-port-loader";

describe("Harmony debug smoke navigation", () => {
  it("accepts the Want bridge only in a debug signed-in session", () => {
    expect(navigation.smokeNavigationEnabled(true, "me")).toBe(true);
    expect(navigation.smokeNavigationEnabled(false, "me")).toBe(false);
    expect(navigation.smokeNavigationEnabled(true, "signIn")).toBe(false);
    expect(navigation.smokeNavigationEnabled(true, "loading")).toBe(false);
    expect(navigation.smokeNavigationEnabled(false, "signIn")).toBe(false);
  });

  it("drops pending navigation on sign-out instead of replaying it after login", () => {
    const pending = new navigation.SmokeNavigationPending();
    pending.set();
    expect(pending.take(false)).toBe(false);
    expect(pending.take(true)).toBe(false);

    pending.set();
    expect(pending.take(true)).toBe(true);
    expect(pending.take(true)).toBe(false);
  });

  it("clears pending navigation explicitly when the session phase changes", () => {
    const pending = new navigation.SmokeNavigationPending();
    pending.set();
    pending.clear();
    expect(pending.take(true)).toBe(false);
  });
});
