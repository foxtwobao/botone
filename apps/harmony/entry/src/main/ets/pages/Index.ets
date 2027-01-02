// Navigation root (design §6.2): one Navigation + NavPathStack. The session phase picks the
// root screen — sign-in, or the inbox once signed in. Account, archived and server are pushed
// destinations; system back is Navigation's own.
import BuildProfile from 'BuildProfile';
import { app } from '../app/app-state';
import { currentSessionGeneration, loadSessionToken, selectedSpaceId, subscribeSession,
  subscribeSpaceSelection } from '../net/session';
import { currentApiBase } from '../net/server-store';
import { foreground } from '../realtime/foreground';
import { modelAccountStore } from '../stores/model-account-store';
import { appearance } from '../uikit/theme';
import { SignInPage } from '../features/signin/SignInPage';
import { InboxPage } from '../features/inbox/InboxPage';
import { NewSectionPage } from '../features/inbox/NewSectionPage';
import { NewSpacePage } from '../features/spaces/NewSpacePage';
import { SearchPage } from '../features/search/SearchPage';
import { SettingsPage } from '../features/settings/SettingsPage';
import { GeneralPage } from '../features/settings/GeneralPage';
import { LanguagePage } from '../features/settings/LanguagePage';
import { LabsPage } from '../features/settings/LabsPage';
import { FeedbackPage } from '../features/settings/feedback/FeedbackPage';
import { SpendingLimitPage } from '../features/settings/spending/SpendingLimitPage';
import { BillingPage } from '../features/settings/billing/BillingPage';
import { PaywallPage } from '../features/settings/billing/PaywallPage';
import { WalletPage } from '../features/settings/billing/WalletPage';
import { InvitePage } from '../features/settings/billing/InvitePage';
import { ArchivedPage } from '../features/archived/ArchivedPage';
import { ServerPage } from '../features/server/ServerPage';
import { SsoPage } from '../features/signin/SsoPage';
import { VoicePage } from '../features/settings/VoicePage';
import { VoicePlayerBar } from '../features/chat/voice-player-bar';
import { ThreadPage } from '../features/chat/ThreadPage';
import type { ThreadRoute } from '../features/chat/thread-route';
import { i18nStore } from '../i18n/i18n';
import { isRtlLocale } from '../i18n/ui-locale';
import { NewGroupPage } from '../features/groups/NewGroupPage';
import { GroupSettingsPage } from '../features/groups/GroupSettingsPage';
import { NewBotPage } from '../features/bots/NewBotPage';
import { BotProfilePage } from '../features/bots/BotProfilePage';
import { ComputerPage } from '../features/computers/ComputerPage';
import { ComputersPage } from '../features/computers/ComputersPage';
import { ComputerUpdateProgress } from '../features/computers/ComputerUpdateProgress';
import { BoardPage } from '../features/tasks/BoardPage';
import { CollectionsPage } from '../features/tasks/CollectionsPage';
import { AgentImportPage } from '../features/bots/import/AgentImportPage';
import { BotSettingsPage } from '../features/bots/BotSettingsPage';
import { BotModelPage } from '../features/bots/BotModelPage';
import { ModelsPage } from '../features/models/ModelsPage';
import { ModelConnectionPage } from '../features/models/ModelConnectionPage';
import { ModelPickerPage } from '../features/models/ModelPickerPage';
import { ModelSettingsPage } from '../features/models/ModelSettingsPage';
import { ChatModelPage } from '../features/models/ChatModelPage';
import { ModelAccountPage } from '../features/models/account/ModelAccountPage';
import { ModelAuthorizationPage } from '../features/models/account/ModelAuthorizationPage';
import { AccountAuthorizationPrompt, pushModelAccount } from '../features/models/account/account-authorization-recovery';
import type { ModelAccountStatusView } from '../features/models/account/model-account-protocol';
import { ArtifactsPage } from '../features/artifacts/ArtifactsPage';
import { ArtifactPage } from '../features/artifacts/ArtifactPage';
import { ApprovalsPage } from '../features/approvals/ApprovalsPage';
import { ApprovalRuleAddPage } from '../features/approvals/ApprovalRuleAddPage';
import { IntegrationsPage } from '../features/integrations/catalog/IntegrationsPage';
import { PluginPage } from '../features/integrations/plugins/PluginPage';
import { pluginOpenParams } from '../features/integrations/plugins/plugin-navigation';
import { SkillsPage } from '../features/integrations/skills/SkillsPage';
import { SkillPage } from '../features/integrations/skills/SkillPage';
import { McpServerPage } from '../features/integrations/mcp/McpServerPage';
import { McpAccountForm } from '../features/integrations/mcp/McpAccountForm';
import { ToolSourcePage } from '../features/integrations/sources/ToolSourcePage';
import { ImageViewerPage } from '../features/chat/ImageViewerPage';
import { MarketPage } from '../features/market/MarketPage';
import { MarketBotPage } from '../features/market/MarketBotPage';
import { BotTemplatesPage } from '../features/bots/templates/BotTemplatesPage';
import { BotTemplatePage } from '../features/bots/templates/BotTemplatePage';
import { BotTemplateSharePage } from '../features/bots/templates/BotTemplateSharePage';
import { RoutinesPage } from '../features/routines/RoutinesPage';
import { RoutinePage } from '../features/routines/RoutinePage';
import { RoutineRunsPage } from '../features/routines/RoutineRunsPage';
import { NewOrganizationPage } from '../features/organizations/NewOrganizationPage';
import { OrganizationSettingsPage } from '../features/organizations/OrganizationSettingsPage';
import { OrganizationMembersPage } from '../features/organizations/OrganizationMembersPage';
import { OrganizationModelsPage } from '../features/organizations/OrganizationModelsPage';
import { OrganizationIntegrationsPage } from '../features/organizations/OrganizationIntegrationsPage';
import { OrganizationActivityPage } from '../features/organizations/OrganizationActivityPage';
import { PagesPage } from '../features/pages/PagesPage';
import { PagePage } from '../features/pages/PagePage';
import { PageReviewPage } from '../features/pages/PageReviewPage';
import { PageSharePage } from '../features/pages/PageSharePage';
import { SharedPagesPage } from '../features/pages/SharedPagesPage';
import { ShareTargetSheet } from '../features/chat/share-target-sheet';
import { incomingShare } from '../stores/incoming-share-store';
import { clearSmokeNavigation, consumeSmokeNavigation } from '../app/navigation-smoke';
import { smokeNavigationEnabled } from '../app/navigation-smoke-rules';

