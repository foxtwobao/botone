import { getJson, type HttpResponseView, RPC_TIMEOUT_MS } from '../../net/http';
import { currentApiBase } from '../../net/server-store';
import { withSandboxedArtifactCsp } from '../web/sandboxed-html/sandbox';
import { serverHeaders } from '../../net/server-headers';

export const PAGE_RUNTIME_PATH = '/api/v1/assets/page-runtime.js';

interface PageRuntimeCache {
  text: string;
  etag: string | null;
}

const runtimes = new Map<string, PageRuntimeCache>();
const pending = new Map<string, Promise<string>>();

function runtimeUrl(apiBase: string): string {
  const base = apiBase.endsWith('/') ? apiBase.slice(0, -1) : apiBase;
  return `${base}${PAGE_RUNTIME_PATH}`;
}

export async function loadPageRuntime(apiBase: string = currentApiBase()): Promise<string> {
  const url = runtimeUrl(apiBase);
  const existing = pending.get(url);
  if (existing !== undefined) return existing;
  const runtimeCache = runtimes.get(url);
  const custom = serverHeaders(apiBase);
  const headers: Record<string, string> = {};
  for (const key of Object.keys(custom)) headers[key] = custom[key];
  if (runtimeCache?.etag) headers['if-none-match'] = runtimeCache.etag;
  const runtimePending = getJson(url, headers, RPC_TIMEOUT_MS, 8 * 1024 * 1024)
    .then((response: HttpResponseView): string => {
      if (response.status === 304 && runtimeCache !== undefined) return runtimeCache.text;
      if (response.status < 200 || response.status >= 300 || response.body.length === 0) {
        throw new Error(`Page runtime returned ${response.status}`);
      }
      const etagValue = response.headers['etag'];
      if (/<\/script[\s/>]/i.test(response.body)) throw new Error('Invalid page runtime');
      runtimes.set(url, { text: response.body, etag: etagValue ?? null });
      return response.body;
    })
    .finally((): void => { pending.delete(url); });
  pending.set(url, runtimePending);
  return runtimePending;
}

export interface PageViewerInput {
  runtime: string;
  code: string;
  readerState: Record<string, Object> | null;
  theme: string;
  errorTitle: string;
  reply?: boolean;
  ask?: boolean;
  runRoutine?: boolean;
  live?: boolean;
  lists?: boolean;
  review?: boolean;
  commentLabel?: string;
  reviewAnchor?: string;
  reviewAnchorOccurrence?: number;
  lang?: string;
  /** Picture sources the host read; a page detail alone only names them. */
  images: Record<string, string>;
}

export function buildPageViewerDocument(input: PageViewerInput): string {
  const boot = JSON.stringify({
    code: input.code,
    images: input.images,
    theme: input.theme,
    errorTitle: input.errorTitle,
    lang: input.lang ?? 'en',
    review: input.review === true ? true : undefined,
    commentLabel: input.commentLabel,
    reviewAnchor: input.review ? input.reviewAnchor : undefined,
    reviewAnchorOccurrence: input.review ? input.reviewAnchorOccurrence : undefined,
    state: input.readerState ?? undefined,
  }).replace(/</g, '\\u003c');
  const attrs: string[] = [];
  if (input.reply === true) attrs.push('data-reply');
  if (input.ask === true) attrs.push('data-ask');
  if (input.runRoutine === true) attrs.push('data-run-routine');
  if (input.live === true) attrs.push('data-live');
  if (input.lists === true) attrs.push('data-lists');
  const htmlAttrs = attrs.length > 0 ? ` ${attrs.join(' ')}` : '';
  const html = [
    `<!DOCTYPE html><html data-touch${htmlAttrs}><head><meta charset="utf-8">`,
    '<meta name="viewport" content="width=device-width, initial-scale=1">',
    `<script>${input.runtime}</script>`,
    '</head>',
    `<body><div id="root"></div><script>RakazoPage.mount(${boot})</script></body></html>`,
  ].join('');
  return withSandboxedArtifactCsp(html);
}
