// Owner-scoped, ephemeral navigation requests. Callbacks stay in memory like Expo's picker stores;
// only opaque request ids cross NavDestination parameters, never model secrets or raw route state.
import type { ModelRoleChoice } from '../../contract/decode-models';
import type { ChatModelChoice } from './chat/chat-model-rules';

export interface ModelPickerSelection {
  close: boolean;
  connectionRequestId?: string;
}

export interface ModelPickerRequest {
  title: string;
  selectedKey: string;
  choices: ChatModelChoice[];
  connectChoices?: ChatModelChoice[];
  connectionNotice?: string;
  emptyMessage?: string;
  providerLabel?: string;
  onSelect: (choice: ChatModelChoice) => ModelPickerSelection;
}

export interface ModelConnectionRequest {
  provider: string;
  credentialId: string | null;
  makeDefault: boolean;
  scope: string;
  spaceId?: string;
  auth?: string;
  baseUrl?: string;
  returnOnSaved?: boolean;
  /** Returns a narrowed picker to open after connecting a role slot, or an empty string to go back. */
  onConnected?: (choice: ModelRoleChoice) => Promise<string>;
}

let nextPickerId: number = 0;
let nextConnectionId: number = 0;
const pickerRequests: Map<string, ModelPickerRequest> = new Map<string, ModelPickerRequest>();
const connectionRequests: Map<string, ModelConnectionRequest> = new Map<string, ModelConnectionRequest>();

export function openModelPicker(request: ModelPickerRequest): string {
  const id = String(++nextPickerId);
  pickerRequests.set(id, request);
  return id;
}

export function modelPickerRequest(id: string): ModelPickerRequest | undefined {
  return pickerRequests.get(id);
}

export function closeModelPicker(id: string): void {
  pickerRequests.delete(id);
}

export function openModelConnection(request: ModelConnectionRequest): string {
  const id = String(++nextConnectionId);
  connectionRequests.set(id, request);
  return id;
}

export function modelConnectionRequest(id: string): ModelConnectionRequest | undefined {
  return connectionRequests.get(id);
}

export function closeModelConnection(id: string): void {
  connectionRequests.delete(id);
}
