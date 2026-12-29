// Real RPC and screen-probe adapters for ComputerSession. Probe responses are status-only;
// no cookies, credentials or response body are read.
import { http } from '@kit.NetworkKit';
import { rpc } from '../../net/rpc';
import { errorText, isServerUnreachable, RpcError } from '../../net/errors';
import { isRetryableError } from '../../net/retry';
import { t } from '../../i18n/i18n';
import type { ComputerSessionDeps, ComputerSessionTimers } from './computer-session';

function asError(error: Error): RpcError {
  return error instanceof RpcError ? error : new RpcError(error.message);
}

/** Expo hides server/transport boot detail because the page already supplies recovery copy. */
function bootError(error: Error, starting: boolean, fallback: string): string {
  const rpcError = asError(error);
  if (!starting) return rpcError.timedOut ? t('Request timed out') : errorText(rpcError, t(fallback));
  if (isServerUnreachable(rpcError) || rpcError.status >= 500) return '';
  const detail = errorText(rpcError, '');
  return !detail || /^(?:internal server error|server error|http\s+5\d{2}\b|5\d{2}\b)|time[ -]?out|timed out/i.test(detail)
    ? '' : detail;
}

export async function probeComputerScreen(target: string): Promise<number | null> {
  const client = http.createHttp();
  try {
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET, connectTimeout: 5_000, readTimeout: 5_000,
      usingCache: false, usingProxy: false, maxLimit: 1, maxRedirects: 0,
    };
    const response = await client.request(target, options);
    // React Native's probe treats a followed redirect as no page; disable redirects here too.
    return response.responseCode;
  } catch (err) {
    return null;
  } finally {
    client.destroy();
  }
}

export function computerSessionDeps(): ComputerSessionDeps {
  return {
    call: async (proc: string, body: Record<string, Object>, timeoutMs?: number): Promise<Object> => {
      return await rpc(proc, body, timeoutMs === undefined ? undefined : { timeoutMs: timeoutMs });
    },
    probe: probeComputerScreen,
    now: (): number => Date.now(),
    errorText: (error: Error, fallback: string): string => errorText(asError(error), t(fallback)),
    bootError: bootError,
    translate: (msgid: string): string => t(msgid),
    retryable: (error: Error): boolean => isRetryableError(asError(error)),
    timedOut: (error: Error): boolean => asError(error).timedOut,
    errorCode: (error: Error): string => asError(error).code,
  };
}

export function computerSessionTimers(): ComputerSessionTimers {
  return {
    setTimeout: (action: () => void, ms: number): number => setTimeout(action, ms),
    clearTimeout: (id: number): void => clearTimeout(id),
    setInterval: (action: () => void, ms: number): number => setInterval(action, ms),
    clearInterval: (id: number): void => clearInterval(id),
  };
}
