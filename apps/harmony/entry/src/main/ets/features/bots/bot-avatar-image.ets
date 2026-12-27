// Authenticated server avatar bytes use the same pinned server/session/Space context as RPC.
import { image } from '@kit.ImageKit';
import { captureContext } from '../../net/rpc';
import { getBytes, RPC_TIMEOUT_MS } from '../../net/http';
import { botAvatarImageUrl } from './bot-look-rules';

const MAX_AVATAR_BYTES: number = 4 * 1024 * 1024;

export async function loadServerBotAvatar(path: string): Promise<image.PixelMap> {
  const context = await captureContext();
  const url = botAvatarImageUrl(path, context.apiBase);
  if (!url || url.startsWith('data:image/')) throw new Error('Not a server avatar');
  const response = await getBytes(url, context.headers, RPC_TIMEOUT_MS, MAX_AVATAR_BYTES);
  if (response.status < 200 || response.status >= 300 || response.bytes.byteLength === 0) {
    throw new Error('Could not load avatar');
  }
  const source = image.createImageSource(response.bytes.buffer as ArrayBuffer);
  try {
    return await source.createPixelMap();
  } finally {
    await source.release();
  }
}
