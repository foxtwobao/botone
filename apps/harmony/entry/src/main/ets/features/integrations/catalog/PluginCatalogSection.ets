// Marketplace plugin catalog, inserted after the managed app catalog as in Expo.
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../../uikit/controls';
import { t } from '../../../i18n/i18n';
import { app } from '../../../app/app-state';
import type { PluginEntryView } from '../../../contract/decode-integrations';
import type { PluginBrandView } from './catalog-rules';
import { IntegrationCompactButton, IntegrationNavigationRow } from './integration-controls';
import { ModelSecondaryText } from '../../models/ui/model-controls';
import { OTHER_PLUGINS } from '../plugins/plugin-rules';

const SUBMIT_PLUGIN_URL: string = 'https://rakazo.com/plugins/submit/';

@ComponentV2
struct PluginRow {
  @Param entry: PluginEntryView = {
    id: '', name: '', displayName: '', description: '', keywords: [], category: '', logo: '', homepage: '', domains: [],
    registry: '', source: '', installedSource: '', hasConnector: false, skillCount: 0, featured: true,
  };
  @Param installed: boolean = false;
  @Event onOpen: (entry: PluginEntryView) => void = (_entry: PluginEntryView): void => {};

  build() {
    IntegrationNavigationRow({
      title: this.entry.displayName, detail: this.entry.description, logo: this.entry.logo,
      value: this.installed ? t('Added') : '', chevron: !this.installed,
      onTap: (): void => { this.onOpen(this.entry); },
    })
  }
}

@ComponentV2
struct PluginCategoryGroup {
  @Param name: string = '';
  @Param label: string = '';
  @Param entries: PluginEntryView[] = [];
  @Param installedSources: string[] = [];
  @Event onView: (category: string) => void = (_category: string): void => {};
  @Event onOpen: (entry: PluginEntryView) => void = (_entry: PluginEntryView): void => {};

  build() {
    Column({ space: 6 }) {
      Row() {
        Text(this.label)
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .layoutWeight(1)
        if (this.entries.length > 4) {
          Text(t('View all'))
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().link)
            .constraintSize({ minHeight: 44 })
            .accessibilityText(t('View all'))
            .onClick((): void => { this.onView(this.name); })
        }
      }
      .width('100%')
      ForEach(this.entries.slice(0, 4), (entry: PluginEntryView): void => {
        PluginRow({
          entry: entry, installed: this.installedSources.includes(entry.installedSource), onOpen: this.onOpen,
        })
      }, (entry: PluginEntryView): string => entry.id)
    }
    .width('100%')
  }
}

@ComponentV2
export struct PluginCatalogSection {
  @Param loading: boolean = false;
  @Param failed: boolean = false;
  @Param filtering: boolean = false;
  @Param pluginMatches: PluginEntryView[] = [];
  @Param brandMatches: PluginBrandView[] = [];
  @Param pluginCount: number = 20;
  @Param plugins: PluginEntryView[] = [];
  @Param categories: string[] = [];
  @Param installedSources: string[] = [];
  @Param connectedBrands: string[] = [];
  @Event onRetry: () => void = (): void => {};
  @Event onShowMore: () => void = (): void => {};
  @Event onViewCategory: (category: string) => void = (_category: string): void => {};
  @Event onOpenPlugin: (entry: PluginEntryView) => void = (_entry: PluginEntryView): void => {};
  @Event onOpenBrand: (brand: PluginBrandView) => void = (_brand: PluginBrandView): void => {};
  @Event categoryText: (category: string) => string = (category: string): string => category;

  private uncategorized(): PluginEntryView[] {
    return this.plugins.filter((entry: PluginEntryView): boolean => !entry.category);
  }

  private categoryEntries(category: string): PluginEntryView[] {
    return this.plugins.filter((entry: PluginEntryView): boolean => entry.category === category);
  }

  build() {
    Column({ space: 12 }) {
      if (this.loading) ModelSecondaryText({ text: t('Loading…') })
      if (this.failed) {
        ErrorText({ message: t('Some plugins could not be loaded.') })
        ActionButton({ label: t('Retry'), kind: 'secondary', onTap: this.onRetry })
      }
      if (!this.loading && this.filtering) {
        ForEach(this.brandMatches, (brand: PluginBrandView): void => {
          IntegrationNavigationRow({
            title: brand.item.name, detail: brand.item.description, logo: brand.item.logo ?? '',
            value: brand.item.connected || this.connectedBrands.includes(`${brand.item.connectorId}:${brand.item.slug}`)
              ? t('Connected') : t('Connect'), chevron: false,
            onTap: (): void => { this.onOpenBrand(brand); },
          })
        }, (brand: PluginBrandView): string => `${brand.item.connectorId}:${brand.item.slug}`)
        ForEach(this.pluginMatches.slice(0, this.pluginCount), (entry: PluginEntryView): void => {
          PluginRow({
            entry: entry, installed: this.installedSources.includes(entry.installedSource), onOpen: this.onOpenPlugin,
          })
        }, (entry: PluginEntryView): string => entry.id)
        if (this.pluginCount < this.pluginMatches.length) {
          IntegrationCompactButton({ label: t('Show more'), onTap: this.onShowMore })
        }
      }
      if (!this.loading && !this.filtering) {
        ForEach(this.categories, (category: string): void => {
          if (this.categoryEntries(category).length) {
            PluginCategoryGroup({
              name: category, label: this.categoryText(category), entries: this.categoryEntries(category),
              installedSources: this.installedSources, onView: this.onViewCategory, onOpen: this.onOpenPlugin,
            })
          }
        }, (category: string): string => category)
        if (this.uncategorized().length) {
          PluginCategoryGroup({
            name: OTHER_PLUGINS, label: t('More'), entries: this.uncategorized(), installedSources: this.installedSources,
            onView: this.onViewCategory, onOpen: this.onOpenPlugin,
          })
        }
      }
      if (!this.loading) {
        Text(t('Submit a plugin'))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().link)
          .constraintSize({ minHeight: 44 })
          .accessibilityText(t('Submit a plugin'))
          .onClick((): void => { void app.openExternal(SUBMIT_PLUGIN_URL); })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
