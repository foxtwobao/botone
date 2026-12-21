import { normalizeHost } from "@rakazo/contracts/network-host";

/**
 * Host suffixes a deployment may reach with an API key over plain HTTP: the operator's own
 * machine exposed through a tunnel domain, with the self-hosted stack and its model gateway
 * behind the same tunnel, from `RAKAZO_OPENAI_COMPAT_PLAIN_HTTP_HOSTS` (comma-separated dot
 * suffixes such as `.example-tunnel.net`). Read at call time so tests can stub the env.
 * Empty by default, so deployments keep the HTTPS rule for keyed endpoints.
 */
export function openAiCompatPlainHttpHostSuffixes(
  env: NodeJS.ProcessEnv = process.env,
): readonly string[] {
  return (env.RAKAZO_OPENAI_COMPAT_PLAIN_HTTP_HOSTS ?? "")
    .split(",")
    .map((entry) => entry.trim().toLowerCase())
    .filter((entry) => entry.startsWith(".") && entry.length > 1);
}

/** Whether a hostname may carry an API key over plain HTTP as a listed tunnel host. */
export function isAllowedPlainHttpTunnelHost(
  hostname: string,
  env: NodeJS.ProcessEnv = process.env,
): boolean {
  const host = normalizeHost(hostname);
  return openAiCompatPlainHttpHostSuffixes(env).some((suffix) => host.endsWith(suffix));
}
