// One read-only decision for the thread's rows and their event callbacks. Cards that own an RPC
// also receive the route's flag; these gates are the callback-level backstop.
export interface ThreadInteractionState {
  canReply: boolean;
  canAnswer: boolean;
  canRetry: boolean;
}

export function threadInteractions(readOnly: boolean, sendPending: boolean): ThreadInteractionState {
  return { canReply: !readOnly && !sendPending, canAnswer: !readOnly, canRetry: !readOnly };
}

export function runThreadWrite(readOnly: boolean, action: () => void): void {
  if (!readOnly) action();
}

export async function answerThreadWrite(readOnly: boolean, action: () => Promise<boolean>): Promise<boolean> {
  if (readOnly) return false;
  return await action();
}
