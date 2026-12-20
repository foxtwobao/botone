import { isDesktopPlainHttpHost, normalizeServerUrl } from "@rakazo/contracts/network-host";
import { t } from "../i18n.js";

/** Build-time HTTP exceptions allow connections, never proxy credentials. */
export function refusePlainHttpHeaders(url: string, headers: Record<string, string>): boolean {
  return (
    Object.keys(headers).length > 0 &&
    url.startsWith("http://") &&
    isDesktopPlainHttpHost(new URL(url).hostname)
  );
}

export function tunnelProbeError(rawUrl: string, headers: Record<string, string>) {
  const url = normalizeServerUrl(rawUrl);
  if (url && refusePlainHttpHeaders(url, headers)) {
    return t(
      "Enter a valid server address. Public servers require HTTPS; a new local instance must use localhost.",
    );
  }
}
