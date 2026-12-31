import { readFileSync } from "node:fs";
import { stripTypeScriptTypes } from "node:module";
import path from "node:path";
import { runInNewContext } from "node:vm";
import { bridge, decoder, review, rows, rules } from "./pages-port-test-support";

const sourceRoot = path.resolve(
  path.dirname(new URL(import.meta.url).pathname),
  "../entry/src/main/ets",
);
export const sourceText = (file: string): string =>
  readFileSync(path.join(sourceRoot, file), "utf8");

interface PageTestContext {
  apiBase: string;
  generation: number;
  selectionGeneration: number;
  headers: Record<string, string>;
}
export interface PageCall {
  proc: string;
  input: Record<string, unknown>;
  context: PageTestContext;
}
export type PageHost = Record<string, unknown>;

export const pageSummary = {
  id: "page-1",
  title: "Weekly dashboard",
  botId: "bot-1",
  groupId: null,
  visibility: "private",
  currentVersion: 2,
  pinned: false,
  chatPinned: false,
  icon: null,
  iconColor: null,
  createdAt: "2026-12-01T08:00:00.000Z",
  updatedAt: "2026-12-30T08:00:00.000Z",
};

function sourceFunction(file: string, name: string): string {
  const source = sourceText(file);
  const start =
    source.indexOf(`export function ${name}(`) >= 0
      ? source.indexOf(`export function ${name}(`)
      : source.indexOf(`export async function ${name}(`);
  const end = source.indexOf("\n}", start);
  if (start < 0 || end < 0) throw new Error(`${name} moved`);
  return source.slice(start, end + 2).replace("export ", "");
}

/** Runs real ArkTS methods, replacing native UI and transport at their boundaries. */
export function pageHarness() {
  const control = {
    space: "space-b",
    apiBase: "https://example.invalid",
    loadToken: async () => "fake-token",
    nativeLink: async (_action: string) => true,
    selection: 0,
    session: 1,
    calls: [] as PageCall[],
    streams: [] as PageCall[],
    signals: [] as ((kind: string) => void)[],
    handler: async (_call: PageCall): Promise<unknown> => ({ ok: true }),
  };
  const bindings: Record<string, unknown> = {
    ...decoder,
    ...rules,
    ...bridge,
    decodeRows: rows.decodeRows,
    currentApiBase: () => control.apiBase,
    currentSessionGeneration: () => control.session,
    currentSpaceSelectionGeneration: () => control.selection,
    selectedSpaceId: () => control.space,
    clientBuildHeaders: () => ({}),
    serverHeaders: () => ({}),
    loadSessionToken: () => control.loadToken(),
    ...review,
    putClipboard: () => control.nativeLink("copy"),
    app: { openExternal: () => control.nativeLink("open") },
    uniformTypeDescriptor: { UniformDataType: { HYPERLINK: "hyperlink" } },
    systemShare: {
      SharedData: class {},
      SelectionMode: { SINGLE: "single" },
      ShareController: class {
        on() {}
        show() {
          return control.nativeLink("share");
        }
      },
    },
    t: (text: string) => text,
    currentLocale: () => "en",
    RpcError: Error,
    errorText: () => "failed",
    subscribeSpaceChange: (listener: (kind: string) => void) => {
      control.signals.push(listener);
      return () => {};
    },
    subscribeSession: () => () => {},
    subscribeSpaceSelection: () => () => {},
    installConsentDialog: () => () => {},
    newClientNonce: () => "0e1f2a3b-4c5d-4e6f-8a9b-0c1d2e3f4a5b",
    ensureAiDataConsent: async () => {},
    NavPathStack: class {},
    PageData: class {
      constructor(private context: PageTestContext) {}
      current(): boolean {
        return (
          this.context.selectionGeneration === control.selection &&
          this.context.generation === control.session
        );
      }
      stop(): void {}
    },
    loadPageRuntime: async () => "runtime",
    readPageImages: async () => ({}),
    buildPageViewerDocument: () => "document",
    rpc: async (
      proc: string,
      input: Record<string, unknown>,
      options: { context: PageTestContext },
    ) => {
      const call = { proc, input, context: options.context };
      control.calls.push(call);
      return control.handler(call);
    },
    subscribeRpcEvents: (
      _api: string,
      proc: string,
      input: Record<string, unknown>,
      headers: Record<string, string>,
    ) => {
      control.streams.push({
        proc,
        input,
        context: {
          apiBase: "https://example.invalid",
          generation: control.session,
          selectionGeneration: control.selection,
          headers,
        },
      });
      return { done: Promise.resolve(), close: () => {} };
    },
  };
  const contextSource = [
    sourceFunction("net/rpc.ets", "authHeaders"),
    sourceFunction("net/rpc.ets", "captureContext"),
    sourceFunction("query/query-cache.ets", "currentScope"),
    sourceFunction("query/query-cache.ets", "contextIsCurrent"),
    sourceFunction("features/pages/page-scope.ets", "capturePageScope"),
  ].join("\n");
  const context = runInNewContext(
    stripTypeScriptTypes(
      `${contextSource}\n({ captureContext, contextIsCurrent, capturePageScope });`,
    ),
    bindings,
  ) as {
    captureContext: (space?: string | null) => Promise<PageTestContext>;
    contextIsCurrent: (context: PageTestContext) => boolean;
    capturePageScope: () => () => boolean;
  };
  Object.assign(bindings, context);

  function load(file: string, name: string): new () => PageHost {
    let source = sourceText(file)
      .replace(/^import\b[\s\S]*?;\n/gm, "")
      .replace(/@Monitor\([^\n]+\)\s*/g, "")
      .replace(/@(ComponentV2|ObservedV2|Trace|Param|Local|Event)\s*/g, "")
      .replace(/export struct /g, "class ")
      .replace(/export class /g, "class ");
    const builder = source.search(/\n {2}(?:@Builder\b|build\()/);
    if (builder >= 0) source = `${source.slice(0, builder)}\n}`;
    return runInNewContext(stripTypeScriptTypes(`${source}\n${name};`), {
      ...bindings,
    }) as new () => PageHost;
  }
  const PagesStore = load("stores/pages-store.ets", "PagesStore");
  bindings.PagesStore = PagesStore;
  return {
    control,
    ...context,
    store: () => new PagesStore(),
    page: () => new (load("features/pages/PagePage.ets", "PagePage"))(),
    review: () => new (load("features/pages/PageReviewPage.ets", "PageReviewPage"))(),
    share: () => new (load("features/pages/PageSharePage.ets", "PageSharePage"))(),
    list: () => new (load("features/pages/PagesPage.ets", "PagesPage"))(),
    shared: () => new (load("features/pages/SharedPagesPage.ets", "SharedPagesPage"))(),
    pins: () => new (load("features/pages/PinnedPagesStrip.ets", "PinnedPagesStrip"))(),
  };
}

export function callPage(host: PageHost, method: string, ...args: unknown[]): unknown {
  const fn = host[method];
  if (typeof fn !== "function") throw new Error(`Missing page method ${method}`);
  return Reflect.apply(fn, host, args);
}
