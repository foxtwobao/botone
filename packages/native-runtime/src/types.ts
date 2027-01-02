export interface NativeExecutionScope {
  spaceId: string;
  userId: string;
  botId: string;
  threadId: string;
  computerId: string;
  profileId: string;
  revision: number;
}

interface NativeSessionRef {
  id: string;
  engineVersion: string;
}

export type NativeInteraction = {
  id: string;
  kind: "permission" | "question";
  title: string;
  detail?: string;
  actions: Array<{ id: string; label: string }>;
};

export type NativeExecutionEvent =
  | { type: "text"; text: string }
  | { type: "session"; session: NativeSessionRef }
  | {
      type: "operation";
      id: string;
      name: string;
      status: "running" | "completed" | "failed";
      detail?: string;
    }
  | { type: "interaction"; request: NativeInteraction }
  | { type: "interaction_closed"; id: string; status: "delivered" | "expired" }
  | {
      type: "usage";
      scope?: "run" | "session";
      inputTokens: number | null;
      outputTokens: number | null;
      costUsd: number | null;
    }
  | { type: "completed" }
  | { type: "cancelled" }
  | { type: "failed"; code: string };

export interface NativeExecutionFrame {
  sequence: number;
  event: NativeExecutionEvent;
}

export interface NativeExecutionStart {
  runId: string;
  scope: NativeExecutionScope;
  fence: number;
  leaseExpiresAt: string;
  prompt: string;
  instructions: string;
  /** Visible context not yet included in the bound native session. */
  context?: Array<{ role: "user" | "assistant" | "system"; content: string }>;
  session?: NativeSessionRef;
  model?: string;
}

export interface NativeExecutionSnapshot {
  generation: string;
  state: "running" | "completed" | "cancelled" | "failed";
  frames: NativeExecutionFrame[];
  nextSequence: number;
}

export interface NativeExecutionControl {
  runId: string;
  scope: NativeExecutionScope;
  fence: number;
  generation: string;
}
