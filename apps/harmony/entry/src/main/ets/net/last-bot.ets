// Last opened bot, scoped like Expo's rakazo.last_bot_id record to the server, verified user and
// Space. ThreadPage supplies app.me's server-verified user id; session generations fence late writes.
import { assetGetString, assetPutString, assetRemoveString } from './asset-store';
import { currentSessionGeneration } from './session';

const LAST_BOT_KEY = 'rakazo.last_bot_id';
let writes: Promise<void> = Promise.resolve();

function enqueue(task: () => Promise<void>): Promise<void> {
  const next = writes.then(task, task);
  writes = next.then((): void => undefined, (): void => undefined);
  return next;
}

export async function saveLastBotId(botId: string, spaceId: string, userId: string,
  apiBase: string): Promise<boolean> {
  if (!botId.trim() || !userId.trim()) return false;
  const generation = currentSessionGeneration();
  try {
    await enqueue(async (): Promise<void> => {
      if (generation !== currentSessionGeneration()) return;
      const record: Record<string, Object> = {};
      record['apiBase'] = apiBase;
      record['userId'] = userId;
      record['botId'] = botId;
      record['spaceId'] = spaceId;
      await assetPutString(LAST_BOT_KEY, JSON.stringify(record));
    });
    return generation === currentSessionGeneration();
  } catch (error) {
    return false;
  }
}

export async function loadLastBotId(userId: string, spaceId: string, apiBase: string): Promise<string> {
  const generation = currentSessionGeneration();
  try {
    return await writes.then(async (): Promise<string> => {
      const stored = await assetGetString(LAST_BOT_KEY);
      if (stored === null || generation !== currentSessionGeneration()) return '';
      const record = JSON.parse(stored) as Record<string, Object>;
      const botId = typeof record['botId'] === 'string' ? record['botId'] as string : '';
      if (!botId.trim() || record['apiBase'] !== apiBase || record['userId'] !== userId
        || record['spaceId'] !== spaceId || generation !== currentSessionGeneration()) return '';
      return botId;
    });
  } catch (error) {
    return '';
  }
}

export async function clearLastBot(): Promise<boolean> {
  try {
    await enqueue(async (): Promise<void> => { await assetRemoveString(LAST_BOT_KEY); });
    return true;
  } catch (error) {
    return false;
  }
}
