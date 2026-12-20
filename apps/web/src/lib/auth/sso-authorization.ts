import type { SsoResult } from "./sso-flow";

export type SsoOptions = { navigate?: boolean; signal?: AbortSignal };

/** Account authorization stays on the current page. A successful destination may already carry an error. */
export function finishSso(
  result: SsoResult,
  page: URL,
  failed: boolean,
  options: SsoOptions,
): SsoResult {
  if (options.navigate !== false) window.location.assign(page.href);
  else if (failed)
    return { data: null, error: { code: page.searchParams.get("error") ?? "unavailable" } };
  return result;
}
