// Browseable managed-app catalog and server-provided direct presets. The plugin catalog insertion
// point is immediately after this section in IntegrationsPage; no plugin cards are rendered here.
import { t } from '../../../i18n/i18n';
import type { ConnectionCatalogItemView, McpSourcePresetView } from '../../../contract/decode-integrations';
import { IntegrationCatalogTile, IntegrationCompactButton } from './integration-controls';
import { ModelSectionLabel } from '../../models/ui/model-controls';

@ComponentV2
export struct ConnectionCatalogSection {
  @Param apps: ConnectionCatalogItemView[] = [];
  @Param presets: McpSourcePresetView[] = [];
  @Param addedEndpoints: string[] = [];
  @Param busyKey: string = '';
  @Param hasMore: boolean = false;
  @Event onConnect: (item: ConnectionCatalogItemView) => void = (_item: ConnectionCatalogItemView): void => {};
  @Event onPreset: (preset: McpSourcePresetView) => void = (_preset: McpSourcePresetView): void => {};
  @Event onShowMore: () => void = (): void => {};

  build() {
    Column({ space: 6 }) {
      if (this.apps.length) ModelSectionLabel({ label: t('Integrations') })
      ForEach(this.presets, (preset: McpSourcePresetView): void => {
        IntegrationCatalogTile({
          item: {
            connectorId: 'mcp_preset', slug: preset.id, name: preset.name, description: preset.description,
            logo: preset.logo || null, connected: false, noAuth: preset.noAuth, chatApp: false,
          },
          status: preset.url && this.addedEndpoints.includes(preset.url) ? t('Added') : '',
          actionLabel: preset.url && this.addedEndpoints.includes(preset.url) ? '' : t('Connect'),
          onAction: (): void => { this.onPreset(preset); },
        })
      }, (preset: McpSourcePresetView): string => preset.id)
      ForEach(this.apps, (item: ConnectionCatalogItemView): void => {
        IntegrationCatalogTile({
          item: item, actionLabel: t('Connect'), busy: this.busyKey === `${item.connectorId}:${item.slug}`,
          disabled: Boolean(this.busyKey), onAction: (): void => { this.onConnect(item); },
        })
      }, (item: ConnectionCatalogItemView): string => `${item.connectorId}:${item.slug}`)
      if (this.hasMore) {
        IntegrationCompactButton({ label: t('Show more'), onTap: this.onShowMore })
      }
    }
    .width('100%')
  }
}
