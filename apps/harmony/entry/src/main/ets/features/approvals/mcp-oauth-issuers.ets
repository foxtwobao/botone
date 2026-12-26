// Pure port of packages/core/src/integrations/mcp-oauth-issuers.ts used by pre-registered MCP client setup.
export const MCP_OAUTH_CLIENT_GUIDE_URL =
  'https://rakazo.com/docs/self-host-integrations/#servers-that-need-your-own-oauth-client';

export interface McpOAuthIssuerHint {
  name: string;
  helpUrl: string;
  requiresClientSecret: boolean;
}

export interface McpOAuthSecretRequirement {
  requiresSecret: boolean;
  keepsStoredSecret: boolean;
  missingSecret: boolean;
}

interface ParsedIssuerUrl {
  href: string;
  origin: string;
}

const META_ADS_ISSUER = 'https://www.facebook.com/ads';

const META_HINT: McpOAuthIssuerHint = {
  name: 'Meta Ads',
  helpUrl:
    'https://developers.facebook.com/documentation/ads-commerce/ads-ai-connectors/ads-mcp-server/ads-mcp-server-get-started',
  requiresClientSecret: false,
};
const GOOGLE_HINT: McpOAuthIssuerHint = {
  name: 'Google',
  helpUrl: 'https://console.cloud.google.com/auth/clients/create',
  requiresClientSecret: true,
};
const SLACK_HINT: McpOAuthIssuerHint = {
  name: 'Slack',
  helpUrl: 'https://api.slack.com/apps',
  requiresClientSecret: true,
};
const HUBSPOT_HINT: McpOAuthIssuerHint = {
  name: 'HubSpot',
  helpUrl: 'https://app.hubspot.com/l/mcp-auth-apps/',
  requiresClientSecret: true,
};
const ASANA_HINT: McpOAuthIssuerHint = {
  name: 'Asana',
  helpUrl: 'https://app.asana.com/0/my-apps',
  requiresClientSecret: true,
};

const KNOWN_OAUTH_ISSUERS: Map<string, McpOAuthIssuerHint> = new Map<string, McpOAuthIssuerHint>();
KNOWN_OAUTH_ISSUERS.set(META_ADS_ISSUER, META_HINT);
KNOWN_OAUTH_ISSUERS.set('https://accounts.google.com', GOOGLE_HINT);
KNOWN_OAUTH_ISSUERS.set('https://mcp.slack.com', SLACK_HINT);
KNOWN_OAUTH_ISSUERS.set('https://mcp.hubspot.com', HUBSPOT_HINT);
KNOWN_OAUTH_ISSUERS.set('https://app.asana.com', ASANA_HINT);

function normalizePath(rawPath: string): string {
  if (rawPath === '' || rawPath === '/') return '/';
  const segments = rawPath.split('/');
  const out: string[] = [];
  for (const segment of segments) {
    if (segment === '' || segment === '.') continue;
    if (segment === '..') {
      if (out.length > 0) out.pop();
      continue;
    }
    out.push(segment);
  }
  const joined = out.join('/');
  const trailingSlash = rawPath.endsWith('/') ? '/' : '';
  return '/' + joined + trailingSlash;
}

function parseIssuerUrl(value: string): ParsedIssuerUrl | null {
  const trimmed = value.trim();
  const match = /^(https?):\/\/([^\/?#\s]+)([^?#\s]*)?(?:[?#].*)?$/i.exec(trimmed);
  if (!match) return null;
  const scheme = match[1].toLowerCase();
  let authority = match[2].toLowerCase();
  if (authority.includes('@')) return null;
  if (
    (scheme === 'https' && authority.endsWith(':443')) ||
    (scheme === 'http' && authority.endsWith(':80'))
  ) {
    authority = authority.slice(0, authority.lastIndexOf(':'));
  }
  if (!authority) return null;
  const origin = `${scheme}://${authority}`;
  return { href: origin + normalizePath(match[3] ?? ''), origin };
}

export function mcpOAuthIssuerHint(authorizationServer: string): McpOAuthIssuerHint | null {
  if (!authorizationServer.trim()) return null;
  const parsed = parseIssuerUrl(authorizationServer);
  if (!parsed) return null;
  return KNOWN_OAUTH_ISSUERS.get(parsed.href) ?? KNOWN_OAUTH_ISSUERS.get(parsed.origin) ?? null;
}

export function mcpOAuthSecretRequirement(
  authorizationServer: string,
  storedClientId: string,
  clientId: string,
  clientSecret: string,
): McpOAuthSecretRequirement {
  const hint = mcpOAuthIssuerHint(authorizationServer);
  const requiresSecret = hint !== null && hint.requiresClientSecret;
  const trimmedId = clientId.trim();
  const keepsStoredSecret = storedClientId.length > 0 && trimmedId === storedClientId;
  return {
    requiresSecret: requiresSecret,
    keepsStoredSecret: keepsStoredSecret,
    missingSecret: requiresSecret && clientSecret.length === 0 && !keepsStoredSecret,
  };
}
