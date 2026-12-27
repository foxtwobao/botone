// MarketBotPage (M14): one listing, the market detail page. The install is the page's own
// SaveController (the GroupSettingsPage shape): a stale listing answers the server's 412
// listing_changed refusal, the page says so, marks the listing refused in the store and
// re-reads it. An install of a refused version stays impossible — the button is disabled and
// the tap re-checks — until a read confirms a fresh one; a failed re-read keeps the refused
// rows un-submittable and offers its own Retry.
// An installed listing offers Open instead of Add bot. The sample renders through the chat's
// markdown renderer (the same trust level as a bot message; links keep the scheme sanitize and
// open in the system browser). Every render and every write goes through the route slug: the
// store keeps the last rows while a read is in flight or has failed, so a listing for another
// slug reads as no data and no button acts on it. During a listing re-read (412, install) the
// install button is disabled — the shown version is stale — and a failed re-read offers Retry.
// B05: routine schedules are readable before install; an installed listing opens this bot's
// Routines manager, where its paused routines can be enabled without leaving Harmony.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ChatAvatar } from '../../uikit/avatar';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { MARKET_BOT, MARKET_BOT_UPDATED_NOTICE, MARKET_CATEGORY_ENGINEERING,
  MARKET_CATEGORY_OPERATIONS, MARKET_CATEGORY_SALES, MARKET_COULD_NOT_ADD,
  MARKET_DEMO_DATA_NOTE, MARKET_NEWER_VERSION_NOTICE, MARKET_WHAT_YOU_GET, ADD_BOT }
  from '../../i18n/harmony-strings';
import { selectedSpaceId } from '../../net/session';
import { rosterStore } from '../../stores/roster-store';
import { marketStore } from '../../stores/market-store';
import { SaveController } from '../../query/save-controller';
import type { SaveSend } from '../../query/save-controller';
import { RpcError, errorText } from '../../net/errors';
import { decodeMarketInstallOutput } from '../../contract/decode-market';
import type { MarketSkillView, MarketRoutineView } from '../../contract/decode-market';
import { MarkdownText } from '../chat/bubble-markdown';
import type { ThreadRoute } from '../chat/thread-route';
import { installInput, installTapDecision, isMarketplaceChanged, listingForSlug,
  listingHasNewerVersion } from './market-rules';
import type { MarketListingResultView } from '../../contract/decode-market';
import { formatCron } from '../routines/routine-schedule';
import { routineCronLabels } from '../routines/routine-presenters';
import { routineTextValue } from '../routines/routine-rules';

