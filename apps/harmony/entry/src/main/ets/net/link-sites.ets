// B10: the site a link goes to (core primitives/egress.ts hostSite, which runs tldts): the
// registrable domain, so every subdomain of a site belongs to it, and each tenant of a shared
// host (the list's private section, such as alice.github.io) is its own site. The rules come
// from rawfile/link-sites.json (scripts/settings/gen-link-sites.ts) and a host is judged by the list's
// own algorithm: an exception rule wins, else the longest matching rule (a `*` label matches
// any label), else the right-most label. An IP address is its own site.
import type { common } from '@kit.AbilityKit';
import { url, util } from '@kit.ArkTS';

/** The public suffix list's rules that matter for lookups: multi-label, wildcard and exception rules. */
class SiteRules {
  rules: Set<string> = new Set();
  exceptions: Set<string> = new Set();

  /** The public suffix of `host`, already lower-cased without its port or brackets. */
  publicSuffix(host: string): string {
    const labels: string[] = host.split('.');
    // An exception rule strips its own left-most label: `!www.ck` leaves `ck`.
    for (let index = 0; index + 1 < labels.length; index += 1) {
      if (this.exceptions.has(labels.slice(index).join('.'))) {
        return labels.slice(index + 1).join('.');
      }
    }
    for (let index = 0; index < labels.length; index += 1) {
      const candidate: string = labels.slice(index).join('.');
      if (this.rules.has(candidate)) {
        return candidate;
      }
      // A wildcard rule (`*.ck`) makes the label to its left part of the suffix too.
      if (index + 1 < labels.length && this.rules.has(`*.${labels.slice(index + 1).join('.')}`)) {
        return candidate;
      }
    }
    return labels[labels.length - 1];
  }

  /** core hostSite: the site itself, or undefined for an empty name. */
  site(hostname: string): string | undefined {
    const host: string = hostname.trim().toLowerCase().replace(/\.$/, '');
    if (host === '') {
      return undefined;
    }
    // A URL names an IPv6 address in brackets and an IPv4 address as four numbers.
    if (host.startsWith('[') || /^\d+\.\d+\.\d+\.\d+$/.test(host)) {
      return host;
    }
    const suffix: string = this.publicSuffix(host);
    // The host is itself a public suffix: nobody registered it, so it stands for itself.
    if (host.length === suffix.length) {
      return host;
    }
    const dot: number = host.length - suffix.length - 1;
    return host.slice(host.lastIndexOf('.', dot - 1) + 1);
  }
}

let rules: SiteRules | null = null;

/** Installs the generated list; until then no site can be named. */
export function loadLinkSites(ruleList: string[], exceptionList: string[]): void {
  const loaded: SiteRules = new SiteRules();
  for (const rule of ruleList) {
    loaded.rules.add(rule);
  }
  for (const exception of exceptionList) {
    loaded.exceptions.add(exception);
  }
  rules = loaded;
}

function textList(value: Object | undefined): string[] {
  if (value === undefined || value === null || !Array.isArray(value)) {
    return [];
  }
  const items: string[] = [];
  for (const entry of value as Object[]) {
    if (typeof entry === 'string') {
      items.push(entry as string);
    }
  }
  return items;
}

export async function initLinkSites(context: common.Context): Promise<void> {
  try {
    const bytes: Uint8Array = await context.resourceManager.getRawFileContent('link-sites.json');
    const text: string = util.TextDecoder.create('utf-8').decodeToString(bytes);
    const data: Record<string, Object> = JSON.parse(text) as Record<string, Object>;
    loadLinkSites(textList(data['rules']), textList(data['exceptions']));
  } catch (err) {
    // Without the list a shared host could be named by a site wider than the one trusted, so
    // links keep asking; the next launch loads it again.
    rules = null;
  }
}

/** The registrable site of a host name, once the suffix list is loaded. */
export function hostSite(hostname: string): string | undefined {
  return rules === null ? undefined : rules.site(hostname);
}

/** An http(s) URL normalized the way it is compared, or undefined when it is not http(s). */
export function httpUrl(input: string): url.URL | null {
  let parsed: url.URL;
  try {
    parsed = url.URL.parseURL(input.trim());
  } catch (err) {
    return null;
  }
  return parsed.protocol === 'http:' || parsed.protocol === 'https:' ? parsed : null;
}

/** The site an http(s) URL is sent to; undefined for anything else (core urlSite). */
export function urlSite(input: string): string | undefined {
  const parsed: url.URL | null = httpUrl(input);
  return parsed === null ? undefined : hostSite(parsed.hostname);
}
