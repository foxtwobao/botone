// Refcounted install bookkeeping for the consent gate's prompt, kept free of imports so the
// contract test can run it offline (hypium needs a device). The prompt is shared: askOnce is
// stateless and identical for every installer, so a stacked screen (Voice settings over the
// thread) installing and then removing its own copy must not clear the prompt the screen below
// it still relies on. Count live installers; null the gate only when the last remover runs
// (clamped so a stray extra remover cannot go negative). The per-remover flag makes a stray
// second release of the same remover a no-op, keeping the counter balanced.
import type { ConsentPrompt } from "./consent";

let installs = 0;

export function holdConsentPrompt(
  prompt: ConsentPrompt,
  set: (p: ConsentPrompt | null) => void,
): () => void {
  installs += 1;
  set(prompt);
  let released = false;
  return (): void => {
    if (released) {
      return;
    }
    released = true;
    installs -= 1;
    if (installs <= 0) {
      installs = 0;
      set(null);
    }
  };
}
