// One template: its example, everything it adds, and the real connection catalog it works with.
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../../uikit/controls';
import { ModelPageHeader } from '../../models/ui/model-controls';
import { MarkdownText } from '../../chat/bubble-markdown';
import { botTemplatesStore } from '../../../stores/bot-templates-store';
import { templateAppCatalogStore } from '../../../stores/template-app-catalog-store';
import type { BotTemplateListingView } from '../../../contract/decode-bot-templates';
import type { BotDetailsView } from '../../../contract/decode-bots';
import { decodeCreatedTemplateBot } from '../../../contract/decode-bot-templates';
import { decodeBotDetails } from '../../../contract/decode-bots';
import { rpc } from '../../../net/rpc';
import { RpcError, errorText } from '../../../net/errors';
import { CreationLock } from '../../../query/save-controller';
import { rosterStore } from '../../../stores/roster-store';
import { selectedSpaceId } from '../../../net/session';
import type { ThreadRoute } from '../../chat/thread-route';
import { formatCron } from '../../routines/routine-schedule';
import { routineCronLabels } from '../../routines/routine-presenters';
import { routineTextValue } from '../../routines/routine-rules';
import { createFromTemplateInput, isBotTemplateChanged, routineKey, templateInstructionsText,
  templateName, templateSample, templateSkillText, templateSummary } from './bot-template-rules';
import { BotTemplateIcon, TemplateAddsSection } from './TemplateAddsSection';
import type { TemplateAddedRowView } from './TemplateAddsSection';
import { t } from '../../../i18n/i18n';

