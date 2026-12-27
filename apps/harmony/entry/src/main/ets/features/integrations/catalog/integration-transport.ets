// Space-pinned integration RPC transport. A route can act in a supplied Space without changing
// the app's selected Space or leaking that selection into another request.
import { captureContext, rpc } from '../../../net/rpc';

export type IntegrationSend = (procedure: string, input: Record<string, Object>, timeoutMs?: number) => Promise<Object>;

export function integrationSender(spaceId: string): IntegrationSend {
  return async (procedure: string, input: Record<string, Object>, timeoutMs?: number): Promise<Object> => {
    const context = await captureContext(spaceId || null);
    return rpc(procedure, input, { context: context, timeoutMs: timeoutMs });
  };
}
