// Internal navigation conversion; the wire source remains an opaque route value end to end.
import type { ThreadRoute } from '../../chat/thread-route';
import type { PluginOpenParams } from './plugin-rules';

export function pluginThreadRoute(params: PluginOpenParams, spaceId: string, botId: string = ''): ThreadRoute {
  return {
    botId: botId, groupId: '', title: params.name, spaceId: spaceId || undefined,
    source: params.source, installedSource: params.installedSource, installId: params.installId || undefined,
    organization: params.organization, description: params.description || undefined,
    logo: params.logo || undefined, site: params.site || undefined,
    managedConnectorId: params.managedConnectorId || undefined, managedSlug: params.managedSlug || undefined,
    skillsOnly: params.skillsOnly,
  };
}

export function pluginOpenParams(route: ThreadRoute): PluginOpenParams {
  return {
    source: route.source ?? '', installedSource: route.installedSource ?? '', installId: route.installId ?? '',
    organization: route.organization === true, name: route.title, description: route.description ?? '',
    logo: route.logo ?? '', site: route.site ?? '', managedConnectorId: route.managedConnectorId ?? '',
    managedSlug: route.managedSlug ?? '', skillsOnly: route.skillsOnly === true,
  };
}
