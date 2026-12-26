/** Same policy as core/computers/artifact-sandbox.ts: inline script, no outbound resources. */
export const SANDBOXED_ARTIFACT_CSP =
  "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:; media-src data: blob:; font-src data:; form-action 'none'; base-uri 'none'";

const PLAIN_HTML_DOCTYPE = /^\s*<!doctype\s+html\s*>/i;

/** The untrusted document stays data, never an interpolated script or an ArkWeb proxy object. */
export function withSandboxedArtifactCsp(html: string): string {
  const meta = `<meta http-equiv="Content-Security-Policy" content="${SANDBOXED_ARTIFACT_CSP}">`;
  const leadingDoctype = html.match(PLAIN_HTML_DOCTYPE);
  if (!leadingDoctype) return `<!DOCTYPE html>${meta}${html}`;
  const end = leadingDoctype[0].length;
  return `${html.slice(0, end)}${meta}${html.slice(end)}`;
}

export function isSandboxPreviewNavigation(value: string): boolean {
  return value === 'about:blank' || value === 'about:blank/' || value.toLowerCase().startsWith('data:text/html');
}

/** Only inline data and blob media can be subresources; even a CSP bypass cannot fetch a URL. */
export function shouldBlockSandboxResource(value: string): boolean {
  const scheme = value.split(':', 1)[0].toLowerCase();
  return scheme !== 'about' && scheme !== 'data' && scheme !== 'blob';
}