@ComponentV2
export struct BotTemplatePage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param templateId: string = '';
  @Local creation: CreationLock = new CreationLock();
  @Local actionError: string = '';
  @Local changed: string = '';
  @Local stale: boolean = false;
  private active: boolean = false;
  private shownOnce: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    botTemplatesStore.start();
    void botTemplatesStore.load();
    void templateAppCatalogStore.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    botTemplatesStore.stop();
  }

  private onShown(): void {
    if (this.shownOnce) {
      void botTemplatesStore.load();
      void templateAppCatalogStore.load();
    }
    this.shownOnce = true;
  }

  private current(): BotTemplateListingView | null {
    return botTemplatesStore.template(this.templateId);
  }

  private openBot(bot: BotDetailsView): void {
    const route: ThreadRoute = {
      botId: bot.id, groupId: '', title: bot.name, name: bot.name, spaceId: selectedSpaceId(),
    };
    this.stack.clear();
    this.stack.pushPathByName('chat', route);
  }

  private async runAction(): Promise<void> {
    const template = this.current();
    if (template === null || this.creation.pending || this.stale || botTemplatesStore.loading) return;
    this.actionError = '';
    this.changed = '';
    await this.creation.run(async (): Promise<void> => {
      try {
        let bot: BotDetailsView | null = null;
        if (template.botId !== null) {
          const input: Record<string, Object> = {};
          input['botId'] = template.botId;
          bot = decodeBotDetails(await rpc('bots/get', input));
        } else {
          const output = decodeCreatedTemplateBot(await rpc('bots/createFromTemplate',
            createFromTemplateInput(template.id, template.version, templateName(template))));
          bot = output?.bot ?? null;
        }
        if (bot === null) throw new RpcError('Unexpected response from the server');
        await rosterStore.load();
        if (this.active) this.openBot(bot);
      } catch (err) {
        if (!this.active) return;
        const error = err instanceof RpcError ? err as RpcError : null;
        if (template.botId === null && isBotTemplateChanged(error)) {
          this.stale = true;
          this.changed = t('This template was just updated. Check it again.');
          // ArkUI requires a message; empty keeps Expo's title-only alert.
          this.getUIContext().showAlertDialog({ title: this.changed, message: '', autoCancel: true,
            confirm: { value: t('OK'), action: (): void => {} } });
          if (await botTemplatesStore.load()) this.stale = false;
        } else {
          this.actionError = errorText(error, template.botId !== null
            ? t('Could not load bot') : t('Could not create the bot'));
          if (template.botId !== null) await botTemplatesStore.load();
        }
      }
    });
  }

  private routineSchedule(crons: string[]): string {
    const schedule = crons.map((cron: string): string => formatCron(cron, routineCronLabels())).join(', ');
    return t('{schedule}, paused until you turn it on', routineTextValue('schedule', schedule));
  }

  private addedRows(template: BotTemplateListingView): TemplateAddedRowView[] {
    const rows: TemplateAddedRowView[] = [{
      key: 'bot', title: templateName(template), detail: t('Instructions'),
      body: templateInstructionsText(template.description, template.instructions), kind: 'instructions',
    }];
    for (const skill of template.skills) {
      rows.push({ key: `skill:${skill.name}`, title: skill.name, detail: t('Skill'),
        body: templateSkillText(skill), kind: 'skill' });
    }
    for (let index = 0; index < template.routines.length; index += 1) {
      const routine = template.routines[index];
      rows.push({ key: routineKey(routine.name, index), title: routine.name,
        detail: this.routineSchedule(routine.crons), body: routine.prompt, kind: 'routine' });
    }
    return rows;
  }

  @Builder
  detail(template: BotTemplateListingView) {
    Row({ space: 14 }) {
      BotTemplateIcon({ templateId: template.id, dimension: 56 })
      Column({ space: 3 }) {
        Text(templateName(template))
          .fontSize(22).fontWeight(FontWeight.Bold).fontColor(appearance.tokens().foreground)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        Text(templateSummary(template))
          .fontSize(typeScale.body.fontSize).fontColor(appearance.tokens().mutedForeground).width('100%')
        if (template.community) {
          Text(t('Shared on this server'))
            .fontSize(typeScale.secondary.fontSize).fontColor(appearance.tokens().mutedForeground).width('100%')
        }
      }
      .alignItems(HorizontalAlign.Start).layoutWeight(1)
    }
    .width('100%')
    ErrorText({ message: this.changed || this.actionError })
    ActionButton({
      label: template.botId !== null ? t('Open') : t('Create bot'), busy: this.creation.pending,
      disabled: this.stale || botTemplatesStore.loading,
      onTap: (): void => { void this.runAction(); },
    })
    if (templateSample(template)) {
      Column() {
        MarkdownText({ text: templateSample(template), color: appearance.tokens().foreground })
      }
      .width('100%').alignItems(HorizontalAlign.Start).padding(16)
      .backgroundColor(appearance.tokens().card).borderRadius(12)
    }
    TemplateAddsSection({
      sectionLabel: t('Adds'), rows: this.addedRows(template), appSlugs: template.apps,
      includeUnknownApps: false, catalog: templateAppCatalogStore.catalog,
    })
  }

  build() {
    NavDestination() {
      Column({ space: 14 }) {
        ModelPageHeader({ title: '', onBack: (): void => {
          if (!this.creation.pending) this.stack.pop();
        } })
        if (botTemplatesStore.loading && this.current() === null) {
          Row() {
            LoadingProgress().width(28).height(28).color(appearance.tokens().foreground)
          }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else if (botTemplatesStore.error && this.current() === null) {
          Column({ space: 12 }) {
            ErrorText({ message: botTemplatesStore.error })
            ActionButton({ label: t('Retry'), kind: 'secondary',
              onTap: (): void => { void botTemplatesStore.load(); } })
          }.width('100%').padding(20)
        } else if (this.current() === null) {
          Text(t('This template is no longer available.'))
            .fontSize(typeScale.body.fontSize).fontColor(appearance.tokens().mutedForeground).padding(20)
        } else {
          Scroll() {
            Column({ space: 20 }) {
              this.detail(this.current()!)
            }
            .width('100%').padding({ top: 8, bottom: 32 })
          }
          .layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
        }
      }
      .width('100%').height('100%')
      .padding({ left: 20, right: 20, top: 12 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
    .onShown((): void => { this.onShown(); })
  }
}
