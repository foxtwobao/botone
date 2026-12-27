// Shares only configuration for admin review. The preview is allowlisted and excludes private data.
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../../uikit/controls';
import { ModelPageHeader, ModelSectionLabel } from '../../models/ui/model-controls';
import { BotTemplateShareStore } from '../../../stores/bot-templates-store';
import { CreationLock } from '../../../query/save-controller';
import { queryCache } from '../../../query/query-cache';
import { rpc } from '../../../net/rpc';
import { decodeOk } from '../../../contract/decode';
import { decodeBotTemplateShare } from '../../../contract/decode-bot-templates';
import { RpcError, errorText } from '../../../net/errors';
import { subscribeSpaceChange } from '../../../realtime/roster';
import { RosterHolder } from '../../../realtime/roster-holder';
import { shareTemplateInput, templateConfigurationPreview, templateInstructionsText,
  templateSharingStatus, unshareTemplateInput } from './bot-template-rules';
import { TemplateAddsSection } from './TemplateAddsSection';
import type { TemplateAddedRowView } from './TemplateAddsSection';
import { t } from '../../../i18n/i18n';

@ComponentV2
export struct BotTemplateSharePage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param botId: string = '';
  @Local store: BotTemplateShareStore = new BotTemplateShareStore();
  @Local summary: string = '';
  @Local edited: boolean = false;
  @Local actionError: string = '';
  private active: boolean = false;
  private holder: RosterHolder = new RosterHolder();
  private offRoster: (() => void) | null = null;
  @Local action: CreationLock = new CreationLock();

  aboutToAppear(): void {
    this.active = true;
    this.holder.start();
    this.offRoster = subscribeSpaceChange((kind: string): void => {
      if (kind === 'botTemplates') void this.load();
    });
    void this.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.offRoster?.();
    this.offRoster = null;
    this.holder.stop();
    this.store.reset();
  }

  private async load(): Promise<void> {
    const loaded = await this.store.load(this.botId);
    if (loaded && this.active && !this.edited) {
      this.summary = this.store.sharing?.latest?.template.summary ?? '';
    }
  }

  private status(): string {
    const sharing = this.store.sharing;
    if (sharing === null) return '';
    const status = templateSharingStatus(sharing);
    if (status === 'pending') return t('Waiting for an admin to review it.');
    if (status === 'rejected') {
      return t('Not approved: {reason}', { 'reason': sharing.latest?.reason ?? '' });
    }
    return status === 'listed' ? t('Listed in Bot templates.') : '';
  }

  private submit(stop: boolean): void {
    const sharing = this.store.sharing;
    if (sharing === null || this.action.pending) return;
    this.actionError = '';
    void this.action.run(async (): Promise<void> => {
      try {
        if (stop) {
          if (!decodeOk(await rpc('bots/unshareTemplate', unshareTemplateInput(this.botId)))) {
            throw new RpcError('Unexpected response from the server');
          }
        } else {
          const value = await rpc('bots/shareTemplate',
            shareTemplateInput(this.botId, sharing.fingerprint, this.summary));
          if (decodeBotTemplateShare(value) === null) {
            throw new RpcError('Unexpected response from the server');
          }
        }
        queryCache.invalidate('bots/templateSharing');
        queryCache.invalidate('bots/templates');
        if (this.active) this.stack.pop();
      } catch (err) {
        if (!this.active) return;
        this.actionError = errorText(err instanceof RpcError ? err as RpcError : null,
          t('Could not share this bot'));
        await this.load();
      }
    });
  }

  private previewRows(): TemplateAddedRowView[] {
    const bot = this.store.bot;
    if (bot === null) return [];
    const preview = templateConfigurationPreview(bot);
    return [{
      key: 'shared-bot', title: preview.name, detail: t('Instructions'),
      body: templateInstructionsText(preview.description, preview.instructions), kind: 'instructions',
    }];
  }

  build() {
    NavDestination() {
      Column({ space: 14 }) {
        ModelPageHeader({ title: t('Share as template'), onBack: (): void => {
          if (!this.action.pending) this.stack.pop();
        } })
        Scroll() {
          Column({ space: 14 }) {
            Text(t('Shares its name, description, instructions, routines and skills. Chats, memory, files and connections stay private. An admin reviews it first.'))
              .fontSize(typeScale.body.fontSize)
              .fontColor(appearance.tokens().mutedForeground)
              .width('100%')
            if (this.store.loading && !this.store.loaded) {
              Row() {
                LoadingProgress().width(28).height(28).color(appearance.tokens().foreground)
              }.width('100%').padding(30).justifyContent(FlexAlign.Center)
            } else if (this.store.refused) {
              ErrorText({ message: this.store.error })
            } else if (this.store.error && !this.store.loaded) {
              ErrorText({ message: this.store.error })
              ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.load(); } })
            } else if (this.store.loaded && this.store.sharing !== null) {
              if (this.status()) {
                Text(this.status())
                  .fontSize(typeScale.body.fontSize)
                  .fontColor(appearance.tokens().mutedForeground)
                  .width('100%')
              }
              TemplateAddsSection({ sectionLabel: t('Adds'), rows: this.previewRows(), appSlugs: [] })
              ModelSectionLabel({ label: t('Summary') })
              TextArea({ text: this.summary, placeholder: t('What this bot does') })
                .width('100%')
                .constraintSize({ minHeight: 88 })
                .maxLength(120)
                .padding(12)
                .fontSize(typeScale.body.fontSize)
                .fontColor(appearance.tokens().foreground)
                .placeholderColor(appearance.tokens().faintForeground)
                .backgroundColor(appearance.tokens().card)
                .borderRadius(12)
                .accessibilityText(t('Summary'))
                .enabled(!this.action.pending)
                .onChange((value: string): void => { this.summary = value; this.edited = true; })
              if (this.store.error) ErrorText({ message: this.store.error })
              ErrorText({ message: this.actionError })
              ActionButton({
                label: t('Send for review'), busy: this.action.pending,
                disabled: this.action.pending || !this.summary.trim(),
                onTap: (): void => { this.submit(false); },
              })
              if (this.store.sharing.latest !== null || this.store.sharing.listed) {
                ActionButton({
                  label: t('Stop sharing'), kind: 'destructive',
                  disabled: this.action.pending,
                  onTap: (): void => { this.submit(true); },
                })
              }
            }
          }
          .width('100%').padding({ bottom: 32 })
        }
        .layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
      }
      .width('100%').height('100%')
      .padding({ left: 20, right: 20, top: 12 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