@ComponentV2
export struct MarketBotPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param slug: string = '';
  @Local changed: string = '';
  private active: boolean = false;
  @Local install: SaveController = new SaveController({
    save: async (input: Record<string, Object>, send: SaveSend): Promise<void> => {
      const output = decodeMarketInstallOutput(await send('botMarketplace/install', input));
      if (output === null) {
        throw new RpcError('Unexpected response from the server');
      }
      // The install answer is the only fresh source of the bot's id: the page's listing still
      // reads botId null, and nothing re-reads it before onSaved runs.
      this.installedBotId = output.botId;
      this.installedBotName = output.botName;
    },
    stale: ['botMarketplace/catalog', 'botMarketplace/get', 'spaces/list'],
    onSaved: (): void => {
      // Backed out while the install was in flight: the page is gone.
      if (!this.active) {
        return;
      }
      // Install sends no roster signal, so the inbox needs this explicit re-read before the
      // early-return test below decides anything.
      void rosterStore.load();
      if (!this.active) {
        return;
      }
      const botId = this.installedBotId;
      if (botId === '') {
        return;
      }
      this.openBot(botId, this.rosterTitle(botId, this.installedBotName));
    },
    onFailed: (error: RpcError): void => {
      if (!this.active) {
        return;
      }
      if (isMarketplaceChanged(error)) {
        // The SaveController already wrote the server's refusal into error; this page shows
        // its own copy, so forget it and refresh the listing the user is looking at. The
        // refused version stays un-submittable until a read confirms a fresh one.
        this.install.reset();
        this.changed = MARKET_BOT_UPDATED_NOTICE;
        marketStore.markListingStale();
        void marketStore.loadListing(this.slug);
      } else {
        this.changed = '';
        this.installError = errorText(error, MARKET_COULD_NOT_ADD);
      }
    },
  });
  /** The failure copy of the last install attempt (the changed copy lives in `changed`). */
  @Local installError: string = '';
  /** The install answer's bot, consumed by onSaved for the handoff to the chat. */
  private installedBotId: string = '';
  private installedBotName: string = '';

  aboutToAppear(): void {
    this.active = true;
    marketStore.start();
    void marketStore.loadListing(this.slug);
    void marketStore.load();
    void rosterStore.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    marketStore.stop();
  }

  /** The roster's current name for an installed bot, or the listing's when the roster has none. */
  private rosterTitle(botId: string, listingName: string): string {
    for (const bot of rosterStore.bots) {
      if (bot.id === botId) {
        return bot.name;
      }
    }
    return listingName;
  }

  /** Leaves the whole stack behind: back from the chat lands on the inbox. */
  private openBot(botId: string, title: string): void {
    const route: ThreadRoute = {
      botId: botId,
      groupId: '',
      title: title,
      spaceId: selectedSpaceId(),
    };
    this.stack.clear();
    this.stack.pushPathByName('chat', route);
  }

  private installNow(listing: MarketListingResultView): void {
    this.installError = '';
    this.changed = '';
    this.installedBotId = '';
    this.installedBotName = '';
    this.install.run(installInput(listing.listing.id, listing.listing.version));
  }

  private openInstalled(): void {
    const listing = this.currentListing();
    if (listing === null || listing.botId === null) {
      return;
    }
    this.openBot(listing.botId, this.rosterTitle(listing.botId, listing.listing.name));
  }

  private openRoutines(): void {
    const listing = this.currentListing();
    if (listing === null || listing.botId === null) return;
    const route: ThreadRoute = {
      botId: listing.botId, groupId: '',
      title: this.rosterTitle(listing.botId, listing.listing.name),
      name: this.rosterTitle(listing.botId, listing.listing.name), spaceId: selectedSpaceId(),
    };
    this.stack.pushPathByName('routines', route);
  }

  private routineSchedule(routine: MarketRoutineView): string {
    const schedule = routine.crons.map((cron: string): string => formatCron(cron, routineCronLabels())).join(', ');
    return t('{schedule}, paused until you turn it on', routineTextValue('schedule', schedule));
  }

  /** The listing this page may show and act on: the store's only when it answers this page's
   *  route slug, so another visit's rows can never render or feed a write here. */
  private currentListing(): MarketListingResultView | null {
    return listingForSlug(marketStore.listing, marketStore.listingSlug, this.slug);
  }

  @Builder
  headerRow() {
    Row({ space: 12 }) {
      SymbolGlyph($r('sys.symbol.chevron_left'))
        .fontSize('24vp')
        .fontColor([appearance.tokens().foreground])
        .padding({ left: 8, right: 8 })
        .accessibilityText(t('Back'))
        .onClick((): void => {
          this.stack.pop();
        })
      Text(MARKET_BOT)
        .fontSize(typeScale.title.fontSize)
        .fontWeight(FontWeight.Bold)
        .fontColor(appearance.tokens().foreground)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 8, right: 16, top: 12, bottom: 8 })
  }

  @Builder
  listingBody(listing: MarketListingResultView) {
    Row({ space: 16 }) {
      ChatAvatar({ kind: 'bot', name: listing.listing.name, color: '', diameter: 56 })
      Column({ space: 4 }) {
        Text(listing.listing.name)
          .fontSize(typeScale.headline.fontSize)
          .fontWeight(FontWeight.Bold)
          .fontColor(appearance.tokens().foreground)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(this.categoryLabel(listing.listing.category))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .width('100%')
        Text(`${listing.listing.authorName}, ${listing.listing.license}`)
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    if (listingHasNewerVersion(listing.installedVersion, listing.listing.version)) {
      Column({ space: 4 }) {
        Text(MARKET_NEWER_VERSION_NOTICE)
          .fontSize(typeScale.body.fontSize)
          .fontWeight(FontWeight.Medium)
          .fontColor(appearance.tokens().foreground)
          .width('100%')
        if (listing.listing.versionNote !== null) {
          Text(listing.listing.versionNote)
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .width('100%')
        }
      }
      .width('100%')
      .padding(16)
      .backgroundColor(appearance.tokens().card)
      .borderRadius(12)
    }
    Text(listing.listing.description)
      .fontSize(typeScale.body.fontSize)
      .fontColor(appearance.tokens().foreground)
      .width('100%')
    Column({ space: 8 }) {
      Text(MARKET_WHAT_YOU_GET)
        .fontSize(typeScale.secondary.fontSize)
        .fontColor(appearance.tokens().mutedForeground)
        .width('100%')
      ForEach(listing.listing.outcomes, (outcome: string): void => {
        Text(outcome)
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().foreground)
          .width('100%')
      }, (outcome: string): string => outcome)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    ErrorText({ message: this.changed })
    ErrorText({ message: this.installError })
    if (marketStore.listingError) {
      // A re-read of the very listing on screen failed: its rows stay painted, so the failure
      // needs its own inline notice and Retry (the page-level error branch only shows when the
      // read left no listing at all).
      Column({ space: 8 }) {
        ErrorText({ message: marketStore.listingError })
        ActionButton({
          label: t('Retry'),
          kind: 'secondary',
          onTap: (): void => {
            void marketStore.loadListing(this.slug);
          },
        })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    ActionButton({
      label: listing.botId !== null ? t('Open') : ADD_BOT,
      busy: this.install.pending,
      // A re-read is refetching the version this button would send (412, install): the shown
      // one is stale, so the button waits rather than re-submitting it — and it stays disabled
      // while a refused version awaits confirmation, even when the re-read has failed.
      disabled: marketStore.listingLoading || marketStore.listingStale,
      onTap: (): void => {
        // The live store value, not the builder's snapshot: after a listing_changed re-read the
        // label's condition may not have re-run, and the install must send the shown version.
        const current = this.currentListing();
        // The refusal gate again, past the disabled state: a version the server has refused
        // once is never sent again until a read confirms a fresh one (installTapDecision).
        const decision = installTapDecision(current, marketStore.listingStale);
        if (decision === 'open') {
          this.openInstalled();
        } else if (decision === 'send') {
          this.installNow(current!);
        }
      },
    })
    if (listing.botId !== null && listing.listing.routines.length > 0) {
      ActionButton({
        label: t('Routines'), kind: 'secondary',
        onTap: (): void => { this.openRoutines(); },
      })
    }
    Column({ space: 8 }) {
      MarkdownText({ text: listing.listing.sample, color: appearance.tokens().foreground })
      Text(MARKET_DEMO_DATA_NOTE)
        .fontSize(typeScale.caption.fontSize)
        .fontColor(appearance.tokens().mutedForeground)
        .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(16)
    .backgroundColor(appearance.tokens().card)
    .borderRadius(12)
    if (listing.listing.skills.length > 0 || listing.listing.routines.length > 0) {
      Column({ space: 8 }) {
        Text(t('Adds'))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .width('100%')
        ForEach(listing.listing.skills, (skill: MarketSkillView): void => {
          Column({ space: 2 }) {
            Text(skill.name)
              .fontSize(typeScale.body.fontSize)
              .fontWeight(FontWeight.Medium)
              .fontColor(appearance.tokens().foreground)
              .width('100%')
            Text(skill.description)
              .fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().mutedForeground)
              .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }, (skill: MarketSkillView): string => `skill:${skill.name}`)
        ForEach(listing.listing.routines, (routine: MarketRoutineView): void => {
          Column({ space: 3 }) {
            Text(routine.name)
              .fontSize(typeScale.body.fontSize)
              .fontWeight(FontWeight.Medium)
              .fontColor(appearance.tokens().foreground)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            Text(this.routineSchedule(routine))
              .fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().mutedForeground)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }, (routine: MarketRoutineView): string => `routine:${routine.name}`)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  private categoryLabel(category: string): string {
    if (category === 'personal') {
      return t('Personal');
    }
    if (category === 'engineering') {
      return MARKET_CATEGORY_ENGINEERING;
    }
    if (category === 'sales') {
      return MARKET_CATEGORY_SALES;
    }
    return MARKET_CATEGORY_OPERATIONS;
  }

  build() {
    NavDestination() {
      Column() {
        this.headerRow()
        if (marketStore.listingLoading && this.currentListing() === null) {
          Row() {
            LoadingProgress()
              .width(28)
              .height(28)
              .color(appearance.tokens().foreground)
          }
          .width('100%')
          .padding(30)
          .justifyContent(FlexAlign.Center)
        } else if (marketStore.listingError && this.currentListing() === null) {
          Column({ space: 16 }) {
            ErrorText({ message: marketStore.listingError })
            ActionButton({
              label: t('Retry'),
              kind: 'secondary',
              onTap: (): void => {
                void marketStore.loadListing(this.slug);
              },
            })
          }
          .width('100%')
          .padding(20)
        } else if (this.currentListing() !== null) {
          Scroll() {
            Column({ space: 16 }) {
              this.listingBody(this.currentListing()!)
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 8, bottom: 24 })
          }
          .layoutWeight(1)
          .width('100%')
          .scrollBar(BarState.Off)
          .align(Alignment.Top)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
  }
}
