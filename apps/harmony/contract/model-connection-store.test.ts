import { mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { StarterCreditRecoveryInput } from "@rakazo/contracts";
import { deferred } from "@rakazo/core/test-async";
import { afterAll, describe, expect, it } from "vitest";
import type { ModelCatalogEntryView } from "../entry/src/main/ets/contract/decode.ets";
import type { ModelCredentialView } from "../entry/src/main/ets/contract/decode-models.ets";
import type * as connectionsPort from "../entry/src/main/ets/stores/model-connections-store.ets";
import type * as oauthPort from "../entry/src/main/ets/stores/model-oauth-store.ets";

const appRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const storesDir = path.join(appRoot, "entry/src/main/ets/stores");
const outDir = mkdtempSync(path.join(realpathSync(tmpdir()), "harmony-model-connection-store-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));

writeFileSync(
  path.join(outDir, "dependencies.ts"),
  `export const control: { handler: (proc: string, body: Record<string, Object>) => Promise<Object> } = {
  handler: async () => ({}),
};
export function rpc(proc: string, body: Record<string, Object>): Promise<Object> {
  return control.handler(proc, body);
}
export async function captureContext(): Promise<Object> { return {}; }
export class RpcError extends Error {}
export function errorText(_error: Error | null, fallback: string): string { return fallback; }
export function isServerUnreachable(): boolean { return false; }
export class RequestCancellation { cancel(): void {} }
export const decodeMe = (value: Object): Object => value;
export const decodeModelCatalog = (value: Object): Object => value;
export const decodeCliProbe = (value: Object): Object => value;
export const decodeDisconnectPreview = (value: Object): Object => value;
export const decodeModelCredential = (value: Object): Object => value;
export const decodeModelCredentials = (value: Object): Object => value;
export const decodeModelProbe = (value: Object): Object => value;
export const decodeOAuthBegin = (value: Object): Object => value;
export const decodeOAuthCompletion = (value: Object): Object => value;
export const queryCache = { invalidate: (_key: string): void => {} };
export function connectionFormModelId(input): string { return input.current || input.catalog[0]?.id || ''; }
export function connectableProviders(): Object[] { return []; }
export function modelLabelFor(): string { return ''; }
export const OPENAI_COMPATIBLE_PROVIDER_ID = 'openai-compatible';
export const MODEL_CONNECT_TIMEOUT_MS = 60_000;
export function dataRetentionDirty(): boolean { return false; }
export function modelRoutingDirty(): boolean { return false; }
export function modelRoutingReady(): boolean { return true; }
export function modelConnectRequest(input) {
  return { status: 'ready', activeModelId: input.selected.id, input: {
    provider: input.selected.provider, label: input.selected.providerName ?? input.selected.provider,
    makeDefault: input.makeDefault, scope: input.scope, credentialId: input.credentialId,
    modelId: input.form.modelId || input.selected.id, apiKey: input.form.apiKey,
    thinkingLevel: input.form.thinkingLevel ?? null,
  } };
}
export function normalizeOpenAiCompatibleBaseUrl(url: string) { return { ok: true, url }; }
export function modelHeadersInput(): Object | null { return null; }
export function sanitizeConnectionError(_error: string, fallback: string): string { return fallback; }
export function validHeaderRows(): boolean { return true; }
export function compatibleModelLabel(_labels: Object, id: string): string { return id; }
export function compatibleModelRows(): string[] { return []; }
export function filterCompatibleModels(rows: string[]): string[] { return rows; }
export function sameCompatibleModelEndpoint(left: string, right: string): boolean { return left === right; }
export function savedCompatibleModelIds(): string[] { return []; }
export function toggleEnabledModelId(ids: string[]): string[] { return ids; }
export function clampCatalogThinkingLevel(level: string | null): string | null { return level; }
export const modelOAuthStore = {
  pending: false,
  cancel: (_reason?: string): void => {},
  clearError: (): void => {},
  start: async (): Promise<boolean> => false,
  submitCode: async (): Promise<void> => {},
};
export const t = (msgid: string): string => msgid;
`,
);

function transformStore(name: string, imports: string): void {
  const source = readFileSync(path.join(storesDir, `${name}.ets`), "utf8");
  const transformed = source
    .replace(/^import (?!type\b)[\s\S]*?from ['"][^'"]+['"];\n/gm, "")
    .replace("@ObservedV2\n", "")
    .replaceAll("@Trace ", "");
  if (transformed === source) throw new Error(`${name} imports were not transformed`);
  writeFileSync(path.join(outDir, `${name}.ts`), `${imports}\n${transformed}`);
}

transformStore(
  "model-connections-store",
  `import { rpc, captureContext, RpcError, errorText, RequestCancellation, decodeMe,
    decodeModelCatalog, decodeCliProbe, decodeDisconnectPreview, decodeModelCredential,
    decodeModelCredentials, decodeModelProbe, queryCache, connectionFormModelId,
    connectableProviders, modelLabelFor, OPENAI_COMPATIBLE_PROVIDER_ID, dataRetentionDirty,
    MODEL_CONNECT_TIMEOUT_MS, modelConnectRequest, modelRoutingDirty, modelRoutingReady,
    normalizeOpenAiCompatibleBaseUrl, modelHeadersInput, sanitizeConnectionError, validHeaderRows,
    compatibleModelLabel, compatibleModelRows, filterCompatibleModels, sameCompatibleModelEndpoint,
    savedCompatibleModelIds, toggleEnabledModelId, clampCatalogThinkingLevel, modelOAuthStore, t
    } from './dependencies.ts';`,
);
transformStore(
  "model-oauth-store",
  `import { rpc, captureContext, RpcError, errorText, isServerUnreachable, RequestCancellation,
    decodeModelCredential, decodeOAuthBegin, decodeOAuthCompletion, t, clampCatalogThinkingLevel
    } from './dependencies.ts';`,
);
const { ModelConnectionsStore } = (await import(
  pathToFileURL(path.join(outDir, "model-connections-store.ts")).href
)) as typeof connectionsPort;
const { ModelOAuthStore } = (await import(
  pathToFileURL(path.join(outDir, "model-oauth-store.ts")).href
)) as typeof oauthPort;
const dependencies = (await import(pathToFileURL(path.join(outDir, "dependencies.ts")).href)) as {
  control: { handler: (proc: string, body: Record<string, unknown>) => Promise<unknown> };
  RpcError: new (message: string) => Error;
};

function credential(id: string): ModelCredentialView {
  return { id, provider: "p", label: id, hasKey: true, modelId: "m", baseUrl: null };
}

function catalogEntry(): ModelCatalogEntryView {
  return {
    provider: "p",
    id: "m",
    label: "Model",
    providerName: "Provider",
    recommended: true,
    auth: "api-key",
    placeholder: false,
  };
}

describe("Harmony model connection sessions", () => {
  it("keeps a new connect pending and error-free when the old disconnect settles", async () => {
    const oldDisconnect = deferred<object>();
    const newConnect = deferred<object>();
    dependencies.control.handler = (proc) => {
      if (proc === "models/disconnect") return oldDisconnect.promise;
      if (proc === "models/connect") return newConnect.promise;
      throw new Error(`Unexpected ${proc}`);
    };
    const store = new ModelConnectionsStore();
    store.catalog = [catalogEntry()];
    store.credentials = [credential("old")];
    store.beginRequest({
      provider: "p",
      credentialId: "old",
      makeDefault: false,
      scope: "account",
    });
    const disconnect = store.disconnect();
    expect(store.pending).toBe("disconnect");

    store.cancelInFlight();
    store.beginRequest({
      provider: "p",
      credentialId: null,
      makeDefault: false,
      scope: "account",
      returnOnSaved: true,
    });
    store.apiKey = "new-secret";
    const connect = store.connect();
    await Promise.resolve();
    expect(store.pending).toBe("connect");

    oldDisconnect.reject(new dependencies.RpcError("Old disconnect failed"));
    expect(await disconnect).toBe(false);
    expect(store.pending).toBe("connect");
    expect(store.error).toBe("");

    newConnect.resolve(credential("new"));
    expect(await connect).toBe(true);
    expect(store.pending).toBe("");
    expect(store.error).toBe("");
    expect(store.credentialId).toBe("new");
    expect(store.returnOnSaved).toBe(true);
  });
});

describe("Harmony OAuth compatibility", () => {
  it("omits the optional beginOAuth surface from the actual request", async () => {
    let request: Record<string, unknown> = {};
    dependencies.control.handler = async (proc, body) => {
      if (proc !== "models/beginOAuth") throw new Error(`Unexpected ${proc}`);
      request = { ...body };
      return {
        loginId: "login",
        provider: "p",
        verificationUri: "https://example.com/sign-in",
        expiresInSeconds: 60,
        mode: "auth-url",
      };
    };
    const store = new ModelOAuthStore();
    expect(
      await store.start({
        provider: "p",
        modelId: "m",
        label: "Provider",
        thinkingLevel: null,
        makeDefault: false,
        scope: "account",
        credentialId: null,
        onSaved: async () => {},
      }),
    ).toBe(true);
    expect(request).toMatchObject({ provider: "p", modelId: "m", codePage: true });
    expect(request).not.toHaveProperty("surface");
  });

  it("does not send a starter-credit shown event the old schema must reject", () => {
    expect(StarterCreditRecoveryInput.safeParse({ step: "shown" }).success).toBe(false);
    expect(
      StarterCreditRecoveryInput.safeParse({ step: "shown", surface: "harmony" }).success,
    ).toBe(false);
    const page = readFileSync(
      path.join(appRoot, "entry/src/main/ets/features/models/ModelConnectionPage.ets"),
      "utf8",
    );
    expect(page).not.toContain("analytics/starterCreditRecovery");
    expect(page).toContain("recoverStarterCredits");
  });
});
