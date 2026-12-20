import type { AuthEnv } from "./index.js";

/** Only a development proxy may route callbacks through a configured tunnel or native API host. */
export function authCallbackRouting({ baseURL, webOrigin, apiUrl, extraOrigins }: AuthEnv) {
  if (process.env.NODE_ENV !== "development" || !extraOrigins?.length) {
    return { baseURL, trustedProxyHeaders: false };
  }
  const allowedHosts = [baseURL, webOrigin, apiUrl, ...extraOrigins].map(
    (origin) => new URL(origin).host,
  );
  return { baseURL: { allowedHosts, fallback: baseURL }, trustedProxyHeaders: true };
}