@Entry
@ComponentV2
struct Index {
  private stack: NavPathStack = new NavPathStack();
  private offAccountSession: (() => void) | null = null;
  private offAccountSpace: (() => void) | null = null;
  private offAccountForeground: (() => void) | null = null;
  private offAccountStatus: (() => void) | null = null;
  private offAccountPhase: (() => void) | null = null;
  private offAccountServer: (() => void) | null = null;
  private offAccountShare: (() => void) | null = null;
  private accountAuthorization: AccountAuthorizationPrompt = new AccountAuthorizationPrompt({
    signedIn: async (): Promise<boolean> => (await loadSessionToken()).length > 0,
    readConfig: () => modelAccountStore.authorizationConfig(selectedSpaceId()),
    readStatus: () => modelAccountStore.requestStatus(selectedSpaceId()),
    sessionKey: (): string => `${currentApiBase()}:${currentSessionGeneration()}`,
    currentRoute: (): string => {
      if (incomingShare.pending !== null) return 'share';
      if (app.phase === 'signIn') return 'signIn';
      const names = this.stack.getAllPathName();
      return names.length > 0 ? names[names.length - 1] : 'inbox';
    },
    open: (): void => {
      pushModelAccount((name: string, route: ThreadRoute): void => { this.stack.pushPathByName(name, route); });
    },
  });

  private syncSmokeNavigation(): void {
    if (!smokeNavigationEnabled(BuildProfile.DEBUG, app.phase)) {
      if (BuildProfile.DEBUG) clearSmokeNavigation();
      return;
    }
    consumeSmokeNavigation(this.stack);
  }

