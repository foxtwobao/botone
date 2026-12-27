// Bot-template list/detail reads and the per-bot sharing read. Signals and foreground invalidate;
// no timer polls the server. Request ids keep an older answer from overwriting a newer visit.
import { rpc } from '../net/rpc';
import type { RpcContext } from '../net/rpc';
import { RpcError, errorText } from '../net/errors';
import { queryCache } from '../query/query-cache';
import { foreground } from '../realtime/foreground';
import { subscribeSpaceChange } from '../realtime/roster';
import { selectedSpaceId, subscribeSession, subscribeSpaceSelection } from '../net/session';
import { decodeBotTemplateList, decodeBotTemplateSharing } from '../contract/decode-bot-templates';
import type { BotTemplateListingView, BotTemplateSharingView } from '../contract/decode-bot-templates';
import { decodeBotDetails } from '../contract/decode-bots';
import type { BotDetailsView } from '../contract/decode-bots';
import { t } from '../i18n/i18n';

const EMPTY_INPUT: Record<string, Object> = {};

@ObservedV2
export class BotTemplatesStore {
  @Trace templates: BotTemplateListingView[] = [];
  @Trace loading: boolean = false;
  @Trace loaded: boolean = false;
  @Trace error: string = '';
  private requestId: number = 0;
  private holds: number = 0;
  private unlisten: (() => void) | null = null;

  start(): void {
    this.holds += 1;
    if (this.unlisten !== null) return;
    const offSession = subscribeSession((): void => { this.reset(); });
    const offSpace = subscribeSpaceSelection((): void => { this.reset(); });
    const offRoster = subscribeSpaceChange((kind: string): void => {
      if (kind === 'botTemplates') void this.load();
    });
    const offForeground = foreground.subscribe((active: boolean): void => {
      if (active) void this.load();
    });
    this.unlisten = (): void => {
      offSession();
      offSpace();
      offRoster();
      offForeground();
    };
  }

  stop(): void {
    if (this.holds > 0) this.holds -= 1;
    if (this.holds === 0 && this.unlisten !== null) {
      this.unlisten();
      this.unlisten = null;
      this.reset();
    }
  }

  stopAll(): void {
    this.holds = 0;
    this.unlisten?.();
    this.unlisten = null;
    this.reset();
  }

  reset(): void {
    this.requestId += 1;
    this.templates = [];
    this.loading = false;
    this.loaded = false;
    this.error = '';
  }

  template(id: string): BotTemplateListingView | null {
    for (const template of this.templates) {
      if (template.id === id) return template;
    }
    return null;
  }

  async load(): Promise<boolean> {
    if (!selectedSpaceId()) return false;
    const requestId = ++this.requestId;
    this.loading = true;
    this.error = '';
    const cached = queryCache.peek('bots/templates', EMPTY_INPUT);
    if (cached !== null) {
      const decoded = decodeBotTemplateList(cached);
      if (decoded !== null) this.templates = decoded;
    }
    try {
      const value = await queryCache.read('bots/templates', EMPTY_INPUT,
        (context: RpcContext): Promise<Object> => rpc('bots/templates', EMPTY_INPUT, { context: context }));
      if (requestId !== this.requestId || value === null) return false;
      const decoded = decodeBotTemplateList(value);
      if (decoded === null) throw new RpcError('Unexpected response from the server');
      this.templates = decoded;
      this.loaded = true;
      return true;
    } catch (err) {
      if (requestId !== this.requestId) return false;
      const error = err instanceof RpcError ? err as RpcError : null;
      if (error?.status === 401) return false;
      this.error = errorText(error, t('Could not load templates'));
      return false;
    } finally {
      if (requestId === this.requestId) this.loading = false;
    }
  }
}

@ObservedV2
export class BotTemplateShareStore {
  @Trace botId: string = '';
  @Trace sharing: BotTemplateSharingView | null = null;
  @Trace bot: BotDetailsView | null = null;
  @Trace loading: boolean = false;
  @Trace loaded: boolean = false;
  @Trace error: string = '';
  @Trace refused: boolean = false;
  private requestId: number = 0;

  reset(): void {
    this.requestId += 1;
    this.botId = '';
    this.sharing = null;
    this.bot = null;
    this.loading = false;
    this.loaded = false;
    this.error = '';
    this.refused = false;
  }

  async load(botId: string): Promise<boolean> {
    if (!selectedSpaceId() || !botId) return false;
    const requestId = ++this.requestId;
    if (this.botId !== botId) {
      this.botId = botId;
      this.sharing = null;
      this.bot = null;
      this.loaded = false;
    }
    this.loading = true;
    this.error = '';
    this.refused = false;
    const sharingInput: Record<string, Object> = {};
    sharingInput['botId'] = botId;
    try {
      const values = await Promise.all([
        queryCache.read('bots/templateSharing', sharingInput,
          (context: RpcContext): Promise<Object> => rpc('bots/templateSharing', sharingInput,
            { context: context })),
        queryCache.read('bots/get', sharingInput,
          (context: RpcContext): Promise<Object> => rpc('bots/get', sharingInput, { context: context })),
      ]);
      if (requestId !== this.requestId || values[0] === null || values[1] === null) return false;
      const sharing = decodeBotTemplateSharing(values[0]);
      const bot = decodeBotDetails(values[1]);
      if (sharing === null || bot === null) throw new RpcError('Unexpected response from the server');
      this.sharing = sharing;
      this.bot = bot;
      this.loaded = true;
      return true;
    } catch (err) {
      if (requestId !== this.requestId) return false;
      const error = err instanceof RpcError ? err as RpcError : null;
      if (error?.status === 401) return false;
      this.refused = error?.status === 403 || error?.status === 404;
      this.error = errorText(error, t('Could not load this bot'));
      return false;
    } finally {
      if (requestId === this.requestId) this.loading = false;
    }
  }
}

export const botTemplatesStore: BotTemplatesStore = new BotTemplatesStore();
