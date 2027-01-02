// Composition root (design §6.3): one observable app state the pages render. The backend owns
// orchestration; the pages express intent. Session changes (sign-out, server rejection, switch)
// drive the screen through the session listener, never through polling.
import { common, Want } from '@kit.AbilityKit';
import { rpc, setUpdateHandler } from '../net/rpc';
import { RpcError, errorText } from '../net/errors';
import { decodeMe, decodeSpaceNavigation, decodeSpaceSummaries } from '../contract/decode';
import type { MeView } from '../contract/decode';
import {
  currentSessionGeneration,
  loadSessionToken,
  selectedSpaceId,
  setSelectedSpace,
  subscribeSession,
} from '../net/session';
import { loadSelectedSpace } from '../net/space-selection';
import { clearLastBot } from '../net/last-bot';
import { currentApiBase, initServerStore } from '../net/server-store';
import { flushPendingSignOut } from '../net/sign-out';
import type { SignOutContext } from '../net/sign-out';
import { clearArtifactCache } from '../net/artifact-cache';
import { cleanAttachmentDirectory, draftDirectory } from '../thread/attachment-files';
import { loadI18n } from '../i18n/i18n';
import { initReturningUser, rememberSignedIn } from '../features/signin/returning-user';
import { appearance } from '../uikit/theme';
import { queryCache } from '../query/query-cache';
import { rosterStore } from '../stores/roster-store';
import { archivedStore } from '../stores/archived-store';
import { settingsStore } from '../stores/settings-store';
import { incomingShare } from '../stores/incoming-share-store';
import { spaceStore } from '../stores/space-store';
import { composerModelPickerPreference } from '../stores/composer-model-picker-preference';
import { devicePreferences } from '../features/settings/device/device-preferences';
import { initLinkSites } from '../net/link-sites';
import { linkTrust } from '../net/link-trust';
import { outbox } from '../outbox/outbox';
import { sweepOutbox } from '../outbox/outbox-disk';
import { initSavedChats, refreshSavedChatsSession, readSavedInbox, savedDefaultSpace, writeSavedInbox } from '../features/inbox/saved-chats';

export type AppPhaseListener = (phase: string) => void;
export type AppServerListener = (serverBase: string) => void;

@ObservedV2
export class AppState {
  /** loading | signIn | me */
  @Trace phase: string = 'loading';
  @Trace me: MeView | null = null;
  @Trace spaceName: string = '';
  @Trace meError: string = '';
  @Trace meLoading: boolean = false;
  @Trace updateRequired: boolean = false;
  /** Observable mirror of the server store's address so screens refresh after a switch. */
  @Trace serverBase: string = '';
  private context: common.UIAbilityContext | null = null;
  private unwatchSession: (() => void) | null = null;
  private phaseListeners: Set<AppPhaseListener> = new Set<AppPhaseListener>();
  private serverListeners: Set<AppServerListener> = new Set<AppServerListener>();

  subscribePhase(listener: AppPhaseListener): () => void {
    this.phaseListeners.add(listener);
    return (): void => { this.phaseListeners.delete(listener); };
  }

  subscribeServer(listener: AppServerListener): () => void {
    this.serverListeners.add(listener);
    return (): void => { this.serverListeners.delete(listener); };
  }

  private setPhase(next: string): void {
    if (this.phase === next) return;
    this.phase = next;
    for (const listener of this.phaseListeners) listener(next);
  }

  private setServerBase(next: string): void {
    if (this.serverBase === next) return;
    this.serverBase = next;
    for (const listener of this.serverListeners) listener(next);
  }

  /** Called after a committed server switch; screens watching serverBase re-read. The commit is
   *  the point past the old session's clear, so the unsent messages clear here too (B3): a
   *  failed switch rolls back above and never reaches this. */
  noteServerChanged(): void {
    const switched = this.serverBase !== currentApiBase();
    this.setServerBase(currentApiBase());
    if (switched) {
      outbox.clearAll();
    }
  }

  /** Stops the global session listener so instrumented tests own the session without the app reacting. */
  detach(): void {
    this.unwatchSession?.();
    this.unwatchSession = null;
  }

  /** The ability context the platform kits bind their system pages and dialogs to. */
  abilityContext(): common.UIAbilityContext | null {
    return this.context;
  }

