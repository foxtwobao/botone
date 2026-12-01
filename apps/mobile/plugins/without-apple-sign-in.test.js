import { expect, it } from "vitest";
import { removeAppleSignIn } from "./without-apple-sign-in.js";

it("drops the Sign In with Apple entitlement and keeps the rest", () => {
  const entitlements = {
    "com.apple.developer.applesignin": ["Default"],
    "aps-environment": "production",
  };
  expect(removeAppleSignIn(entitlements)).toEqual({ "aps-environment": "production" });
});
