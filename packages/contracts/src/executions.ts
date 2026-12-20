import { oc } from "@orpc/contract";
import { z } from "zod";
import { hostExecutionContract } from "./host-executions.js";
import { Id } from "./ids.js";

export * from "./host-computer-tools.js";
export * from "./host-executions.js";

export const ExecutionModelsSchema = z
  .array(z.object({ id: z.string().min(1).max(256), label: z.string().min(1).max(100) }))
  .max(500);

const ExecutionProfileSchema = z.object({
  id: z.string(),
  revision: z.number().int().positive(),
  label: z.string(),
  engineVersion: z.string(),
  defaultModel: z.string().optional(),
  models: ExecutionModelsSchema.optional(),
  status: z.enum([
    "missing",
    "unsupported",
    "unauthenticated",
    "unverified",
    "unavailable",
    "stopped",
    "ready",
  ]),
});
// Only the service transport carries admission data. The client receives ExecutionProfileSchema.
const serviceId = z.string().min(1).max(256);
export const ExecutionServiceProfileSchema = ExecutionProfileSchema.extend({
  id: serviceId,
  spaceId: serviceId,
  userIds: z.array(serviceId).max(1000),
  computerId: serviceId,
  label: z.string().min(1).max(100),
  engineVersion: z.string().min(1).max(100),
  defaultModel: serviceId.optional(),
});
export type ExecutionServiceProfile = z.infer<typeof ExecutionServiceProfileSchema>;

export const ExecutionConnectionSchema = z.object({
  id: Id,
  computerId: Id,
  label: z.string(),
  online: z.boolean(),
  profiles: z.array(ExecutionProfileSchema),
});
export const BotExecutionSchema = z.object({
  connectionId: Id,
  profileId: z.string().min(1).max(256),
  revision: z.number().int().positive(),
  model: z.string().trim().min(1).max(256).nullable(),
});
export type BotExecutionConfiguration = z.infer<typeof BotExecutionSchema>;
export type ExecutionConnectionView = z.infer<typeof ExecutionConnectionSchema>;
export const executionContract = {
  host: hostExecutionContract,
  list: oc.input(z.object({ botId: Id.optional() })).output(z.array(ExecutionConnectionSchema)),
  revoke: oc.input(z.object({ id: Id })).output(z.object({ ok: z.literal(true) })),
  get: oc.input(z.object({ botId: Id })).output(BotExecutionSchema.nullable()),
  configure: oc
    .input(
      z.object({
        botId: Id,
        configuration: BotExecutionSchema.nullable(),
        stopActiveRuns: z.boolean().optional(),
      }),
    )
    .output(z.object({ ok: z.literal(true) })),
};
