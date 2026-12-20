import path from "node:path";
import type { Hono } from "hono";
import { dataDir } from "./context.js";
import { managedContainer } from "./identity.js";

const executionEnvKeys = new Set([
  "HOME",
  "LANG",
  "LC_ALL",
  "DISPLAY",
  "LD_PRELOAD",
  "NSS_WRAPPER_PASSWD",
  "NSS_WRAPPER_GROUP",
  "DBUS_SESSION_BUS_ADDRESS",
  "XAUTHORITY",
  "HTTP_PROXY",
  "HTTPS_PROXY",
  "NO_PROXY",
  "http_proxy",
  "https_proxy",
  "no_proxy",
]);

function executionComputer(
  { container, info }: Awaited<ReturnType<typeof managedContainer>>,
  homeKey: string,
) {
  const env: Record<string, string> = {};
  for (const entry of info.Config.Env ?? []) {
    const index = entry.indexOf("=");
    if (index < 1) continue;
    const key = entry.slice(0, index);
    if (executionEnvKeys.has(key) || key.startsWith("XDG_")) env[key] = entry.slice(index + 1);
  }
  const user = info.Config.User;
  if (
    !/^\d+:\d+$/.test(user) ||
    user.split(":").some((value) => Number(value) === 0) ||
    !env.HOME ||
    info.HostConfig.Privileged ||
    [info.HostConfig.NetworkMode, info.HostConfig.PidMode].includes("host")
  )
    throw new Error("unsafe_execution_computer");
  env.PATH = `${env.HOME}/.local/bin:/usr/local/bin:/usr/bin:/bin`;
  const workspace = `${env.HOME}/shared`;
  return {
    container,
    homeKey,
    env,
    user,
    workspace,
    running: Boolean(info.State.Running),
    revision: info.Image,
  };
}

/** Existing /computers/* middleware authenticates this route before any lazy runtime is loaded. */
export function registerNativeExecution(app: Hono) {
  let closing = false;
  let runtime: Promise<Awaited<ReturnType<typeof load>>> | undefined;
  const load = async () => {
    const { createComputerExecutionRuntime } = await import("@rakazo/native-runtime");
    return createComputerExecutionRuntime(path.join(dataDir, "native-execution"));
  };
  app.all("/computers/:id/execution/:action", async (c) => {
    c.header("cache-control", "no-store");
    if (closing) return c.body(null, 503);
    if (c.req.header("origin")) return c.body(null, 403);
    const homeKey = c.req.header("x-rakazo-bot-id");
    const spaceId = c.req.header("x-rakazo-space-id");
    if (!homeKey || !spaceId) return c.body(null, 403);
    try {
      // Validate the container before creating persistent execution state.
      const managed = await managedContainer(c.req.param("id"), homeKey, spaceId);
      const header = c.req.header("x-execution-scope");
      if (!header || header.length > 4096) return c.body(null, 403);
      const scope = JSON.parse(Buffer.from(header, "base64url").toString("utf8"));
      if (scope.spaceId !== spaceId) return c.body(null, 403);
      const action = c.req.param("action");
      if (
        (action === "describe" && c.req.method !== "GET") ||
        (action !== "describe" && c.req.method !== "POST")
      )
        return c.body(null, 405);
      if (c.req.method === "POST" && !c.req.raw.body) return c.body(null, 400);
      const body = c.req.method === "POST" ? await c.req.json() : undefined;
      if (closing) return c.body(null, 503);
      runtime ??= load();
      const result = await (await runtime).handle(
        action,
        body,
        scope,
        () => executionComputer(managed, homeKey),
        c.req.header("x-execution-service-id"),
      );
      return c.json(result);
    } catch {
      return c.json({ error: "Execution request rejected" }, 409);
    }
  });
  return async () => {
    closing = true;
    if (runtime) await (await runtime).close();
  };
}
