// Skills home: saved skills and packs, GitHub preview, marketplace packs and debounced skills.sh.
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { ActionButton, ErrorText, Field } from '../../../uikit/controls';
import { t } from '../../../i18n/i18n';
import { app } from '../../../app/app-state';
import { selectedSpaceId } from '../../../net/session';
import type { CapabilityInstallView, PluginEntryView } from '../../../contract/decode-integrations';
import type { SkillDirectoryEntryView } from '../../../contract/decode-plugins';
import type { AgentSkillEntryView } from '../../../contract/decode-skills';
import type { ThreadRoute } from '../../chat/thread-route';
import { ModelPageHeader, ModelSearchField, ModelSecondaryText } from '../../models/ui/model-controls';
import { IntegrationNavigationRow, SkillIcon } from '../catalog/integration-controls';
import { integrationSender } from '../catalog/integration-transport';
import { gitImportParams, installedPluginParams, pluginEntryParams, pluginSkillCount } from '../plugins/plugin-rules';
import type { PluginOpenParams } from '../plugins/plugin-rules';
import { pluginThreadRoute } from '../plugins/plugin-navigation';
import { SkillsController, SystemSkillScheduler } from './skills-controller';
import type { SkillsState } from './skills-controller';
import {
  browseSkillPacks,
  directoryPluginParams,
  filterSkillDirectoryResults,
  skillDirectoryQuery,
  skillPacks,
  sortOwnSkills,
} from './skill-rules';

const BUILD_A_PLUGIN_DOCS_URL: string = 'https://rakazo.com/docs/build-a-plugin/';

