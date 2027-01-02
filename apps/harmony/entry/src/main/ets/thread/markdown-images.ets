// B10: whether a markdown image loads (chat-ui remoteImageRenders): only an address the app may
// follow, when web images load automatically or the person tapped this one. Pure data.

const loaded: Set<string> = new Set();

export function markRemoteImageLoaded(href: string): void {
  loaded.add(href);
}

export function remoteImageLoaded(href: string): boolean {
  return loaded.has(href);
}

/** `rejectedLink`: an address the app may not follow, so its image is never requested. */
export function remoteImageRenders(href: string, loadRemote: boolean, rejectedLink: boolean): boolean {
  return !rejectedLink && (loadRemote || remoteImageLoaded(href));
}

/** Forgets the tapped images, when the account changes. */
export function forgetRemoteImages(): void {
  loaded.clear();
}
