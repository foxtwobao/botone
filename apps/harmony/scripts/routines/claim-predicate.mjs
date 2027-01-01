// What the "routine email claim and Run now" smoke step waits for. Shared by smoke.mjs and the
// contract test, so a change to the save protocol breaks a test and not only a device run.
// Triggers travel as subscription rows since v0.50; there is no top-level emailSenders any more.

export const CLAIMED_ROUTINE_ID = "market-routine-market-topic-watch-1";
export const CLAIMED_BOT_ID = "market-topic-watch";
export const CLAIMED_ADDRESS = "topic-watch@example.com";

/** True once the bot's address is claimed and the routine saved it as its email trigger. */
export function claimedEmailTriggerSaved(state) {
  const routine = state.routines.find((row) => row.id === CLAIMED_ROUTINE_ID);
  return (
    state.emails[CLAIMED_BOT_ID]?.address === CLAIMED_ADDRESS &&
    routine?.subscriptions.some((row) => row.kind === "email" && row.senders === "owner")
  );
}
