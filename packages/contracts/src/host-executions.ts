import { oc } from "@orpc/contract";
import { z } from "zod";
import { HostComputerCallSchema } from "./host-computer-tools.js";
import { Id } from "./ids.js";

const Key = z.string().min(1).max(256);
const HostEventSchema = z.discriminatedUnion("type", [
  z.object({ type: z.literal("text"), text: z.string().max(262144) }),
  z.object({
    type: z.literal("operation"),
    id: Key,
    name: Key,
    status: z.enum(["running", "completed", "failed"]),
    detail: z.string().max(16384).optional(),
  }),
  z.object({ type: z.literal("session"), session: z.object({ id: Key, engineVersion: Key }) }),
  z.object({
    type: z.literal("interaction"),
    request: z.object({
      id: Key,
      kind: z.enum(["permission", "question"]),
      title: z.string().max(16384),
      detail: z.string().max(32768).optional(),
      actions: z.array(z.object({ id: Key, label: z.string().max(1000) })).max(50),
    }),
  }),
  z.object({
    type: z.literal("interaction_closed"),
    id: Key,
    status: z.enum(["delivered", "expired"]),
  }),
  z.object({
    type: z.literal("usage"),
    scope: z.enum(["run", "session"]).optional(),
    inputTokens: z.number().nonnegative().nullable(),
    outputTokens: z.number().nonnegative().nullable(),
    costUsd: z.number().nonnegative().nullable(),
  }),
  z.object({ type: z.literal("completed") }),
  z.object({ type: z.literal("cancelled") }),
  z.object({ type: z.literal("failed"), code: Key }),
]);
const HostFrameSchema = z.object({
  sequence: z.number().int().positive(),
  event: HostEventSchema,
});
export type HostFrame = z.infer<typeof HostFrameSchema>;
const HostGrantSchema = z.object({ runId: Id, token: z.string().min(32).max(256) });
export type HostGrant = z.infer<typeof HostGrantSchema>;
// Older servers require a top-level botId. They must reject a thread-bound send
// instead of dropping its thread fields and posting the text to the shared chat.
const hostChat = z.object({
  botId: Id.max(256),
  expectedThreadId: Id.max(256),
  sideThreadId: Id.max(256).optional(),
});
const HostStartSchema = z.object({
  chat: hostChat,
  text: z.string().trim().min(1).max(100000),
  clientNonce: Key,
  token: z.string().min(32).max(256),
  installationId: Key,
  profileId: Key,
  revision: z.number().int().positive(),
  platformTools: z.literal(true).optional(),
  engineVersion: Key,
  target: z.enum(["workspace", "computer"]),
  model: Key.optional(),
});
export type HostStart = z.infer<typeof HostStartSchema>;
export const HostDispatchSchema = z.object({
  platformTools: z.literal(true).optional(),
  instructions: z.string(),
  context: z.array(
    z.object({ role: z.enum(["user", "assistant", "system"]), content: z.string() }),
  ),
  session: z.object({ id: Key, engineVersion: Key }).optional(),
});
const platformInput = z.object({
  resumeApproval: Key.optional(),
  input: z.record(z.string(), z.unknown()),
});
export const HostPlatformCallSchema = z.discriminatedUnion("name", [
  platformInput.extend({ name: z.literal("find_tool") }),
  platformInput.extend({ name: z.literal("use_tool") }),
]);
export type HostPlatformCall = z.infer<typeof HostPlatformCallSchema>;
export const hostExecutionContract = {
  tool: oc
    .input(
      HostGrantSchema.extend({
        id: Key,
        call: z.union([HostComputerCallSchema, HostPlatformCallSchema]),
      }),
    )
    .output(z.object({ result: z.string(), pendingApproval: Key.optional() })),
  start: oc.input(HostStartSchema).output(
    HostGrantSchema.extend({
      taskId: Id,
      seq: z.number().int(),
      threadId: Id,
      userId: Id,
      spaceId: Id,
      generation: Key,
      leaseExpiresAt: z.string(),
      cursor: z.number().int(),
      parent: z.object({ threadId: Id, cursor: z.number().int() }).optional(),
      stopped: z.boolean(),
    }).extend(HostDispatchSchema.shape),
  ),
  sync: oc.input(HostGrantSchema.extend({ frames: z.array(HostFrameSchema).max(128) })).output(
    z.object({
      after: z.number().int(),
      leaseExpiresAt: z.string(),
      stopped: z.boolean(),
      answers: z.array(z.object({ requestId: Key, answer: z.string() })),
    }),
  ),
  answer: oc
    .input(HostGrantSchema.extend({ messageId: Id, answer: z.string().min(1).max(16384) }))
    .output(z.object({ ok: z.boolean() })),
};

export interface DesktopHostProfile {
  id: string;
  label: string;
  models?: { id: string; label: string }[];
  modelsUnavailable?: true;
  status: "ready" | "missing" | "unsupported" | "unauthenticated";
}
export interface DesktopHostSelection {
  profileId: string;
  target: "workspace" | "computer";
  workspace: string;
  model?: string;
}

const hostBot = z.strictObject({ botId: Key, spaceId: Key });
export const hostIpcSchemas = {
  profiles: hostBot.pick({ spaceId: true }),
  selection: hostBot,
  configure: hostBot.extend({
    profileId: z.string().max(256).nullable(),
    target: HostStartSchema.shape.target.optional(),
    model: z.string().trim().min(1).max(256).nullable().optional(),
  }),
  send: hostBot.extend({ ...hostChat.shape, text: HostStartSchema.shape.text, clientNonce: Key }),
  ownsRun: z.strictObject({ runId: Key }),
  answer: z.strictObject({ runId: Key, messageId: Key, answer: z.string().min(1).max(16_384) }),
  // Only an explicit agent change in settings stops all of this bot's threads.
  stop: hostBot.extend({ expectedThreadId: hostChat.shape.expectedThreadId.nullable() }),
  disconnect: z.strictObject({}),
} satisfies Record<keyof DesktopHostBridge, z.ZodType>;

export type HostIpcInput<Method extends keyof typeof hostIpcSchemas> = z.infer<
  (typeof hostIpcSchemas)[Method]
>;

export interface DesktopHostBridge {
  profiles(input: HostIpcInput<"profiles">): Promise<DesktopHostProfile[]>;
  selection(input: HostIpcInput<"selection">): Promise<DesktopHostSelection | null>;
  configure(input: HostIpcInput<"configure">): Promise<DesktopHostSelection | null>;
  send(input: HostIpcInput<"send">): Promise<{ runId: string; taskId: string; seq: number }>;
  ownsRun(input: HostIpcInput<"ownsRun">): Promise<boolean>;
  answer(input: HostIpcInput<"answer">): Promise<boolean>;
  stop(input: HostIpcInput<"stop">): Promise<void>;
  disconnect(input?: Record<string, never>): Promise<void>;
}