  aboutToAppear(): void {
    // Device smoke drives real destinations through this same stack without adding product-only entries.
    AppStorage.setOrCreate<NavPathStack>('rakazo.navigation.stack', this.stack);
    this.syncSmokeNavigation();
    this.offAccountSession = subscribeSession((): void => { void this.accountAuthorization.refresh(); });
    this.offAccountSpace = subscribeSpaceSelection((): void => { void this.accountAuthorization.refresh(); });
    this.offAccountForeground = foreground.subscribe((active: boolean): void => {
      if (active) void this.accountAuthorization.refresh();
    });
    this.offAccountStatus = modelAccountStore.subscribeStatus((status: ModelAccountStatusView): void => {
      this.accountAuthorization.acceptStatus(status);
    });
    this.offAccountPhase = app.subscribePhase((): void => {
      this.accountAuthorization.routeChanged();
      this.syncSmokeNavigation();
    });
    this.offAccountServer = app.subscribeServer((): void => { void this.accountAuthorization.refresh(); });
    this.offAccountShare = incomingShare.subscribe((): void => { this.accountAuthorization.routeChanged(); });
    const interception: NavigationInterception = {
      didShow: (_from: NavDestinationContext | NavBar, _to: NavDestinationContext | NavBar): void => {
        this.accountAuthorization.routeChanged();
      },
    };
    this.stack.setInterception(interception);
    void this.accountAuthorization.refresh();
  }

  aboutToDisappear(): void {
    this.accountAuthorization.cancel();
    this.offAccountSession?.();
    this.offAccountSpace?.();
    this.offAccountForeground?.();
    this.offAccountStatus?.();
    this.offAccountPhase?.();
    this.offAccountServer?.();
    this.offAccountShare?.();
    this.offAccountSession = null;
    this.offAccountSpace = null;
    this.offAccountForeground = null;
    this.offAccountStatus = null;
    this.offAccountPhase = null;
    this.offAccountServer = null;
    this.offAccountShare = null;
    this.stack.setInterception({});
  }

  @Builder
  shareTarget() {
    ShareTargetSheet({ stack: this.stack })
  }

