import { app } from '../../app/app-state';
import { t } from '../../i18n/i18n';
import { captureContext, rpc } from '../../net/rpc';
import { RpcError, errorText } from '../../net/errors';
import { selectedSpaceId, subscribeSpaceSelection } from '../../net/session';
import { contextIsCurrent, currentScope } from '../../query/query-cache';
import { foreground } from '../../realtime/foreground';
import { subscribeRoster, subscribeSpaceChange } from '../../realtime/roster';
import type { ThreadRoute } from '../chat/thread-route';
import type { ModelMenuChoice } from '../models/ui/model-controls';
import { ModelPageHeader, ModelSettingsRow } from '../models/ui/model-controls';
import { askTargets, LatestRead } from './workspace-rules';
import type { WorkspaceBot } from './workspace-rules';

@ObservedV2
export class WorkspaceSession {
  @Trace bots: WorkspaceBot[] = [];
  @Trace botError: string = '';
  @Trace loadingBots: boolean = false;
  @Trace choosing: boolean = false;
  @Trace personal: boolean = false;
  private prompt: string = '';
  private scope: string = '';
  private cleanup: Array<() => void> = [];
  private botRead: LatestRead = new LatestRead();

  start(kinds: string[], refresh: () => void, reset: () => void): void {
    this.scope = currentScope();
    const catchUp = (): void => {
      if (!this.active()) return;
      void this.loadBots();
      refresh();
    };
    this.cleanup = [
      subscribeSpaceChange((kind: string): void => {
        if (this.active() && kinds.includes(kind)) refresh();
      }),
      subscribeRoster(catchUp),
      foreground.subscribe((shown: boolean): void => { if (shown) catchUp(); }),
      subscribeSpaceSelection((): void => {
        this.scope = currentScope();
        this.dismiss();
        this.bots = [];
        reset();
        catchUp();
      }),
    ];
    catchUp();
  }

  stop(): void {
    this.scope = '';
    for (const off of this.cleanup) off();
    this.cleanup = [];
    this.dismiss();
  }

  active(): boolean {
    return this.scope === currentScope();
  }

  async read(proc: string, input: Record<string, Object>): Promise<Object | null> {
    const context = await captureContext();
    if (!this.active() || !contextIsCurrent(context)) return null;
    const result = await rpc(proc, input, { context: context });
    return this.active() && contextIsCurrent(context) ? result : null;
  }

  async loadBots(): Promise<void> {
    const revision = this.botRead.begin();
    this.loadingBots = true;
    this.botError = '';
    try {
      const rows = await this.read('bots/list', {});
      if (!this.botRead.current(revision) || !Array.isArray(rows)) return;
      this.bots = (rows as WorkspaceBot[]).filter((bot: WorkspaceBot): boolean => !!bot.id && !!bot.name && !bot.archivedAt);
      if (!this.targets(this.personal).length) this.dismiss();
    } catch (err) {
      if (this.active() && this.botRead.current(revision)) {
        this.botError = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not load bots'));
      }
    } finally {
      if (this.botRead.current(revision)) this.loadingBots = false;
    }
  }

  owners(): ModelMenuChoice[] {
    return this.bots.map((bot: WorkspaceBot): ModelMenuChoice => ({ key: bot.id, label: bot.name }));
  }

  targets(personal: boolean): WorkspaceBot[] {
    return askTargets(this.bots, app.me?.userId ?? '', personal);
  }

  ask(stack: NavPathStack, text: string, personal: boolean): void {
    if (!this.active()) return;
    const targets = this.targets(personal);
    if (!targets.length) return;
    this.prompt = text;
    this.personal = personal;
    if (targets.length === 1) this.open(stack, targets[0].id);
    else this.choosing = true;
  }

  dismiss(): void {
    this.choosing = false;
    this.prompt = '';
  }

  open(stack: NavPathStack, id: string): void {
    const bot = this.targets(this.personal).find((target: WorkspaceBot): boolean => target.id === id);
    if (!bot || !this.active() || !this.prompt) return;
    const route: ThreadRoute = {
      botId: bot.id, groupId: '', title: bot.name, spaceId: selectedSpaceId(), share: { text: this.prompt, files: [] },
    };
    this.dismiss();
    stack.pushPathByName('chat', route);
  }
}

@ComponentV2
export struct AskBotSheet {
  @Require @Param session: WorkspaceSession;
  @Require @Param stack: NavPathStack;

  build() {
    Column() {
      ModelPageHeader({ title: t('Choose a bot'), onBack: (): void => { this.session.dismiss(); } })
      Scroll() {
        Column() {
          ForEach(this.session.targets(this.session.personal), (bot: WorkspaceBot) => {
            ModelSettingsRow({ title: bot.name, onTap: (): void => { this.session.open(this.stack, bot.id); } })
          }, (bot: WorkspaceBot): string => `${bot.id}:${bot.name}`)
        }.width('100%')
      }.layoutWeight(1)
    }.padding(16).height('100%')
  }
}