@ComponentV2
export struct SkillsPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param spaceId: string = '';
  @Local revision: number = 0;
  @Local importing: boolean = false;
  @Local gitUrl: string = '';
  private controller: SkillsController = new SkillsController(integrationSender(this.spaceId), new SystemSkillScheduler());
  private active: boolean = false;
  private off: (() => void) | null = null;

  aboutToAppear(): void {
    this.active = true;
    if (this.off === null) {
      this.off = this.controller.subscribe((): void => { if (this.active) this.revision += 1; });
    }
    void this.controller.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.off?.();
    this.off = null;
    this.controller.cancel();
  }

  private state(): SkillsState {
    void this.revision;
    return this.controller.snapshot();
  }

  private ownSkills(): AgentSkillEntryView[] {
    return sortOwnSkills(this.state().skills);
  }

  private skillSets(): CapabilityInstallView[] {
    return this.state().installs.filter((install: CapabilityInstallView): boolean =>
      install.kind === 'plugin' && pluginSkillCount(install) !== 0);
  }

  private installedSources(): Set<string> {
    const sources = new Set<string>();
    for (const install of this.skillSets()) sources.add(install.source.toLowerCase());
    return sources;
  }

  private packs(): PluginEntryView[] {
    return skillPacks(this.state().entries, this.state().query);
  }

  private browsePacks(): PluginEntryView[] {
    return browseSkillPacks(this.packs(), this.installedSources(), this.state().query);
  }

  private directoryResults(): SkillDirectoryEntryView[] {
    if (!skillDirectoryQuery(this.state().query, this.state().directoryRequested).requested) return [];
    const localSources = new Set<string>();
    for (const entry of this.packs()) localSources.add(entry.installedSource.toLowerCase());
    return filterSkillDirectoryResults(this.state().directoryResults, localSources);
  }

  private waitingForDirectory(): boolean {
    const query = skillDirectoryQuery(this.state().query, this.state().directoryRequested);
    return query.eligible && (!query.requested || this.state().directoryLoading);
  }

  private existingDirectorySkill(entry: SkillDirectoryEntryView): CapabilityInstallView | null {
    return this.skillSets().find((install: CapabilityInstallView): boolean =>
      install.source.toLowerCase() === entry.source.toLowerCase()) ?? null;
  }

  private openSkills(params: PluginOpenParams): void {
    params.skillsOnly = true;
    this.stack.pushPathByName('plugin', pluginThreadRoute(params, this.spaceId || selectedSpaceId()));
  }

  private openSkill(skill: AgentSkillEntryView): void {
    const route: ThreadRoute = {
      botId: '', groupId: '', title: skill.name, spaceId: this.spaceId || selectedSpaceId() || undefined, skillId: skill.id,
    };
    this.stack.pushPathByName('skill', route);
  }

  private newSkill(): void {
    const route: ThreadRoute = {
      botId: '', groupId: '', title: '', spaceId: this.spaceId || selectedSpaceId() || undefined,
    };
    this.stack.pushPathByName('skill', route);
  }

  private skillSetParams(install: CapabilityInstallView): PluginOpenParams {
    return installedPluginParams(install, this.state().entries);
  }

  private skillSetDetail(install: CapabilityInstallView, params: PluginOpenParams): string {
    if (install.organization) return t('Organization');
    if (params.description) return params.description;
    const count = pluginSkillCount(install);
    if (count === null) return '';
    const values: Record<string, string | number> = {};
    values['count'] = count;
    return count === 1 ? t('1 skill') : t('{count} skills', values);
  }

  private showEmpty(): boolean {
    return this.state().loaded && !this.state().loading && !this.state().browseError
      && this.state().unavailableRegistries.length === 0
      && Boolean(this.state().query.trim()) && !this.waitingForDirectory() && !this.state().directoryError
      && this.packs().length === 0 && this.directoryResults().length === 0;
  }

  build() {
    NavDestination() {
      Column({ space: 14 }) {
        ModelPageHeader({
          title: t('Skills'), actionLabel: t('From GitHub'),
          onBack: (): void => { this.stack.pop(); }, onAction: (): void => { this.importing = !this.importing; },
        })
        Scroll() {
          Column({ space: 14 }) {
            if (this.importing) {
              Column({ space: 10 }) {
                Field({
                  label: t('Plugin GitHub URL'), placeholder: 'https://github.com/owner/plugin', value: this.gitUrl,
                  maxLength: 2048, disabled: false, onChange: (value: string): void => { this.gitUrl = value; },
                })
                ModelSecondaryText({
                  text: t('Public GitHub repository or subfolder with a plugin.json (Agent Plugins, Claude, or Cursor) or SKILL.md files.'),
                })
                ActionButton({
                  label: t('Plugin format'), kind: 'secondary',
                  onTap: (): void => { void app.openExternal(BUILD_A_PLUGIN_DOCS_URL); },
                })
                ActionButton({
                  label: t('Preview'), kind: 'secondary', disabled: !this.gitUrl.trim(),
                  onTap: (): void => { this.openSkills(gitImportParams(this.gitUrl)); },
                })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }

            ModelSecondaryText({ text: t('Your skills') })
            if (this.state().loading && !this.state().loaded) ModelSecondaryText({ text: t('Loading…') })
            if (this.state().skillsError) {
              ErrorText({ message: this.state().skillsError || t('Could not load your skills') })
              ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.controller.load(); } })
            }
            ForEach(this.skillSets(), (install: CapabilityInstallView): void => {
              IntegrationNavigationRow({
                title: this.skillSetParams(install).name,
                detail: this.skillSetDetail(install, this.skillSetParams(install)),
                logo: this.skillSetParams(install).logo,
                onTap: (): void => { this.openSkills(this.skillSetParams(install)); },
              })
            }, (install: CapabilityInstallView): string => install.id)
            ForEach(this.ownSkills(), (skill: AgentSkillEntryView): void => {
              IntegrationNavigationRow({
                title: skill.name, detail: skill.organization ? t('Organization') : skill.description, skill: true,
                onTap: (): void => { this.openSkill(skill); },
              })
            }, (skill: AgentSkillEntryView): string => skill.id)
            Row({ space: 10 }) {
              SkillIcon({ name: t('New skill') })
              Text(t('New skill'))
                .fontSize(typeScale.body.fontSize)
                .fontColor(appearance.tokens().foreground)
                .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize('16vp')
                .fontColor([appearance.tokens().mutedForeground])
            }
            .width('100%')
            .constraintSize({ minHeight: 60 })
            .padding(12)
            .backgroundColor(appearance.tokens().card)
            .accessibilityText(t('New skill'))
            .onClick((): void => { this.newSkill(); })

            IntegrationNavigationRow({
              title: t('Bot templates'), skill: true,
              onTap: (): void => {
                const route: ThreadRoute = {
                  botId: '', groupId: '', title: t('Bot templates'), spaceId: this.spaceId || selectedSpaceId(),
                };
                this.stack.pushPathByName('botTemplates', route);
              },
            })

            ModelSecondaryText({ text: t('Browse') })
            ModelSearchField({
              value: this.state().query, placeholder: t('Search skills'),
              onChange: (value: string): void => { this.controller.changeQuery(value); },
            })
            if (this.state().browseError || this.state().unavailableRegistries.length) {
              ErrorText({ message: t('Some plugins could not be loaded.') })
              ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.controller.load(); } })
            }
            if (this.state().loading && (!this.state().loaded || this.state().browseError)) {
              ModelSecondaryText({ text: t('Loading…') })
            }
            ForEach(this.browsePacks(), (entry: PluginEntryView): void => {
              IntegrationNavigationRow({
                title: entry.displayName, detail: entry.description, logo: entry.logo,
                value: this.installedSources().has(entry.installedSource.toLowerCase()) ? t('Added') : '',
                chevron: !this.installedSources().has(entry.installedSource.toLowerCase()),
                onTap: (): void => { this.openSkills(pluginEntryParams(entry)); },
              })
            }, (entry: PluginEntryView): string => entry.id)
            if (this.state().directoryError) {
              ErrorText({ message: t('Could not search skills.sh.') })
              ActionButton({
                label: t('Retry'), kind: 'secondary',
                onTap: (): void => { void this.controller.searchDirectory(this.state().query.trim()); },
              })
            }
            if (this.showEmpty()) ModelSecondaryText({ text: t('No skills match your search.') })
            if (this.directoryResults().length) {
              ModelSecondaryText({ text: 'skills.sh' })
              ModelSecondaryText({ text: t('Not reviewed by Rakazo. Review the source before adding.') })
              ForEach(this.directoryResults(), (entry: SkillDirectoryEntryView): void => {
                IntegrationNavigationRow({
                  title: entry.name, detail: entry.repository, skill: true,
                  value: this.existingDirectorySkill(entry) !== null ? t('Added') : '',
                  chevron: this.existingDirectorySkill(entry) === null,
                  onTap: (): void => {
                    const existing = this.existingDirectorySkill(entry);
                    this.openSkills(existing !== null ? this.skillSetParams(existing)
                      : directoryPluginParams(entry.source, entry.name));
                  },
                })
              }, (entry: SkillDirectoryEntryView): string => entry.id)
            }
            if (this.waitingForDirectory()) ModelSecondaryText({ text: t('Searching…') })
          }
          .width('100%')
          .padding({ bottom: 32 })
        }
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20, top: 12 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
