// Localized disconnect consequences, ported from @rakazo/i18n/model-disconnect.
import { t } from '../../../i18n/i18n';
import type { ModelDisconnectPreviewView } from '../../../contract/decode-models';

export function modelDisconnectWarning(preview: ModelDisconnectPreviewView | null): string {
  if (preview === null) return '';
  const parts: string[] = [];
  if (preview.mainModel && preview.otherChoice) {
    parts.push(t('Reconnecting will not restore the main model choice or other choices that use this connection.'));
  } else if (preview.mainModel) {
    parts.push(t('Reconnecting will not restore the main model choice that uses this connection.'));
  } else if (preview.otherChoice) {
    parts.push(t('Reconnecting will not restore saved model choices that use this connection.'));
  }
  if (preview.usedBy.length > 0) {
    const names = preview.usedBy.join(', ');
    const more = preview.usedByTotal - preview.usedBy.length;
    if (more > 0) {
      const values: Record<string, string | number> = {};
      values['names'] = names;
      values['more'] = more;
      parts.push(t('{names} and {more} more may stop until you reconnect.', values));
    } else {
      const values: Record<string, string | number> = {};
      values['names'] = names;
      parts.push(t('{names} may stop until you reconnect.', values));
    }
  } else if (preview.usedByTotal > 0) {
    parts.push(t('Bots and routines that rely on this connection may stop.'));
  }
  return parts.join(' ');
}
