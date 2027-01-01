import type { AuthEnv } from "./index.js";

/**
 * The only header Better Auth reads a client IP from. The API sets it from the socket peer and its
 * trusted proxies and drops any client-supplied copy, so a caller cannot choose its own address.
 */
export const CLIENT_IP_HEADER = "x-rakazo-client-ip";

/** Only a development proxy may route callbacks through a configured tunnel or native API host. */
export function authCallbackRouting({ baseURL, webOrigin, apiUrl, extraOrigins }: AuthEnv) {
  const ipAddress = { ipAddressHeaders: [CLIENT_IP_HEADER] };
  if (process.env.NODE_ENV !== "development" || !extraOrigins?.length) {
    return { baseURL, advanced: { ipAddress, trustedProxyHeaders: false } };
  }
  const allowedHosts = [baseURL, webOrigin, ...(apiUrl ? [apiUrl] : []), ...extraOrigins].map(
    (origin) => new URL(origin).host,
  );
  return {
    baseURL: { allowedHosts, fallback: baseURL },
    advanced: { ipAddress, trustedProxyHeaders: true },
  };
}
