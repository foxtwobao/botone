// The computer card's actions sit below the chat viewport whenever the soft keyboard is up (the
// smoke's own send leaves it open), and rows outside the viewport are not reported at all, so the
// step scrolls the chat itself. Those swipes must start above the composer: a fixed start lands on
// the keyboard, moves nothing and types into the draft, which is how the card step used to time
// out (the failing screens carried the digits the dead swipes had typed).
import { describe, expect, it } from "vitest";
import { chatSwipeRange } from "../scripts/computers/smoke-b08a.mjs";

const node = (id: string, top: number, bottom: number) => ({
  id,
  bounds: [48, top, 1272, bottom],
});

// Both dumps measured on the emulator: the composer row's top edge, and the header actions' bottom.
const keyboardUpLayout = [node("thread-attach", 1116, 1254), node("thread-actions", 141, 273)];
const keyboardDownLayout = [node("thread-attach", 1984, 2112), node("thread-actions", 141, 273)];

describe("chat swipe geometry", () => {
  it("starts above the composer while the keyboard keeps the viewport short", () => {
    const [startY, endY] = chatSwipeRange(keyboardUpLayout);
    expect(startY).toBeLessThan(1116);
    expect(startY).toBeGreaterThan(273);
    // The chat scrolls up: the finger starts low and ends high.
    expect(endY).toBeLessThan(startY);
  });

  it("still starts above the composer when the keyboard is folded", () => {
    const [startY, endY] = chatSwipeRange(keyboardDownLayout);
    expect(startY).toBeLessThan(1984);
    expect(startY).toBeGreaterThan(273);
    expect(endY).toBeLessThan(startY);
  });

  it("falls back to the previous fixed range without the anchors", () => {
    expect(chatSwipeRange([])).toEqual([1450, 650]);
  });
});
