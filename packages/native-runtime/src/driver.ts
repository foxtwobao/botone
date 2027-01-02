import type { NativeExecutionEvent, NativeExecutionStart } from "./types.js";

export interface HarnessProcess {
  workspace: string;
  /** A native tool-sandbox label used by a platform's descendant owner. */
  hostPermissions?: { id: string; directory: string; allow: string; deny: string };
  /** Available independently of which computer the local Codex process can access. */
  platformTool?: (id: string, name: string, input: unknown) => Promise<string>;
  /** A host-owned tool boundary. Engines translate it; they never receive server credentials. */
  externalTools?: {
    permissions: string;
    specs: {
      name: string;
      label?: string;
      description: string;
      inputSchema: unknown;
      requiresApproval: boolean;
    }[];
    invoke(id: string, name: string, input: unknown): Promise<string>;
  };
  /** UTF-8 decoded incrementally by the transport. */
  onLine(listener: (line: string) => void): void;
  onExit(listener: (code?: number | null) => void): void;
  write(frame: unknown): Promise<void>;
  /** Resolves only after the process and its descendants have exited. */
  stop(): Promise<void>;
}

export interface HarnessDriver {
  start(request: NativeExecutionStart): Promise<void>;
  respond(id: string, answer: string): Promise<boolean>;
  cancel(): Promise<void>;
}

export type HarnessDriverFactory = (
  process: HarnessProcess,
  version: string,
  emit: (event: NativeExecutionEvent) => void,
) => HarnessDriver;

export const record = (value: unknown): Record<string, unknown> =>
  value && typeof value === "object" && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : {};

export const text = (value: unknown): string => (typeof value === "string" ? value : "");

export function initialPrompt(request: NativeExecutionStart) {
  return [
    request.session ? "" : request.instructions,
    request.context?.map((message) => `${message.role}: ${message.content}`).join("\n\n"),
    request.prompt,
  ]
    .filter(Boolean)
    .join("\n\n");
}
