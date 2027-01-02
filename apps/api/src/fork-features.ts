import type { ArtifactStore, BillingProvider } from "@rakazo/adapter-kit";
import type { ServerFoundation } from "@rakazo/adapters";
import type { Auth } from "@rakazo/auth";
import type { Hono } from "hono";
import { createConnectedApps } from "./connected-apps.js";
import type { AppEnv } from "./env.js";
import { loadEnv, withEnvOverrides } from "./env.js";
import type { ModelAccountEnv } from "./model-account-env.js";
import { loadModelAccountEnv } from "./model-account-env.js";
import { createModelAccountFeature } from "./model-account-setup.js";
import type { PeripheralBridgeRuntime } from "./peripheral/peripheral-setup.js";
import { loadPeripheralBridge } from "./peripheral/peripheral-setup.js";
import type { RouterDeps } from "./router.js";

export function loadForkEnv(
  overrides: Partial<AppEnv & ModelAccountEnv> = {},
): AppEnv & ModelAccountEnv {
  return { ...loadModelAccountEnv(), ...withEnvOverrides(loadEnv(process.env), overrides) };
}

/**
 * What this fork adds to the API process, the account model and the connected applications,
 * in the few calls `app.ts` has room for.
 */
export async function startForkFeatures(
  {
    foundation,
    artifacts,
    env,
    billingOverride,
  }: {
    foundation: Pick<ServerFoundation, "prisma" | "events">;
    artifacts: ArtifactStore;
    env: AppEnv & ModelAccountEnv;
    billingOverride?: BillingProvider | undefined;
  },
  getAuth: () => Auth,
) {
  const { prisma, events } = foundation;
  const peripheral = loadPeripheralBridge(process.env);
  const modelAccount = createModelAccountFeature(env, billingOverride);
  const connectedApps = await createConnectedApps({ prisma, artifacts, events, env }, getAuth);
  return {
    connectors: connectedApps.connectors,
    afterRpc: connectedApps.afterRpc,
    /** The fork's routes; the applications start once the app can serve them. */
    mount(app: Hono, deps: RouterDeps, runtime: PeripheralBridgeRuntime) {
      modelAccount.mount(app, deps);
      peripheral?.mount(app, deps, {
        ...runtime,
        issuer: env.oidc?.issuer,
        connection: modelAccount.connection,
      });
      connectedApps.mount(app);
      connectedApps.start();
    },
    stop: () => connectedApps.stop(),
  };
}
