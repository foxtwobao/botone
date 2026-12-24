import { z } from "zod";
import { isLoopbackHost } from "./clients/network-host.js";
import { ThinkingLevelSchema } from "./ids.js";
import {
  DEFAULT_MODEL_CONTEXT_WINDOW,
  DEFAULT_MODEL_MAX_TOKENS,
  ModelSettingsSaveSchema,
  ModelSettingsSchema,
  modelOutputLeavesInputRoom,
} from "./models/model-connections.js";

const link = z.url().refine((value) => {
  const url = new URL(value);
  return url.protocol === "https:" && !url.username && !url.password;
});

// Connect URLs allow HTTPS, loopback HTTP, or HTTP on the current page's host;
// the server separately restricts which development hosts may generate plain HTTP.
export function isModelAccountConnectLink(value: string, pageHostname?: string): boolean {
  const url = new URL(value);
  if (url.username || url.password) return false;
  if (url.protocol === "https:") return true;
  return (
    url.protocol === "http:" &&
    (isLoopbackHost(url.hostname) ||
      (pageHostname !== undefined && url.hostname.toLowerCase() === pageHostname.toLowerCase()))
  );
}

const connectLink = z
  .url()
  .refine((value) =>
    isModelAccountConnectLink(
      value,
      (globalThis as { location?: { hostname?: string } }).location?.hostname,
    ),
  );
export const accountNavigationSchema = z.object({
  cookieName: z.string(),
  defaults: z.object({ homeUrl: link, rechargeUrl: link }),
  channels: z
    .array(z.object({ channel: z.string(), homeUrl: link, rechargeUrl: link }))
    .default([]),
  productHosts: z.array(z.string()).default([]),
});
export const modelAccountConfigSchema = z.discriminatedUnion("enabled", [
  z.object({ enabled: z.literal(false), modelAccountOnly: z.boolean().optional() }),
  z.object({
    enabled: z.literal(true),
    modelAccountOnly: z.boolean().optional(),
    serviceName: z.string().trim().min(1).max(80).optional(),
    navigation: accountNavigationSchema.optional(),
  }),
]);
export const modelAccountStatusSchema = z.object({
  enabled: z.boolean(),
  connected: z.boolean(),
  credentialId: z.string().optional(),
  linked: z.boolean().optional(),
  apiProtocol: z.enum(["chat-completions", "responses"]).optional(),
  recovery: z
    .enum([
      "authorization_required",
      "authorization_pending",
      "authorization_unknown",
      "revocation_unknown",
    ])
    .optional(),
});
export const modelAccountBalanceSchema = z.object({
  amount: z.string().regex(/^-?\d+\.\d{2}$/),
  unit: z.enum(["USD", "CNY", "QUOTA"]),
});
export const modelAccountConnectSchema = z.object({
  connected: z.boolean(),
  url: connectLink.optional(),
});
export type ModelAccountConfig = z.infer<typeof modelAccountConfigSchema>;
export type ModelAccountStatus = z.infer<typeof modelAccountStatusSchema>;

export const modelAccountErrorCodeSchema = z.enum([
  "link_required",
  "authorization_required",
  "result_unknown",
  "login_required",
  "forbidden",
  "disabled",
  "unavailable",
]);
export type ModelAccountErrorCode = z.infer<typeof modelAccountErrorCodeSchema>;

export const modelAccountLimitsSchema = z
  .strictObject({
    // Omitted by older clients. Null restores the connection default.
    reasoning: ModelSettingsSchema.shape.reasoning.nullable(),
    // The level a model thinks at when nobody picks one. Omitted leaves it alone, null follows
    // the connection, and it wins over the boolean an older client sends.
    thinkingLevel: ThinkingLevelSchema.nullable().optional(),
    contextWindow: ModelSettingsSchema.shape.contextWindow,
    maxTokens: ModelSettingsSchema.shape.maxTokens,
  })
  .refine((limits) =>
    modelOutputLeavesInputRoom(
      limits.maxTokens ?? DEFAULT_MODEL_MAX_TOKENS,
      limits.contextWindow ?? DEFAULT_MODEL_CONTEXT_WINDOW,
    ),
  );
export type ModelAccountLimits = z.infer<typeof modelAccountLimitsSchema>;
export const modelAccountSettingsSchema = z.union([
  z.strictObject({ apiProtocol: z.enum(["chat-completions", "responses"]) }),
  z.strictObject({
    credentialId: ModelSettingsSaveSchema.shape.credentialId,
    modelId: ModelSettingsSaveSchema.shape.modelId,
    limits: modelAccountLimitsSchema,
  }),
]);
