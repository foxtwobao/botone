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

const META_ADS_ISSUER = 'https://www.facebook.com/ads';

const KNOWN_OAUTH_ISSUERS: Map<string, McpOAuthIssuerHint> = new Map<string, McpOAuthIssuerHint>([
  [
    META_ADS_ISSUER,
    {
      name: 'Meta Ads',
      helpUrl:
        'https://developers.facebook.com/documentation/ads-commerce/ads-ai-connectors/ads-mcp-server/ads-mcp-server-get-started',
      requiresClientSecret: false,
    },
  ],
  [
    'https://accounts.google.com',
    {
      name: 'Google',
      helpUrl: 'https://console.cloud.google.com/auth/clients/create',
      requiresClientSecret: true,
    },
  ],
  [
    'https://mcp.slack.com',
    {
      name: 'Slack',
      helpUrl: 'https://api.slack.com/apps',
      requiresClientSecret: true,
    },
  ],
  [
    'https://mcp.hubspot.com',
    {
      name: 'HubSpot',
      helpUrl: 'https://app.hubspot.com/l/mcp-auth-apps/',
      requiresClientSecret: true,
    },
  ],
  [
    'https://app.asana.com',
    {
      name: 'Asana',
      helpUrl: 'https://app.asana.com/0/my-apps',
      requiresClientSecret: true,
    },
  ],
]);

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

function parseIssuerUrl(value: string): { href: string; origin: string } | null {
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
