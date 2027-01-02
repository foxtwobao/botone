// B10: which external links open without asking (chat-ui markdown.ts, native/links.tsx and
// mobile settings/trusted-link-sites.ts). A link that leaves the app for a site opens at once
// when the account turned the prompt off or trusts that site; every other site asks once. The
// server names the site a trust saves, so the list here only decides when to ask.
import { url } from '@kit.ArkTS';
import { rpc } from './rpc';
import { currentSessionGeneration } from './session';
import { currentApiBase } from './server-store';
import { decodeTrustedLinkSites } from '../contract/decode-settings';
import { asRecord, readString } from '../contract/decode';
import type { MeView } from '../contract/decode';
import { hostSite, httpUrl } from './link-sites';

const PROTOCOL = /^([a-z][a-z\d+.-]*):/i;

/** core normalizeMarkdownUrl: the tab and line-break characters a URL may not carry are dropped. */
export function normalizeMarkdownUrl(value: string): string {
  return value.replace(/[\t\n\r]/g, '').trim();
}

/** The scheme and authority of the app's own server, such as `https://example.com`. */
export function originOf(apiBase: string): string | undefined {
  const parsed: url.URL | null = httpUrl(apiBase);
  return parsed === null ? undefined : `${parsed.protocol}//${parsed.host}`;
}

/**
 * Where an external link goes, or undefined when it leaves nowhere: an address another scheme
 * than http(s) opens (a mail or a call), and a path on the app's own server stays in the app.
 */
export function externalLinkHref(raw: string, appOrigin: string | undefined): string | undefined {
  const value: string = normalizeMarkdownUrl(raw);
  const hasProtocol: boolean = PROTOCOL.test(value);
  // A path without a scheme is the app's own; `//host` and `\\host` name another server.
  if (!hasProtocol && !/^[/\\]{2}/.test(value)) {
    return undefined;
  }
  let parsed: url.URL;
  try {
    parsed = url.URL.parseURL(value, appOrigin ?? 'https://app.invalid');
  } catch (err) {
    return undefined;
  }
  if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
    return undefined;
  }
  if (appOrigin !== undefined && `${parsed.protocol}//${parsed.host}` === appOrigin) {
    return undefined;
  }
  return parsed.href;
}

/** The site "Always open" trusts for a link: its registrable domain, so every subdomain counts. */
export function markdownLinkSite(link: string): string | undefined {
  const parsed: url.URL | null = httpUrl(link);
  return parsed === null ? undefined : hostSite(parsed.hostname);
}

/** Whether a link asks before it opens: it leaves the app to a site that is not trusted. */
export function markdownLinkNeedsPrompt(raw: string, appOrigin: string | undefined,
  trustedSites: string[] | 'all'): boolean {
  const destination: string | undefined = externalLinkHref(raw, appOrigin);
  if (destination === undefined || trustedSites === 'all') {
    return false;
  }
  const site: string | undefined = markdownLinkSite(destination);
  // A site that cannot be named (the list did not load) is never known to be trusted.
  return site === undefined || !trustedSites.includes(site);
}

@ObservedV2
export class LinkTrustStore {
  /** The sites this account opens without the prompt, as the server names them. */
  @Trace sites: string[] = [];
  /** Set at bootstrap: the signed-in account, whose openLinksWithoutPrompt turns the prompt off. */
  private account: () => MeView | null = (): MeView | null => null;

  followAccount(read: () => MeView | null): void {
    this.account = read;
  }

  get openWithoutPrompt(): boolean {
    return this.account()?.chatPreferences?.openLinksWithoutPrompt === true;
  }

  needsPrompt(raw: string): boolean {
    return markdownLinkNeedsPrompt(raw, originOf(currentApiBase()),
      this.openWithoutPrompt ? 'all' : this.sites);
  }

  /** Reads the list when someone is signed in; a failed read leaves the last list in place. */
  async load(): Promise<void> {
    const generation: number = currentSessionGeneration();
    try {
      const value: Object = await rpc('trustedLinkSites/list', {});
      const sites: string[] | null = decodeTrustedLinkSites(value);
      if (generation !== currentSessionGeneration() || sites === null) {
        return;
      }
      this.sites = sites;
    } catch (err) {
      // A 401 already cleared the session; any other failure asks again next time.
    }
  }

  forget(): void {
    this.sites = [];
  }

  /** Saves a link's site as trusted; the answer names what the server stored. */
  async trust(link: string): Promise<void> {
    const generation: number = currentSessionGeneration();
    const body: Record<string, Object> = {};
    body['url'] = link;
    const answer: Object = await rpc('trustedLinkSites/trust', body);
    const record: Record<string, Object> | null = asRecord(answer);
    const site: string | null = record === null ? null : readString(record, 'site');
    if (generation !== currentSessionGeneration() || site === null) {
      return;
    }
    if (!this.sites.includes(site)) {
      this.sites = [...this.sites, site].sort();
    }
  }
}

export const linkTrust: LinkTrustStore = new LinkTrustStore();
