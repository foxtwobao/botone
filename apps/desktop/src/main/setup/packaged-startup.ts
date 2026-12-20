import { normalizeServerUrl } from "@rakazo/contracts/network-host";
import { readPackagedServer } from "./packaged-server.js";
import type { StartupTarget } from "./setup-config.js";
import { resolveStartupTarget } from "./setup-config.js";
import { savedStartupTarget } from "./setup-store.js";

export type PackagedTarget =
  | StartupTarget
  | { kind: "app"; url: string; source: "default" | "fixed" };

export function packagedTarget(appPath: string, target = resolveStartupTarget({})): PackagedTarget {
  const { defaultServerUrl, startAtDefaultServer } = readPackagedServer(appPath);
  if (!startAtDefaultServer) {
    // Only a first launch may use the default. An unreadable setup still needs repair.
    if (defaultServerUrl === undefined || target.kind !== "app" || target.source !== "cloud")
      return target;
  }
  const url = typeof defaultServerUrl === "string" ? normalizeServerUrl(defaultServerUrl) : null;
  if (startAtDefaultServer) {
    if (!url?.startsWith("https://"))
      throw new Error("The desktop release requires a packaged HTTPS server.");
    return { kind: "app", url, source: "fixed" };
  }
  return url === null ? { kind: "setup" } : { kind: "app", url, source: "default" };
}

export async function resolvePackagedStartupTarget(
  appPath: string,
  userDataDir: string,
  input: Parameters<typeof savedStartupTarget>[1],
): Promise<PackagedTarget> {
  const target = await savedStartupTarget(userDataDir, input);
  if (input.forceSetup || (target.kind === "app" && target.source === "env")) return target;
  return packagedTarget(appPath, target);
}
