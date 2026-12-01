import { describe, expect, it } from "vitest";
import { IN_APP_PAYMENTS } from "./store-payments";

describe("store payments", () => {
  it("offers no purchase in store builds", () => {
    expect(IN_APP_PAYMENTS).toBe(false);
  });
});
