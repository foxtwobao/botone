// The members screen's lifetime as a pure state machine, so its session-expiry behaviour replays
// offline. A read or a share is admitted only by a ticket taken in the current session; the page
// clears everything and leaves as soon as the session it opened under is gone.

export interface MemberSessionState {
  /** Session generation the screen opened under; -1 before it opens. */
  generation: number;
  /** Requests and shares still allowed to land; 0 once the screen is closing. */
  epoch: number;
  /** True once the session that opened the screen is gone. */
  ended: boolean;
}

export function openMemberSession(generation: number): MemberSessionState {
  const state: MemberSessionState = { generation: generation, epoch: 1, ended: false };
  return state;
}

/** Ends the session; repeated calls change nothing. */
export function endMemberSession(state: MemberSessionState): MemberSessionState {
  const next: MemberSessionState = { generation: state.generation, epoch: 0, ended: true };
  return next;
}

/** Ends the session when the screen is still open under another generation. */
export function memberSessionChanged(state: MemberSessionState, current: number): MemberSessionState {
  if (state.generation !== current) return endMemberSession(state);
  return state;
}

/** Takes a ticket for one request or share; null once the session ended. */
export function memberSessionTicket(state: MemberSessionState, current: number): number | null {
  if (state.ended || state.generation !== current || state.epoch === 0) return null;
  return state.epoch;
}

/** Whether an answer may still land: its ticket is the live one, taken in the live session. */
export function memberSessionAccepts(state: MemberSessionState, current: number, ticket: number): boolean {
  return !state.ended && state.generation === current && state.epoch === ticket;
}