  @Builder
  destinations(name: string, route: ThreadRoute) {
    if (name === 'newSection') {
      NewSectionPage({ stack: this.stack, route: route })
    } else if (name === 'newSpace') {
      NewSpacePage({ stack: this.stack })
    } else if (name === 'search') {
      SearchPage({ stack: this.stack })
    } else if (name === 'server') {
      ServerPage({ stack: this.stack })
    } else if (name === 'sso') {
      // The in-app incognito auth session; its route param carries the proxy URL.
      SsoPage({ stack: this.stack })
    } else if (name === 'archived') {
      ArchivedPage({ stack: this.stack, organizationId: route?.organizationId ?? '' })
    } else if (name === 'settings') {
      // B10: `usage` opens the usage view, which also lists single models.
      SettingsPage({ stack: this.stack, focus: route?.focus ?? '' })
    } else if (name === 'general') {
      GeneralPage({ stack: this.stack })
    } else if (name === 'language') {
      LanguagePage({ stack: this.stack })
    } else if (name === 'labs') {
      LabsPage({ stack: this.stack })
    } else if (name === 'feedback') {
      FeedbackPage({ stack: this.stack })
    } else if (name === 'spendingLimit') {
      SpendingLimitPage({ stack: this.stack })
    } else if (name === 'billing') {
      BillingPage({ stack: this.stack })
    } else if (name === 'paywall') {
      PaywallPage({ stack: this.stack })
    } else if (name === 'wallet') {
      WalletPage({ stack: this.stack })
    } else if (name === 'invite') {
      InvitePage({ stack: this.stack })
    } else if (name === 'voice') {
      VoicePage({ stack: this.stack })
    } else if (name === 'board') {
      BoardPage({ stack: this.stack })
    } else if (name === 'collections') {
      CollectionsPage({ stack: this.stack, collectionId: route?.collectionId ?? '' })
    } else if (name === 'agentImport') {
      AgentImportPage({ stack: this.stack })
    } else if (name === 'models') {
      ModelsPage({ stack: this.stack, spaceId: route.spaceId ?? '' })
    } else if (name === 'modelConnection') {
      ModelConnectionPage({ stack: this.stack, requestId: route.requestId ?? '' })
    } else if (name === 'modelAccount') {
      ModelAccountPage({
        stack: this.stack, spaceId: route.spaceId ?? '', modelAccountError: route.modelAccountError ?? '',
      })
    } else if (name === 'modelAuthorization') {
      ModelAuthorizationPage({ stack: this.stack })
    } else if (name === 'modelPicker') {
      ModelPickerPage({ stack: this.stack, requestId: route.requestId ?? '' })
    } else if (name === 'modelSettings') {
      ModelSettingsPage({
        stack: this.stack, credentialId: route.credentialId ?? '', modelId: route.modelId ?? '',
        spaceId: route.spaceId ?? '',
      })
    } else if (name === 'chatModel') {
      ChatModelPage({ stack: this.stack, botId: route.botId, spaceId: route.spaceId ?? '' })
    } else if (name === 'approvals') {
      ApprovalsPage({ stack: this.stack, spaceId: route.spaceId ?? '' })
    } else if (name === 'approvalRuleAdd') {
      ApprovalRuleAddPage({ stack: this.stack, spaceId: route.spaceId ?? '' })
    } else if (name === 'integrations' || name === 'integrationSetup') {
      // The legacy setup route is an alias, not an extra intermediate page on the stack.
      IntegrationsPage({
        stack: this.stack, routeApp: route.app ?? '', spaceId: route.spaceId ?? '', preferredBotId: route.botId,
      })
    } else if (name === 'plugin') {
      if (route.source && route.installedSource && route.title) {
        PluginPage({
          stack: this.stack, request: pluginOpenParams(route), spaceId: route.spaceId ?? '', preferredBotId: route.botId,
        })
      } else {
        IntegrationsPage({ stack: this.stack, routeApp: '', spaceId: route.spaceId ?? '', preferredBotId: route.botId })
      }
    } else if (name === 'skills') {
      SkillsPage({ stack: this.stack, spaceId: route.spaceId ?? '' })
    } else if (name === 'skill') {
      SkillPage({ stack: this.stack, skillId: route.skillId ?? '', spaceId: route.spaceId ?? '' })
    } else if (name === 'mcpServer') {
      if (route.accountOf) {
        McpAccountForm({ stack: this.stack, parentId: route.accountOf, spaceId: route.spaceId ?? '' })
      } else {
        McpServerPage({ stack: this.stack, serverId: route.serverId ?? '', spaceId: route.spaceId ?? '' })
      }
    } else if (name === 'toolSource') {
      ToolSourcePage({ stack: this.stack, sourceId: route.sourceId ?? '', spaceId: route.spaceId ?? '' })
    } else if (name === 'artifacts') {
      ArtifactsPage({ stack: this.stack, botId: route.botId })
    } else if (name === 'artifact') {
      ArtifactPage({ stack: this.stack, artifactId: route.artifactId ?? '', version: route.version ?? 0,
        exact: route.exact === true, gallery: route.gallery ?? '' })
    } else if (name === 'image') {
      ImageViewerPage({ stack: this.stack, artifactId: route.artifactId ?? '', name: route.title,
        mimeType: route.mimeType ?? 'image/png', botId: route.botId, groupId: route.groupId,
        messageId: route.messageId ?? '', threadId: route.threadId ?? '', gallery: route.gallery ?? '' })
    } else if (name === 'newBot') {
      NewBotPage({ stack: this.stack, spaceId: route.spaceId ?? '' })
    } else if (name === 'computer') {
      ComputerPage({
        stack: this.stack, botId: route.botId, name: route.name ?? route.title, spaceId: route.spaceId ?? '',
      })
    } else if (name === 'computers') {
      ComputersPage({ stack: this.stack })
    } else if (name === 'botProfile') {
      BotProfilePage({
        stack: this.stack, botId: route.botId, name: route.name ?? route.title, spaceId: route.spaceId ?? '',
      })
    } else if (name === 'botSettings') {
      BotSettingsPage({ stack: this.stack, botId: route.botId, spaceId: route.spaceId ?? '' })
    } else if (name === 'botModel') {
      BotModelPage({ stack: this.stack, botId: route.botId, spaceId: route.spaceId ?? '',
        requestId: route.requestId ?? '' })
    } else if (name === 'newGroup') {
      NewGroupPage({ stack: this.stack })
    } else if (name === 'market') {
      MarketPage({ stack: this.stack })
    } else if (name === 'marketBot') {
      MarketBotPage({ stack: this.stack, slug: route.slug ?? '' })
    } else if (name === 'botTemplates') {
      BotTemplatesPage({ stack: this.stack })
    } else if (name === 'botTemplate') {
      BotTemplatePage({ stack: this.stack, templateId: route.templateId ?? '' })
    } else if (name === 'botTemplateShare') {
      BotTemplateSharePage({ stack: this.stack, botId: route.botId })
    } else if (name === 'pages') {
      PagesPage({
        stack: this.stack, botId: route.botId, groupId: route.groupId, spaceId: route.spaceId ?? '',
      })
    } else if (name === 'page') {
      PagePage({
        stack: this.stack, pageId: route.pageId ?? '', spaceId: route.spaceId ?? '', widgetOpen: route.widgetOpen ?? '', dark: appearance.dark,
      })
    } else if (name === 'pageReview') {
      PageReviewPage({
        stack: this.stack, pageId: route.pageId ?? '', spaceId: route.spaceId ?? '',
        commentsFirst: route.pageComments ?? false, dark: appearance.dark,
        initialSelection: route.pageSelection ?? null, selectionVersion: route.version ?? 0,
      })
    } else if (name === 'pageShare') {
      PageSharePage({ stack: this.stack, pageId: route.pageId ?? '', spaceId: route.spaceId ?? '' })
    } else if (name === 'sharedPages') {
      SharedPagesPage({ stack: this.stack, spaceId: route?.spaceId ?? selectedSpaceId() })
    } else if (name === 'routines') {
      RoutinesPage({
        stack: this.stack, botId: route.botId, name: route.name ?? route.title,
        spaceId: route.spaceId ?? '',
      })
    } else if (name === 'routine') {
      RoutinePage({
        stack: this.stack, botId: route.botId, botName: route.botName ?? route.name ?? route.title,
        routineId: route.routineId ?? '', origin: route.origin ?? '', copyOf: route.copyOf ?? '',
        spaceId: route.spaceId ?? '',
      })
    } else if (name === 'routineRuns') {
      RoutineRunsPage({
        stack: this.stack, routineId: route.routineId ?? '',
        botName: route.botName ?? route.name ?? route.title, spaceId: route.spaceId ?? '',
      })
    } else if (name === 'groupSettings') {
      GroupSettingsPage({ stack: this.stack, groupId: route.groupId, spaceId: route.spaceId ?? '' })
    } else if (name === 'newOrganization') {
      NewOrganizationPage({ stack: this.stack })
    } else if (name === 'organization') {
      // B13: the active organization; its sub-pages take the one to show by id.
      OrganizationSettingsPage({ stack: this.stack, deleteOrganization: route?.deleteOrganization === true })
    } else if (name === 'organizationMembers') {
      OrganizationMembersPage({ stack: this.stack, organizationId: route?.organizationId ?? '' })
    } else if (name === 'organizationModels') {
      OrganizationModelsPage({ stack: this.stack, organizationId: route?.organizationId ?? '' })
    } else if (name === 'organizationIntegrations') {
      OrganizationIntegrationsPage({ stack: this.stack, organizationId: route?.organizationId ?? '' })
    } else if (name === 'organizationActivity') {
      OrganizationActivityPage({ stack: this.stack })
    } else if (name === 'chat') {
      // A chat belongs to the Space it was opened in; a switch drops the old stack (A2), so
      // rendering one from another Space is a defensive refusal, never a normal path.
      if (route.spaceId === undefined || route.spaceId === selectedSpaceId()) {
        ThreadPage({
          stack: this.stack,
          botId: route.botId,
          groupId: route.groupId,
          title: route.title,
          route: route,
        })
      }
    }
  }

  build() {
    Column() {
    Navigation(this.stack) {
      if (app.phase === 'signIn') {
        SignInPage({ stack: this.stack })
      } else if (app.phase === 'me') {
        InboxPage({ stack: this.stack })
      } else {
        Column() {
          LoadingProgress()
            .width(40)
            .height(40)
            .color(appearance.tokens().foreground)
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
      }
    }
    .navDestination(this.destinations)
    .hideTitleBar(true)
    .mode(NavigationMode.Stack)
    .backgroundColor(appearance.tokens().background)
    .layoutWeight(1)
    ComputerUpdateProgress()
    VoicePlayerBar()
    }
    .width('100%')
    .height('100%')
    // B10: Arabic and Hebrew read right to left; the layout follows the app language only.
    .direction(isRtlLocale(i18nStore.locale) ? Direction.Rtl : Direction.Ltr)
    .backgroundColor(appearance.tokens().background)
    .bindSheet(app.phase === 'me' && app.me !== null && incomingShare.pending !== null, this.shareTarget(), {
      height: SheetSize.MEDIUM,
      showClose: false,
      onWillDismiss: (action: DismissSheetAction): void => { incomingShare.cancel(); action.dismiss(); },
    })
  }
}
