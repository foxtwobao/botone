// The real connection catalog behind template/market Works with rows. Loads on page entry/focus;
// a scope change drops the previous Space's connection state before the new answer arrives.
import { rpc } from '../net/rpc';
import { currentScope } from '../query/query-cache';
import { decodeConnectionCatalog } from '../contract/decode-integrations';
import type { ConnectionCatalogItemView } from '../contract/decode-integrations';

@ObservedV2
export class TemplateAppCatalogStore {
  @Trace catalog: ConnectionCatalogItemView[] = [];
  @Trace loading: boolean = false;
  private requestId: number = 0;
  private scope: string = '';

  reset(): void {
    this.requestId += 1;
    this.scope = '';
    this.catalog = [];
    this.loading = false;
  }

  async load(): Promise<boolean> {
    const scope = currentScope();
    if (scope !== this.scope) {
      this.scope = scope;
      this.catalog = [];
    }
    const requestId = ++this.requestId;
    this.loading = true;
    try {
      const decoded = decodeConnectionCatalog(await rpc('connections/catalog', {}));
      if (decoded === null) return false;
      if (requestId !== this.requestId || scope !== currentScope()) return false;
      this.catalog = decoded;
      return true;
    } catch (err) {
      // The section keeps its template rows and, for the market, its slug fallbacks.
      return false;
    } finally {
      if (requestId === this.requestId) this.loading = false;
    }
  }
}

export const templateAppCatalogStore: TemplateAppCatalogStore = new TemplateAppCatalogStore();
