// Live adapter for the computer update store. Every request is pinned to the selected Space at call time.
import { RpcError } from '../../net/errors';
import { integrationSender } from '../integrations/catalog/integration-transport';
import { currentSpaceSelectionGeneration, subscribeSpaceSelection } from '../../net/session';
import { isRetryableError, retryDelayMs } from '../../net/retry';
import { computerTargetBody } from './computer-rules';
import { decodeComputerUpdate, decodeComputerUpdates } from './computer-settings-rules';
import type { ComputerUpdateView } from './computer-settings-rules';
import { ComputerUpdatesStore } from './computer-updates';

function asRpcError(error: Error): RpcError {
  return error instanceof RpcError ? error as RpcError : new RpcError(error.message);
}

function target(id: string): Record<string, Object> {
  const body: Record<string, Object> = {};
  body['id'] = id;
  return body;
}

export const computerUpdates: ComputerUpdatesStore = new ComputerUpdatesStore({
  list: async (): Promise<ComputerUpdateView[]> => {
    const selection = currentSpaceSelectionGeneration();
    try {
      const decoded = decodeComputerUpdates(await integrationSender('')('computer/updates', {}));
      if (decoded === null) throw new Error('Unexpected response from the server');
      return decoded;
    } catch (err) {
      const error = err instanceof Error ? err as Error : new Error(String(err));
      // A 401 sent before a Space switch belongs to the old Space, not a lost session.
      if (asRpcError(error).status === 401 && selection !== currentSpaceSelectionGeneration()) {
        throw new Error('Space changed');
      }
      throw error;
    }
  },
  start: async (botId: string, action: string): Promise<ComputerUpdateView> => {
    const decoded = decodeComputerUpdate(await integrationSender('')(`computer/${action}`, computerTargetBody(botId)));
    if (decoded === null) throw new Error('Unexpected response from the server');
    return decoded;
  },
  dismiss: async (id: string): Promise<Object> => integrationSender('')('computer/dismissUpdate', target(id)),
  onSpaceChange: subscribeSpaceSelection,
  now: (): number => Date.now(),
  retryable: (error: Error): boolean => isRetryableError(asRpcError(error)),
  retryDelay: (error: Error, fallback: number): number => retryDelayMs(asRpcError(error), fallback, Math.random()),
});
