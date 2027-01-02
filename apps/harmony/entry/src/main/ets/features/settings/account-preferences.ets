// B10: the account's own settings (preferences/update). A save answers with the account as the
// server stored it, and that answer replaces the signed-in account every screen reads, so a
// switch keeps its value even if a later read fails.
import { rpc } from '../../net/rpc';
import type { RpcContext, RpcOptions } from '../../net/rpc';
import { RpcError } from '../../net/errors';
import { decodeMe } from '../../contract/decode';
import type { MeView } from '../../contract/decode';
import { currentSessionGeneration } from '../../net/session';
import { app } from '../../app/app-state';

/** Makes a decoded account the signed-in one, unless the session changed while it was read. */
function adopt(me: MeView | null, generation: number): MeView | null {
  if (me === null) {
    throw new RpcError('Unexpected response from the server');
  }
  if (generation === currentSessionGeneration() && app.me !== null) {
    app.me = me;
  }
  return me;
}

/** Sends one preferences/update input and adopts the account it answers with. */
export async function updateAccountPreferences(input: Record<string, Object>,
  context: RpcContext | undefined = undefined): Promise<MeView | null> {
  const generation: number = currentSessionGeneration();
  const options: RpcOptions | undefined = context === undefined ? undefined : { context: context };
  const value: Object = await rpc('preferences/update', input, options);
  return adopt(decodeMe(value), generation);
}

/** Reads the account again, so a change made elsewhere shows on the next visit (mobile account.tsx). */
export async function refreshAccount(): Promise<void> {
  const generation: number = currentSessionGeneration();
  adopt(decodeMe(await rpc('me', {})), generation);
}

/** One chat preference of the account: shortReplies, streamReplies, notificationSounds, ... */
export function chatPreferenceInput(key: string, value: boolean): Record<string, Object> {
  const patch: Record<string, Object> = {};
  patch[key] = value;
  const body: Record<string, Object> = {};
  body['chatPreferences'] = patch;
  return body;
}
