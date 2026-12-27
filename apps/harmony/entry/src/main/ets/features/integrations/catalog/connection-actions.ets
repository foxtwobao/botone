// Best-effort onboarding notification after a catalog connection succeeds. Connection success is
// already committed; a missing last bot, a stale page visit or a failed notification cannot undo it.
import type { ConnectionCatalogItemView } from '../../../contract/decode-integrations';
import type { IntegrationSend } from './integration-transport';

export type LastBotLoader = () => Promise<string>;
export type ConnectionVisitCheck = () => boolean;

function catalogAppConnectedInput(botId: string, item: ConnectionCatalogItemView,
  organizationConnectionId: string): Record<string, Object> {
  const input: Record<string, Object> = {};
  input['botId'] = botId;
  input['provider'] = item.slug;
  input['connectorId'] = item.connectorId;
  if (organizationConnectionId) input['organizationConnectionId'] = organizationConnectionId;
  return input;
}

export async function notifyCatalogAppConnected(send: IntegrationSend, loadLastBot: LastBotLoader,
  item: ConnectionCatalogItemView, organizationConnectionId: string,
  isCurrent: ConnectionVisitCheck, focused: ConnectionVisitCheck): Promise<boolean> {
  try {
    const botId = await loadLastBot();
    if (!botId || !isCurrent() || !focused()) return false;
    await send('onboarding/appConnected', catalogAppConnectedInput(botId, item, organizationConnectionId));
    return true;
  } catch (error) {
    return false;
  }
}
