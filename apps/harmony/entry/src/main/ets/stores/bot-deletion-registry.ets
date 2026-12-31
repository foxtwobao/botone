// Account-scoped bot deletions shared by bot profiles and the archive. Space switches keep the
// registration; a session change drops it so no deletion can leak into the next account.
import { currentSessionGeneration, subscribeSession } from '../net/session';
import type { ArchivedDeletionView } from '../features/archived/archived-rules';

const registrations: Map<number, ArchivedDeletionView> = new Map<number, ArchivedDeletionView>();
const listeners: Set<() => void> = new Set<() => void>();
let account = currentSessionGeneration();
let nextRegistration = 0;
const latestBySpace: Map<string, number> = new Map();

function notify(): void {
  for (const listener of listeners) listener();
}

subscribeSession((): void => {
  account = currentSessionGeneration();
  latestBySpace.clear();
  if (registrations.size === 0) return;
  registrations.clear();
  notify();
});

/** A confirmation must account for deletes that started and finished while it was open. */
export function botDeletionRevision(spaceId: string): number {
  return spaceId ? Math.max(latestBySpace.get(spaceId) ?? 0, latestBySpace.get('') ?? 0) : nextRegistration;
}

/** Registers one in-flight delete. The returned finisher is idempotent and must run in finally. */
export function beginBotDeletion(botId: string, spaceId: string): () => void {
  const generation = currentSessionGeneration();
  if (account !== generation) {
    account = generation;
    latestBySpace.clear();
    registrations.clear();
  }
  const registration = ++nextRegistration;
  latestBySpace.set(spaceId, registration);
  registrations.set(registration, { botId: botId, spaceId: spaceId });
  notify();
  let active = true;
  return (): void => {
    if (!active) return;
    active = false;
    if (account !== generation) return;
    if (registrations.delete(registration)) notify();
  };
}

/** A stable-by-content snapshot for restore blockers; duplicate callers share one bot id. */
export function pendingBotDeletions(): ArchivedDeletionView[] {
  const snapshot: ArchivedDeletionView[] = [];
  for (const deletion of registrations.values()) {
    if (!snapshot.some((entry: ArchivedDeletionView): boolean => entry.botId === deletion.botId)) {
      snapshot.push(deletion);
    }
  }
  return snapshot;
}

export function isBotDeletionPending(botId: string): boolean {
  for (const deletion of registrations.values()) {
    if (deletion.botId === botId) return true;
  }
  return false;
}

export function subscribeBotDeletion(listener: () => void): () => void {
  listeners.add(listener);
  return (): void => { listeners.delete(listener); };
}
