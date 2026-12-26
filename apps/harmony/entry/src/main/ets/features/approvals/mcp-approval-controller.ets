// MCP assignment decisions use their own RPCs, not threads/answer. Local terminal state bridges the
// short interval before the thread stream delivers the persisted block status.
export interface McpApprovalState {
  localStatus: string;
  pending: boolean;
  error: string;
}

export type McpApprovalSend = (action: string, input: Record<string, Object>) => Promise<void>;

export function mcpAssignmentInput(botId: string, serverId: string, threadId: string,
  messageId: string): Record<string, Object> {
  const input: Record<string, Object> = {};
  input['botId'] = botId;
  input['serverId'] = serverId;
  if (threadId) input['threadId'] = threadId;
  if (messageId) input['messageId'] = messageId;
  return input;
}

export function mcpOAuthBeginInput(botId: string, serverId: string, threadId: string, messageId: string,
  endpoint: string): Record<string, Object> {
  const input: Record<string, Object> = {};
  input['serverId'] = serverId;
  input['client'] = 'mobile';
  input['botId'] = botId;
  if (endpoint) input['expectedEndpoint'] = endpoint;
  if (threadId && messageId) {
    const card: Record<string, Object> = {};
    card['botId'] = botId;
    card['threadId'] = threadId;
    card['messageId'] = messageId;
    input['card'] = card;
  }
  return input;
}

export class McpApprovalController {
  private send: McpApprovalSend;
  private generation: number = 0;
  private state: McpApprovalState = { localStatus: 'pending', pending: false, error: '' };
  private listeners: Set<() => void> = new Set<() => void>();

  constructor(send: McpApprovalSend) {
    this.send = send;
  }

  snapshot(): McpApprovalState {
    return this.state;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  private publish(localStatus: string, pending: boolean, error: string): void {
    this.state = { localStatus: localStatus, pending: pending, error: error };
    for (const listener of this.listeners) listener();
  }

  status(serverStatus: string): string {
    return serverStatus && serverStatus !== 'pending' ? serverStatus : this.state.localStatus;
  }

  /** A terminal card can become pending again when its assignment is removed on the server. */
  sync(serverStatus: string): void {
    if (serverStatus && serverStatus !== 'pending') return;
    if (this.state.localStatus === 'connected' || this.state.localStatus === 'dismissed') {
      this.publish('pending', false, '');
    }
  }

  async submit(action: string, input: Record<string, Object>): Promise<boolean> {
    if (this.state.pending || this.state.localStatus !== 'pending'
      || (action !== 'approve' && action !== 'dismiss')) return false;
    const generation = this.generation;
    this.publish('pending', true, '');
    try {
      await this.send(action, input);
      if (generation !== this.generation) return false;
      this.publish(action === 'approve' ? 'connected' : 'dismissed', false, '');
      return true;
    } catch (error) {
      if (generation !== this.generation) return false;
      this.publish('pending', false, error instanceof Error ? error.message : 'Could not complete action');
      return false;
    }
  }

  /** Leaving the card fences a late decision response from restoring a terminal local override. */
  cancel(): void {
    this.generation += 1;
    this.publish('pending', false, '');
  }
}
