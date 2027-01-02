import { createStreamingRedactor, redactSecrets, sanitizeUtf16ForJson } from "@rakazo/core";
import type { Run } from "@rakazo/db";
import { settingsTarget } from "@rakazo/db";
import type { NativeExecutionEvent, NativeExecutionFrame } from "@rakazo/native-runtime/types";
import { loadPurchaseRedactions } from "../payments/purchase-service.js";
import type { ExecutorDeps } from "../runs/executor/executor-deps.js";
import {
  loadCommandVariables,
  loadLoginPasswordRedactions,
  loadRunCodeRedactions,
  loadRunLoginRedactions,
} from "../secrets/bot-secrets.js";

/** Native execution can produce text before any platform tool assembles the run. */
export async function nativeRedactions(deps: ExecutorDeps, run: Run) {
  const { prisma, secretStore } = deps;
  const { userId, spaceId, botId } = run;
  const vault = await settingsTarget(prisma, run, "credentials");
  const scope = { userId, spaceId, botId, vault };
  const [commands, logins, purchases, runLogins, codes] = await Promise.all([
    loadCommandVariables(prisma, secretStore, scope),
    loadLoginPasswordRedactions(prisma, secretStore, scope),
    deps.paymentWallet ? loadPurchaseRedactions(deps, run) : [],
    loadRunLoginRedactions(prisma, secretStore, run, run.id),
    loadRunCodeRedactions(prisma, secretStore, run, run.id),
  ]);
  return [...commands.redactions, ...logins, ...purchases, ...runLogins, ...codes];
}

/** Keep the last original sequence on each batch. Never combine replay with new progress. */
export function* outputFrames(frames: NativeExecutionFrame[], acknowledged: number) {
  for (let i = 0; i < frames.length; i++) {
    const frame = frames[i]!;
    if (frame.event.type !== "text") {
      yield { ...frame, firstSequence: frame.sequence };
      continue;
    }
    let text = frame.event.text;
    let sequence = frame.sequence;
    while (i + 1 < frames.length && sequence !== acknowledged) {
      const next = frames[i + 1]!;
      if (
        next.event.type !== "text" ||
        next.sequence !== sequence + 1 ||
        text.length + next.event.text.length > 64 * 1024
      )
        break;
      text += next.event.text;
      sequence = next.sequence;
      i++;
    }
    yield { firstSequence: frame.sequence, sequence, event: { type: "text" as const, text } };
  }
}

export type OutputState = ReturnType<ReturnType<typeof createStreamingRedactor>["snapshot"]>;

export function terminalType({ type }: NativeExecutionEvent) {
  return type === "completed" || type === "failed" || type === "cancelled" ? type : undefined;
}

export function nativeOutput(secrets: string[], initial = "", state?: OutputState, appended = "") {
  let redactor = createStreamingRedactor(secrets, state);
  let count = secrets.length;
  // compat-shim(after v0.50.0) A running desktop may have only the unfiltered prefix.
  let replace = (!state && !!initial) || !!appended;
  let text = state ? initial : redactor.push(initial);
  if (appended) text += redactor.push(appended);
  function matcher() {
    // Platform tools can register new values. Keep the unmatched suffix across that boundary.
    if (count !== secrets.length) {
      redactor = createStreamingRedactor(secrets, redactor.snapshot());
      count = secrets.length;
    }
    return redactor;
  }
  return {
    progress(event: NativeExecutionEvent) {
      if (event.type !== "text" && !terminalType(event)) return;
      const value = event.type === "text" ? matcher().push(event.text) : matcher().finish();
      if (!value && !replace) return;
      const first = !text || replace;
      text += value;
      replace = false;
      return first ? { text, streaming: true } : { delta: value, streaming: true };
    },
    // End this sync. Save both the resumable matcher and the safe tail for a lease timeout.
    checkpoint() {
      const state = matcher().snapshot();
      return { text, state, tail: redactor.finish() };
    },
    reply() {
      text += matcher().finish();
      return sanitizeUtf16ForJson(redactSecrets(text, secrets));
    },
  };
}
