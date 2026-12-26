import { hilog } from '@kit.PerformanceAnalysisKit';
import { rpc } from '../../net/rpc';
import { decodeArtifact } from '../../contract/decode-artifacts';
import type { ArtifactRef } from '../../net/artifact-cache';
import { sendTarget, threadSendBody } from '../../thread/thread-send';
import type { ImageMarkupModel } from './image-markup-model';
import { t } from '../../i18n/i18n';

/** Server-marks a copy, then replies with original and marked copy; false when closed before send. */
export async function sendImageMarkup(reference: ArtifactRef, model: ImageMarkupModel,
  messageId: string, threadId: string, markedNonce: string, sendNonce: string,
  active: () => boolean): Promise<boolean> {
  const markBody = sendTarget(reference.botId, reference.groupId);
  if (!reference.groupId && threadId) markBody['expectedThreadId'] = threadId;
  markBody['artifactId'] = reference.artifactId;
  markBody['marks'] = model.rpcMarks();
  markBody['clientNonce'] = `${markedNonce}:marked`;
  const marked = decodeArtifact(await rpc('artifacts/markUp', markBody));
  if (marked === null) throw new Error(t('Could not send'));
  if (!active()) {
    const removeBody: Record<string, Object> = {};
    removeBody['artifactId'] = marked.id;
    try {
      await rpc('artifacts/remove', removeBody);
    } catch (err) {
      hilog.warn(0, 'Attachments', 'Could not remove an unsent marked copy');
    }
    return false;
  }
  const text = reference.groupId ? model.message.replaceAll('@', '@\u200b') : model.message;
  const reply = messageId && !messageId.startsWith('progress:') ? messageId : '';
  const body = threadSendBody(reference.botId, reference.groupId, text,
    [reference.artifactId, marked.id], reply, sendNonce, false, '');
  if (!reference.groupId && threadId) body['expectedThreadId'] = threadId;
  await rpc('threads/send', body);
  return true;
}
