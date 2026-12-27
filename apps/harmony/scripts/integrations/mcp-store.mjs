// Shared MCP rows for the integration and approval fixtures. Kept independent so either route
// module can read or mutate the list without a circular import.
const stamp = "2026-12-27T00:00:00.000Z";

export function makeIntegrationServer(id, over = {}) {
  return {
    id,
    spaceId: "space-fake",
    slug: id.replace(/[^a-z0-9_-]/g, "-"),
    name: "Example MCP",
    description: "Offline integration fixture",
    transport: "streamable_http",
    endpoint: "https://example.com/mcp",
    logo: null,
    command: null,
    hasArgs: false,
    envKeys: [],
    fileKeys: [],
    headerKeys: [],
    hasSecret: false,
    oauthStatus: "none",
    oauthClientId: null,
    oauthAuthorizationServer: "https://example.com/oauth",
    oauthRedirectUri: "https://app.example.com/mcp/oauth/callback",
    accountOfId: null,
    health: { status: "unknown", message: null, toolCount: null, checkedAt: stamp },
    enabled: true,
    verbatimResults: false,
    revision: 1,
    allBots: true,
    manageable: true,
    createdAt: stamp,
    updatedAt: stamp,
    ...over,
  };
}

let servers = [];

export function resetIntegrationMcpStore() {
  servers = [
    makeIntegrationServer("server-org", {
      slug: "shared",
      name: "Shared Research",
      organization: true,
      organizationTools: null,
      oauthStatus: "connected",
      health: { status: "ok", message: null, toolCount: 2, checkedAt: stamp },
      availability: { allSpaces: true, spaceIds: ["space-fake"] },
    }),
    makeIntegrationServer("server-parent", {
      slug: "saved-oauth",
      name: "Saved OAuth",
      endpoint: "https://oauth.example.com/mcp",
      oauthClientId: "saved-client",
      oauthStatus: "none",
    }),
    makeIntegrationServer("server-stdio", {
      slug: "local-command",
      name: "Local Command",
      transport: "stdio",
      endpoint: null,
      command: "npx example-server",
      oauthAuthorizationServer: null,
      oauthRedirectUri: undefined,
    }),
  ];
}

export function listIntegrationMcpServers() {
  return servers;
}

export function findIntegrationMcpServer(id) {
  return servers.find((server) => server.id === id);
}

export function saveIntegrationMcpServer(server) {
  const index = servers.findIndex((item) => item.id === server.id);
  if (index >= 0) servers[index] = server;
  else servers.push(server);
  return server;
}

export function removeIntegrationMcpServer(id) {
  servers = servers.filter((server) => server.id !== id && server.accountOfId !== id);
}

resetIntegrationMcpStore();
