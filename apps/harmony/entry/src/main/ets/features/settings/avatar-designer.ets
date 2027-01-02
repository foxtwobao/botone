// B10: the custom bot style (mobile general.tsx with core avatars/avatar-designer.ts).
// "Custom…" creates a designer bot for the Space and opens its chat with the request typed.
import { rpc } from '../../net/rpc';
import { RpcError } from '../../net/errors';
import { decodeBot } from '../../contract/decode';
import { decodeAvatarGeneration } from '../../contract/decode-settings';
import type { AvatarGenerationView } from '../../contract/decode-settings';
import { newClientNonce } from '../../thread/thread-send';

/** i18n avatar-set-request.prompt.ts, keyed by its message; a contract test keeps it equal. */
export const AVATAR_SET_REQUEST = 'Make a matching set of profile pictures for every other bot in this '
  + 'space. Ask me what style I\'d like first. Then make one picture per bot, all at once, and show me '
  + 'the set. Once I\'m happy, set each one as that bot\'s picture. Keep them here so I can swap one '
  + 'later.';

/** A designer needs images to be available; a server that limits it says so (contracts). */
export function canCreateAvatarDesigner(generation: AvatarGenerationView | null): boolean {
  return generation !== null && generation.available && generation.canCreateDesigner;
}

/** Whether the member's bots can make images, asked for the Space the account has selected. */
export async function avatarGeneration(): Promise<AvatarGenerationView | null> {
  return decodeAvatarGeneration(await rpc('botAvatars/generation', {}));
}

export interface DesignerBotView {
  id: string;
  name: string;
}

/** Creates the designer bot. A retry sends the same request id, so it gets the same bot back. */
export async function createAvatarDesigner(requestId: string): Promise<DesignerBotView> {
  const input: Record<string, Object> = {};
  input['requestId'] = requestId;
  const bot = decodeBot(await rpc('botAvatars/createDesigner', input));
  if (bot === null) {
    throw new RpcError('Unexpected response from the server');
  }
  const designer: DesignerBotView = { id: bot.id, name: bot.name };
  return designer;
}

export function newAvatarRequestId(): string {
  return newClientNonce();
}

/** contracts BotAvatarSetSchema.options, in the order the picker lists them. */
export const BOT_AVATAR_SETS: string[] = ['organic', 'graphic', 'matte', 'birds', 'rakazo'];