  async bootstrap(context: common.UIAbilityContext): Promise<void> {
    this.context = context;
    clearArtifactCache(context);
    cleanAttachmentDirectory(draftDirectory(context));
    outbox.init(context);
    sweepOutbox(context);
    appearance.update(context.config.colorMode);
    setUpdateHandler((): void => {
      this.updateRequired = true;
    });
    this.unwatchSession = this.watchSession();
    linkTrust.followAccount((): MeView | null => this.me);
    // The public suffix list names the sites external links go to; a link asks until it loads.
    void initLinkSites(context);
    // The stores listen for roster signals and foreground catch-up; the screens own the stream
    // holder (RosterHolder), so it opens only while a signed-in screen is actually shown.
    rosterStore.start();
    archivedStore.start();
    settingsStore.start();
    try {
      await initServerStore(context);
      // The Space this person last chose outlives the process; a stale one is healed by the
      // first read's 401 recovery, and loadMe only falls back to the default when none is stored.
      await initSavedChats(context);
      const storedSpace = (await loadSelectedSpace()) || savedDefaultSpace();
      if (storedSpace) {
        setSelectedSpace(storedSpace);
      }
      await appearance.init(context);
      await loadI18n(context);
      await composerModelPickerPreference.init(context);
      await devicePreferences.init(context);
      initReturningUser(context);
    } catch (err) {
      this.setPhase('signIn');
      return;
    }
    this.setServerBase(currentApiBase());
    const token = await loadSessionToken();
    // Launch is a forced connectivity window for revocations a dying process left behind.
    const signOutContext: SignOutContext = { apiBase: currentApiBase(), activeToken: token };
    void flushPendingSignOut(signOutContext, true);
    if (token) {
      // A session on disk marks the person as returning, like any save does below.
      void rememberSignedIn();
      const cached = readSavedInbox();
      if (cached !== null) {
        const navigation: Record<string, Object> = {};
        navigation['spaces'] = cached.spaces;
        spaceStore.updateFromNavigation(null, decodeSpaceSummaries(navigation));
        spaceStore.noteSelection(cached.me.spaceId);
        void outbox.restore(currentApiBase(), cached.me.userId);
        this.setPhase('me');
      }
      await this.loadMe();
    } else {
      this.setPhase('signIn');
    }
  }

  /** Wires the session listener; the returned function stops it. Bootstrap calls this once. */
  watchSession(): () => void {
    return subscribeSession((): void => {
      this.sessionChanged();
    });
  }

  private sessionChanged(): void {
    // A session change crosses an auth boundary: forget every cached read and painted roster so
    // the next session never shows the previous owner's data (mobile clearQueries). The Space
    // selection is part of that boundary — the next account must not inherit this one's Space.
    queryCache.clear();
    // One reset path: the Space listener fires on the change below and clears the painted rows.
    setSelectedSpace('');
    if (this.context !== null) {
      clearArtifactCache(this.context);
    }
    spaceStore.reset();
    // Trusted link sites belong to the account that saved them.
    linkTrust.forget();
    void loadSessionToken().then((token: string): void => {
      if (!token) {
        incomingShare.cancel();
        void clearLastBot();
        this.me = null;
        this.spaceName = '';
        this.meError = '';
        this.setPhase('signIn');
      } else {
        // Marked on every save, like mobile's saveSessionToken: the next launch opens sign-in.
        void rememberSignedIn();
        if (this.phase === 'signIn') {
          // A sign-in or a rolled-back switch restored the session: the inbox owns the screen.
          void this.loadMe();
        }
      }
    });
  }

  /** Reads the account and the selected Space's navigation once; a late response from a changed
   *  session is dropped, and a stored Space the server refuses falls back to the default. */
  async loadMe(): Promise<void> {
    await refreshSavedChatsSession();
    if (this.meLoading) {
      return;
    }
    this.meLoading = true;
    this.meError = '';
    const generation = currentSessionGeneration();
    try {
      let meValue: Object;
      try {
        meValue = await rpc('me', {});
      } catch (err) {
        const error = err instanceof RpcError ? err as RpcError : null;
        // A stored Space the server no longer grants 401s the first read. The recovery already
        // cleared it and the session itself survived, so read again for the default Space.
        if (error === null || error.status !== 401 || selectedSpaceId()
          || !(await loadSessionToken())) {
          throw err as Error;
        }
        meValue = await rpc('me', {});
      }
      const me = decodeMe(meValue);
      if (me === null) {
        throw new RpcError('Unexpected response from the server');
      }
      if (generation !== currentSessionGeneration()) {
        return;
      }
      // The stored choice wins; only with none does the server's default Space become it.
      if (!selectedSpaceId()) {
        setSelectedSpace(me.spaceId);
      }
      const spacesValue = await rpc('spaces/list', {});
      if (generation !== currentSessionGeneration()) {
        return;
      }
      const navigation = decodeSpaceNavigation(spacesValue);
      // The same answer fills the Space screens: its name and every Space the person can open.
      spaceStore.updateFromNavigation(navigation, decodeSpaceSummaries(spacesValue));
      this.me = me;
      // The account is known: read the sites it opens without asking (B10).
      void linkTrust.load();
      writeSavedInbox(spacesValue, me.userId, me.name);
      this.spaceName = navigation !== null ? navigation.currentName : '';
      this.setPhase('me');
      // The account is known: mount this account's unsent messages from the disk queue (B3).
      void outbox.restore(currentApiBase(), me.userId);
    } catch (err) {
      if (generation !== currentSessionGeneration()) {
        return;
      }
      const error = err instanceof RpcError ? err as RpcError : null;
      // A 401 already cleared the session; the session listener owns the screen now.
      if (error !== null && error.status === 401) {
        return;
      }
      this.meError = errorText(error);
      this.setPhase('me');
    } finally {
      this.meLoading = false;
    }
  }

  /** Opens an HTTPS page in the system browser and reports whether a browser accepted it. */
  async openExternal(url: string): Promise<boolean> {
    if (this.context === null) {
      return false;
    }
    const want: Want = { action: 'ohos.want.action.viewData', uri: url };
    try {
      await this.context.startAbility(want);
      return true;
    } catch (err) {
      return false;
    }
  }

}

export const app: AppState = new AppState();
