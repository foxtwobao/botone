// The consent prompt hold refcount, replayed from the real ArkTS source so the issue #73
// regression (a stacked screen's remover clearing the gate the screen below still relies on)
// is checked offline on every push (hypium needs a device). The one type-only import is
// replaced with an empty shape; nothing else in the file is ArkTS-specific.
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { pathToFileURL } from "node:url";
import { afterAll, expect, it } from "vitest";
import type * as consentHold from "../entry/src/main/ets/net/consent-hold.ets";

const directory = mkdtempSync(path.join(tmpdir(), "harmony-consent-hold-"));
afterAll(() => rmSync(directory, { force: true, recursive: true }));

const source = readFileSync(
  new URL("../entry/src/main/ets/net/consent-hold.ets", import.meta.url),
  "utf8",
);
const stripped = source.replace(
  'import type { ConsentPrompt } from "./consent";',
  "type ConsentPrompt = unknown;",
);
if (stripped === source) throw new Error("consent-hold.ets no longer imports ConsentPrompt as expected");
writeFileSync(path.join(directory, "consent-hold.ts"), stripped);
const hold: typeof consentHold = await import(
  pathToFileURL(path.join(directory, "consent-hold.ts")).href
);

// A fake prompt: never actually called by holdConsentPrompt, only passed through to set.
const prompt: unknown = async () => true;
const recorder = () => {
  const calls: (unknown)[] = [];
  return {
    set: (p: unknown): void => {
      calls.push(p);
    },
    calls,
  };
};

it("keeps the gate installed while another holder is still live", () => {
  const first = recorder();
  const second = recorder();
  const removeFirst = hold.holdConsentPrompt(prompt, first.set);
  const removeSecond = hold.holdConsentPrompt(prompt, second.set);
  removeFirst();
  // The stacked screen released its copy; the screen below must still hold the gate.
  expect(second.calls).toEqual([prompt]);
  expect(first.calls).toEqual([prompt]);
  removeSecond();
  expect(second.calls).toEqual([prompt, null]);
});

it("clears the gate when the last holder releases", () => {
  const recorder1 = recorder();
  const remove = hold.holdConsentPrompt(prompt, recorder1.set);
  expect(recorder1.calls).toEqual([prompt]);
  remove();
  expect(recorder1.calls).toEqual([prompt, null]);
});

it("treats a stray second release of the same remover as a no-op", () => {
  const recorder1 = recorder();
  const remove = hold.holdConsentPrompt(prompt, recorder1.set);
  remove();
  remove();
  expect(recorder1.calls).toEqual([prompt, null]);
  // The counter must still be balanced: a fresh hold and release behaves like the first.
  const recorder2 = recorder();
  const remove2 = hold.holdConsentPrompt(prompt, recorder2.set);
  expect(recorder2.calls).toEqual([prompt]);
  remove2();
  expect(recorder2.calls).toEqual([prompt, null]);
});

it("returns to a clean state after a balanced up/down cycle", () => {
  const a = recorder();
  const b = recorder();
  const removeA = hold.holdConsentPrompt(prompt, a.set);
  const removeB = hold.holdConsentPrompt(prompt, b.set);
  removeA();
  removeB();
  expect(b.calls).toEqual([prompt, null]);
  expect(a.calls).toEqual([prompt]);
  // Counter is back to zero: a fresh hold/release nulls exactly once.
  const fresh = recorder();
  const removeFresh = hold.holdConsentPrompt(prompt, fresh.set);
  removeFresh();
  expect(fresh.calls).toEqual([prompt, null]);
});
