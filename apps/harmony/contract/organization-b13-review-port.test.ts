// Offline replays of the B13 review fixes against the real ArkTS sources: the pages and the
// deleted-Space recovery are loaded as TypeScript with only their device and network edges
// replaced (rpc, session, storage, the store, the roster and the system share). Reads and writes
// are answered by the real organization fixture, so every payload is one the contract accepts.
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { appContract } from "@rakazo/contracts/app-contract";
import { deferred } from "@rakazo/core/test-async";
import { afterAll, beforeEach, describe, expect, it } from "vitest";
import { resetGroups } from "../scripts/group-fixture.mjs";
import { resetModelsFixture } from "../scripts/model-fixture.mjs";
import {
  handleOrganizationsRpc,
  resetOrganizationsFixture,
} from "../scripts/organizations/fixture.mjs";
import { resetSpaces, navigation as spaceNavigation } from "../scripts/space-fixture.mjs";
import type { Answer } from "./organization-test-helpers.ts";
import { AT_HOME, AUTH, contractSchema, control, respond } from "./organization-test-helpers.ts";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const sourceRoot = path.join(appRoot, "entry/src/main/ets");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-organization-replay-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));

const STUBS: Record<string, string> = {
  kit: `export class NavPathStack {
  cleared = 0;
  popped = 0;
  clear(): void { this.cleared += 1; }
  pop(): void { this.popped += 1; }
  pushPathByName(): void {}
}
`,
  i18n: `export const t = (msgid: string, _values?: Record<string, string | number>): string => msgid;
export const currentLocale = (): string => "en";
export const i18nStore = { message: (id: string): string => id };
`,
  session: `let generation = 0;
let selection = 0;
let space = "space-fake";
const sessionListeners = new Set<() => void>();
const spaceListeners = new Set<() => void>();
export function currentSessionGeneration(): number { return generation; }
export function currentSpaceSelectionGeneration(): number { return selection; }
export function selectedSpaceId(): string { return space; }
export function setSelectedSpace(id: string): void {
  space = id;
  selection += 1;
  for (const listener of [...spaceListeners]) listener();
}
export function subscribeSession(listener: () => void): () => void {
  sessionListeners.add(listener);
  return () => { sessionListeners.delete(listener); };
}
export function subscribeSpaceSelection(listener: () => void): () => void {
  spaceListeners.add(listener);
  return () => { spaceListeners.delete(listener); };
}
export const sessionControl = {
  invalidate(): void { generation += 1; for (const listener of [...sessionListeners]) listener(); },
  listenerCount(): number { return sessionListeners.size + spaceListeners.size; },
  reset(): void {
    generation = 0;
    selection = 0;
    space = "space-fake";
    sessionListeners.clear();
    spaceListeners.clear();
  },
};
`,
  rpc: `import { currentSessionGeneration, currentSpaceSelectionGeneration, selectedSpaceId } from "./session.ts";
export interface RpcContext {
  apiBase: string;
  generation: number;
  selectionGeneration: number;
  headers: Record<string, string>;
}
export interface RpcOptions { context?: RpcContext }
export const rpcControl = {
  handler: async (_proc: string, _body: Record<string, Object>, _options?: RpcOptions): Promise<Object> => {
    throw new Error("no rpc handler");
  },
};
export async function rpc(proc: string, body: Record<string, Object>, options?: RpcOptions): Promise<Object> {
  return rpcControl.handler(proc, body, options);
}
export async function captureContext(spaceId: string | null = null): Promise<RpcContext> {
  const space = spaceId ?? (selectedSpaceId() || null);
  const headers: Record<string, string> = { authorization: "Bearer fake-token" };
  if (space) headers["x-rakazo-space-id"] = space;
  return {
    apiBase: "https://fixture.test",
    generation: currentSessionGeneration(),
    selectionGeneration: currentSpaceSelectionGeneration(),
    headers,
  };
}
`,
  "query-cache": `import { currentSessionGeneration, currentSpaceSelectionGeneration, selectedSpaceId } from "./session.ts";
import type { RpcContext } from "./rpc.ts";
export function currentScope(): string {
  return "server:https://fixture.test\\nsession:" + currentSessionGeneration() + "\\nspace:" + selectedSpaceId();
}
export function requestScope(context: RpcContext): string {
  return "server:" + context.apiBase + "\\nsession:" + context.generation + "\\nspace:" + (context.headers["x-rakazo-space-id"] ?? "");
}
export function contextIsCurrent(context: RpcContext): boolean {
  return context.generation === currentSessionGeneration() && context.selectionGeneration === currentSpaceSelectionGeneration();
}
export const queryCache = { invalidate(_proc: string): void {}, clear(): void {} };
`,
  store: `export const storeControl = {
  list: null as unknown,
  error: "",
  loading: false,
  refreshes: 0,
  loadMe: 0,
  active: (): unknown => null,
  leaveDeleted: async (_recovery: unknown): Promise<boolean> => false,
  listeners: new Set<() => void>(),
  changeListeners: new Set<() => void>(),
  notify(): void { for (const listener of [...storeControl.listeners]) listener(); },
  signal(): void { for (const listener of [...storeControl.changeListeners]) listener(); },
  reset(): void {
    storeControl.list = null;
    storeControl.error = "";
    storeControl.loading = false;
    storeControl.refreshes = 0;
    storeControl.loadMe = 0;
    storeControl.active = () => null;
    storeControl.leaveDeleted = async () => false;
    storeControl.listeners.clear();
    storeControl.changeListeners.clear();
  },
};
export const organizationStore = {
  get list() { return storeControl.list; },
  get error() { return storeControl.error; },
  get loading() { return storeControl.loading; },
  active() { return storeControl.active(); },
  subscribe(listener: () => void) { storeControl.listeners.add(listener); return () => { storeControl.listeners.delete(listener); }; },
  async refresh() { storeControl.refreshes += 1; },
  async leaveDeleted(recovery: unknown) { return storeControl.leaveDeleted(recovery); },
  async switchTo() { return false; },
};
export function followOrganizationChanges(listener: () => void) {
  storeControl.changeListeners.add(listener);
  return () => { storeControl.changeListeners.delete(listener); };
}
export const app = { async loadMe() { storeControl.loadMe += 1; } };
`,
  roster: `export const rosterControl = {
  spaceListeners: new Set<(kind: string) => void>(),
  notify(kind: string): void { for (const listener of [...rosterControl.spaceListeners]) listener(kind); },
  reset(): void { rosterControl.spaceListeners.clear(); },
};
export function subscribeSpaceChange(listener: (kind: string) => void) {
  rosterControl.spaceListeners.add(listener);
  return () => { rosterControl.spaceListeners.delete(listener); };
}
export function subscribeRoster(_listener: () => void) { return () => {}; }
export function subscribeOrganizations(_listener: () => void) { return () => {}; }
`,
  share: `export const shareControl = {
  links: [] as string[],
  reset(): void { shareControl.links.length = 0; },
};
export async function shareLink(_context: unknown, url: string, title: string): Promise<void> {
  shareControl.links.push(title + " " + url);
}
export async function showOrganizationShare(): Promise<void> {}
`,
  "space-selection": `export const storageControl = {
  saved: [] as string[],
  failSave: 0,
  failRemove: 0,
  removed: 0,
  reset(): void {
    storageControl.saved.length = 0;
    storageControl.failSave = 0;
    storageControl.failRemove = 0;
    storageControl.removed = 0;
  },
};
export async function saveSelectedSpace(id: string): Promise<void> {
  storageControl.saved.push(id);
  if (storageControl.failSave > 0) { storageControl.failSave -= 1; throw new Error("disk full"); }
}
export async function removeStoredSpace(): Promise<void> {
  storageControl.removed += 1;
  if (storageControl.failRemove > 0) { storageControl.failRemove -= 1; throw new Error("disk locked"); }
}
export async function clearSelectedSpace(): Promise<void> { await removeStoredSpace(); }
export async function loadSelectedSpace(): Promise<string> {
  return storageControl.saved[storageControl.saved.length - 1] ?? "";
}
`,
  ui: `export const appearance = {
  tokens: () => ({ foreground: "#000", mutedForeground: "#666", destructive: "#f00", link: "#00f", unread: "#0a0", background: "#fff" }),
};
export const typeScale = { secondary: { fontSize: 13 }, body: { fontSize: 15 }, title: { fontSize: 20 } };
export class ActionButton { constructor(_options?: unknown) {} }
export class ErrorText { constructor(_options?: unknown) {} }
export class Field { constructor(_options?: unknown) {} }
export class ModelMenuRow { constructor(_options?: unknown) {} }
export class ModelPageHeader { constructor(_options?: unknown) {} }
export class ModelSearchField { constructor(_options?: unknown) {} }
export class ModelSectionLabel { constructor(_options?: unknown) {} }
export class ModelSettingsRow { constructor(_options?: unknown) {} }
export class ModelToggleRow { constructor(_options?: unknown) {} }
export class OrganizationActionRow { constructor(_options?: unknown) {} }
export class OrganizationDetailRow { constructor(_options?: unknown) {} }
`,
};
const STUB_RULES: [string, string][] = [
  ["i18n/i18n", "i18n"],
  ["net/rpc", "rpc"],
  ["net/session", "session"],
  ["net/space-selection", "space-selection"],
  ["query/query-cache", "query-cache"],
  ["stores/organization-store", "store"],
  ["app/app-state", "store"],
  ["realtime/roster", "roster"],
  ["features/organizations/organization-share", "share"],
  ["features/organizations/organization-rows", "ui"],
  ["features/models/ui/model-controls", "ui"],
  ["uikit/", "ui"],
];

/** Removes a method whose body is ArkUI DSL (build and @Builder), which TypeScript cannot parse. */
function dropDsl(source: string): string {
  const lines = source.split("\n");
  const kept: string[] = [];
  for (let index = 0; index < lines.length; index += 1) {
    const line = lines[index]!;
    const builder = /^\s*@Builder\s*$/.test(line);
    if (!builder && !/^\s*build\(\)\s*\{\s*$/.test(line)) {
      kept.push(line);
      continue;
    }
    if (builder) index += 1;
    let depth = 0;
    for (; index < lines.length; index += 1) {
      for (const character of lines[index]!) {
        if (character === "{") depth += 1;
        else if (character === "}") depth -= 1;
      }
      if (depth === 0) break;
    }
  }
  return kept.join("\n");
}

function toTypeScript(source: string): string {
  return dropDsl(
    source
      .replace(/^\s*@ComponentV2\n/gm, "")
      .replace(/^\s*@ObservedV2\n/gm, "")
      .replace(/^\s*@Computed\n/gm, "")
      .replaceAll("@Trace ", "")
      .replaceAll("@Param ", "")
      .replaceAll("@Local ", "")
      .replaceAll("@Require ", "")
      .replace(/export struct (\w+) \{/g, "export class $1 {")
      .replace(/^struct (\w+) \{/gm, "class $1 {"),
  );
}

function relative(from: string, to: string): string {
  const value = path.relative(path.dirname(from), to).split(path.sep).join("/");
  return value.startsWith(".") ? value : `./${value}`;
}

const seen = new Set<string>();
function copyTree(relativePath: string): void {
  if (seen.has(relativePath)) return;
  seen.add(relativePath);
  const target = path.join(outDir, relativePath.replace(/\.ets$/, ".ts"));
  mkdirSync(path.dirname(target), { recursive: true });
  let source = toTypeScript(readFileSync(path.join(sourceRoot, relativePath), "utf8"));
  for (const statement of source.matchAll(/^import\s+(type\s+)?[^;]*?from\s+'([^']+)';/gm)) {
    if (statement[1]) continue;
    const specifier = statement[2]!;
    const resolved = specifier.startsWith(".")
      ? path.posix.normalize(path.posix.join(path.posix.dirname(relativePath), specifier))
      : specifier;
    const rule = STUB_RULES.find(([suffix]) => resolved.includes(suffix));
    const replacement = specifier.startsWith("@kit.")
      ? relative(target, path.join(outDir, "stubs/kit.ts"))
      : rule
        ? relative(target, path.join(outDir, `stubs/${rule[1]}.ts`))
        : (() => {
            const dependency = `${resolved}.ets`;
            copyTree(dependency);
            return relative(target, path.join(outDir, dependency.replace(/\.ets$/, ".ts")));
          })();
    source = source.replaceAll(`from '${specifier}'`, `from '${replacement}'`);
  }
  // NavPathStack is an ArkUI global in .ets; pages that do not import it need the stub by name.
  if (/\bNavPathStack\b/.test(source) && !/import[^;]*\bNavPathStack\b[^;]*;/.test(source)) {
    source = `import { NavPathStack } from '${relative(target, path.join(outDir, "stubs/kit.ts"))}';\n${source}`;
  }
  writeFileSync(target, source);
}

mkdirSync(path.join(outDir, "stubs"), { recursive: true });
for (const [name, content] of Object.entries(STUBS)) {
  writeFileSync(path.join(outDir, `stubs/${name}.ts`), content);
}

async function load<T>(relativePath: string): Promise<T> {
  if (relativePath.endsWith(".ets")) copyTree(relativePath);
  const target = path.join(outDir, relativePath.replace(/\.ets$/, ".ts"));
  try {
    return (await import(pathToFileURL(target).href)) as T;
  } catch (err) {
    throw new Error(`load ${target}: ${String(err)}`);
  }
}

interface SessionStub {
  currentSessionGeneration(): number;
  selectedSpaceId(): string;
  sessionControl: { invalidate(): void; listenerCount(): number; reset(): void };
}
type RpcHandler = (
  proc: string,
  body: Record<string, unknown>,
  options?: { context?: { headers: Record<string, string> } },
) => Promise<Record<string, unknown>>;
interface RpcStub {
  rpcControl: { handler: RpcHandler };
}
interface StoreStub {
  storeControl: {
    list: unknown;
    error: string;
    loading: boolean;
    refreshes: number;
    loadMe: number;
    active(): unknown;
    leaveDeleted(recovery: unknown): Promise<boolean>;
    listeners: Set<() => void>;
    changeListeners: Set<() => void>;
    notify(): void;
    signal(): void;
    reset(): void;
  };
}
interface RosterStub {
  rosterControl: { notify(kind: string): void; reset(): void };
}
interface ShareStub {
  shareControl: { links: string[]; reset(): void };
}
interface StorageStub {
  storageControl: {
    saved: string[];
    failSave: number;
    failRemove: number;
    removed: number;
    reset(): void;
  };
}
interface StackStub {
  cleared: number;
}
interface UiContextStub {
  showAlertDialog(options: unknown): void;
  getHostContext(): unknown;
}
interface InvitationRow {
  id: string;
  email: string;
  url: string;
}
interface MembersPage {
  stack: StackStub;
  organizationId: string;
  members: { canManage: boolean } | null;
  invited: unknown;
  view: { canManage: boolean; visible: { members: unknown[]; invitations: InvitationRow[] } };
  change: { run(input: Record<string, unknown>): Promise<boolean> };
  getUIContext(): UiContextStub;
  aboutToAppear(): void;
  aboutToDisappear(): void;
  load(): Promise<void>;
  shareInvite(email: string, url: string): Promise<void>;
  reportInvited(): void;
}
interface IntegrationsPage {
  organizationId: string;
  rows: unknown[];
  loaded: boolean;
  listLoaded: boolean;
  listError: string;
  loadError: string;
  aboutToAppear(): void;
  aboutToDisappear(): void;
  failure(): string;
  retry(): Promise<void>;
}
interface OrganizationRow {
  id: string;
  name: string;
  defaultSpaceId: string;
}
interface SettingsPage {
  stack: StackStub;
  organization: OrganizationRow | null;
  organizations: OrganizationRow[];
  confirmation: string;
  confirmingDelete: boolean;
  storeCancelRequired: boolean;
  recovery: unknown;
  removal: { run(input: Record<string, unknown>): Promise<boolean>; error: string };
  aboutToAppear(): void;
  removeNow(): void;
  retrySwitch(): void;
}
interface Fallback {
  recover(): Promise<boolean>;
}

const session = await load<SessionStub>("stubs/session.ts");
const rpc = await load<RpcStub>("stubs/rpc.ts");
const store = await load<StoreStub>("stubs/store.ts");
const roster = await load<RosterStub>("stubs/roster.ts");
const share = await load<ShareStub>("stubs/share.ts");
const storage = await load<StorageStub>("stubs/space-selection.ts");
const membersModule = await load<{ OrganizationMembersPage: new () => MembersPage }>(
  "features/organizations/OrganizationMembersPage.ets",
);
const integrationsModule = await load<{ OrganizationIntegrationsPage: new () => IntegrationsPage }>(
  "features/organizations/OrganizationIntegrationsPage.ets",
);
const settingsModule = await load<{ OrganizationSettingsPage: new () => SettingsPage }>(
  "features/organizations/OrganizationSettingsPage.ets",
);
const fallbackModule = await load<{ DeletedSpaceFallback: new (target: string) => Fallback }>(
  "net/deleted-space-fallback.ets",
);
const spaceChange = await load<{ isSpaceChangeKind(type: string): boolean }>(
  "realtime/space-change.ets",
);
const spaceStore = await load<{ spaceStore: { currentName: string; loaded: boolean } }>(
  "stores/space-store.ets",
);
const decoders = await load<{
  decodeOrganizationList(value: unknown): { organizations: OrganizationRow[] } | null;
}>("contract/decode-organizations.ets");
const errors = await load<{
  RpcError: new (message: string, status?: number, code?: string) => Error;
}>("net/errors.ts");

interface ReplayState {
  calls: { proc: string; pinned: boolean; space: string }[];
  refuse: Set<string>;
  pending: Map<string, Promise<Record<string, unknown>>>;
  spaces: Set<string>;
  refuseSession: boolean;
}
let replay: ReplayState = {
  calls: [],
  refuse: new Set(),
  pending: new Map(),
  spaces: new Set(),
  refuseSession: false,
};
const dialogs: unknown[] = [];
const uiContext: UiContextStub = {
  showAlertDialog: (options: unknown): void => {
    dialogs.push(options);
  },
  getHostContext: (): unknown => ({}),
};

/** The fixture answers; a refused procedure or Space answers the way the server refuses it. */
const handler: RpcHandler = async (proc, body, options) => {
  const pinned = options?.context !== undefined;
  const space = pinned ? (options?.context?.headers["x-rakazo-space-id"] ?? "") : "";
  replay.calls.push({ proc, pinned, space });
  if (replay.refuse.has(proc)) throw new errors.RpcError("Session expired", 401, "UNAUTHORIZED");
  const pending = replay.pending.get(proc);
  if (pending !== undefined) {
    replay.pending.delete(proc);
    return await pending;
  }
  if (proc === "spaces/list") {
    const id = space || "space-fake";
    if (replay.refuseSession || !replay.spaces.has(id)) {
      throw new errors.RpcError("Space not granted", 401, "UNAUTHORIZED");
    }
    return contractSchema(appContract, "spaces.list", "output")?.parse(
      spaceNavigation(id),
    ) as Record<string, unknown>;
  }
  const answer: Answer = { status: 0, body: "", handled: false };
  const headers: Record<string, string> = space ? { ...AUTH, "x-rakazo-space-id": space } : AUTH;
  answer.handled = handleOrganizationsRpc(
    { url: `/rpc/${proc}`, headers },
    respond(answer),
    JSON.stringify({ json: body }),
    () => {},
  );
  const parsed = JSON.parse(answer.body) as {
    json: Record<string, unknown> & { code?: string; message?: string };
  };
  if (!answer.handled || answer.status !== 200) {
    throw new errors.RpcError(
      parsed.json.message ?? "refused",
      answer.status,
      parsed.json.code ?? "",
    );
  }
  return parsed.json;
};
rpc.rpcControl.handler = handler;

/** Lets every already-settled await in a page's chain run, without any timer. */
async function drain(): Promise<void> {
  for (let tick = 0; tick < 12; tick += 1) await Promise.resolve();
}

function fixtureAnswer(url: string, input: Record<string, unknown>): Record<string, unknown> {
  const answer: Answer = { status: 0, body: "", handled: false };
  handleOrganizationsRpc(
    { url, headers: AT_HOME },
    respond(answer),
    JSON.stringify({ json: input }),
    () => {},
  );
  expect(answer.status, `${url} → ${answer.body}`).toBe(200);
  return (JSON.parse(answer.body) as { json: Record<string, unknown> }).json;
}

function reads(proc: string): { proc: string; pinned: boolean; space: string }[] {
  return replay.calls.filter((call) => call.proc === proc);
}

async function openMembers(): Promise<MembersPage> {
  const page = new membersModule.OrganizationMembersPage();
  page.organizationId = "org-home";
  page.getUIContext = (): UiContextStub => uiContext;
  page.aboutToAppear();
  await drain();
  return page;
}

beforeEach(() => {
  resetGroups([]);
  resetSpaces([]);
  resetOrganizationsFixture();
  resetModelsFixture({});
  session.sessionControl.reset();
  store.storeControl.reset();
  roster.rosterControl.reset();
  share.shareControl.reset();
  storage.storageControl.reset();
  replay = {
    calls: [],
    refuse: new Set(),
    pending: new Map(),
    spaces: new Set(["space-fake", "space-second"]),
    refuseSession: false,
  };
  dialogs.length = 0;
});

describe("members page after a refused session", () => {
  it("seals the page on a 401 write, reads safely, and never replays the write or shares", async () => {
    const page = await openMembers();
    expect(reads("organizations/members/list")).toHaveLength(1);
    expect(page.view.canManage).toBe(true);
    const invitation = page.view.visible.invitations[0]!;
    replay.refuse.add("organizations/invitations/cancel");

    await page.change.run({ kind: "cancel", target: invitation.id, role: "" });
    await drain();

    expect(page.stack.cleared).toBe(1);
    expect(page.members).toBeNull();
    expect(page.invited).toBeNull();
    expect(page.view.canManage).toBe(false);
    expect(page.view.visible.invitations).toEqual([]);
    expect(reads("organizations/invitations/cancel")).toHaveLength(1);
    // The only follow-up is one unpinned read, which is what tells a stale Space from a dead session.
    expect(reads("spaces/list")).toEqual([{ proc: "spaces/list", pinned: false, space: "" }]);

    await page.shareInvite(invitation.email, invitation.url);
    page.reportInvited();
    expect(share.shareControl.links).toEqual([]);
    expect(session.sessionControl.listenerCount()).toBe(0);
  });

  it("drops a write answer that lands after the session ended instead of refilling the invite", async () => {
    const page = await openMembers();
    const late = deferred<Record<string, unknown>>();
    replay.pending.set("organizations/invitations/createMany", late.promise);
    const run = page.change.run({ kind: "invite", target: "kai@silent.example", role: "" });
    await drain();
    expect(reads("organizations/invitations/createMany")).toHaveLength(1);

    session.sessionControl.invalidate();
    expect(page.stack.cleared).toBe(1);
    late.resolve(
      contractSchema(appContract, "organizations.invitations.createMany", "output")?.parse(
        fixtureAnswer("/rpc/organizations/invitations/createMany", {
          organizationId: "org-home",
          emails: ["kai@silent.example"],
        }),
      ) as Record<string, unknown>,
    );
    await run;
    await drain();

    expect(page.invited).toBeNull();
    expect(page.members).toBeNull();
    expect(share.shareControl.links).toEqual([]);
    expect(dialogs).toEqual([]);
  });

  it("drops a member list that lands after the session ended", async () => {
    const page = new membersModule.OrganizationMembersPage();
    page.organizationId = "org-home";
    page.getUIContext = (): UiContextStub => uiContext;
    const late = deferred<Record<string, unknown>>();
    replay.pending.set("organizations/members/list", late.promise);
    page.aboutToAppear();
    await drain();

    session.sessionControl.invalidate();
    late.resolve(fixtureAnswer("/rpc/organizations/members/list", { organizationId: "org-home" }));
    await drain();

    expect(page.members).toBeNull();
    expect(page.stack.cleared).toBe(1);
  });
});

describe("integrations page", () => {
  async function open(): Promise<IntegrationsPage> {
    const list = decoders.decodeOrganizationList(fixtureAnswer("/rpc/organizations/list", {}));
    store.storeControl.list = list;
    const page = new integrationsModule.OrganizationIntegrationsPage();
    page.organizationId = "org-home";
    page.aboutToAppear();
    await drain();
    return page;
  }

  it("re-reads the inventory once per integrationInventory signal and none for other kinds", async () => {
    expect(spaceChange.isSpaceChangeKind("integrationInventory")).toBe(true);
    const page = await open();
    expect(reads("organizations/integrations")).toHaveLength(1);
    expect(page.rows).toHaveLength(2);

    roster.rosterControl.notify("integrationInventory");
    await drain();
    expect(reads("organizations/integrations")).toHaveLength(2);

    roster.rosterControl.notify("pages");
    roster.rosterControl.notify("roster");
    await drain();
    expect(reads("organizations/integrations")).toHaveLength(2);

    page.aboutToDisappear();
    roster.rosterControl.notify("integrationInventory");
    await drain();
    expect(reads("organizations/integrations")).toHaveLength(2);
  });

  it("shows the organization list error with a retry even when a cached list is on screen", async () => {
    const page = await open();
    expect(page.failure()).toBe("");
    store.storeControl.error = "Could not reach the server";
    store.storeControl.notify();
    expect(page.listLoaded).toBe(true);
    expect(page.loadError).toBe("");
    expect(page.failure()).toBe("Could not reach the server");

    const refreshes = store.storeControl.refreshes;
    await page.retry();
    await drain();
    expect(store.storeControl.refreshes).toBe(refreshes + 1);
  });
});

describe("deleted Space recovery", () => {
  it("reports failure when both writes of the replacement fail", async () => {
    storage.storageControl.failSave = 2;
    const fallback = new fallbackModule.DeletedSpaceFallback("space-second");
    expect(await fallback.recover()).toBe(false);
    expect(storage.storageControl.saved).toEqual(["space-second", "space-second"]);
    expect(storage.storageControl.removed).toBe(1);
    expect(spaceStore.spaceStore.loaded).toBe(false);
    expect(session.selectedSpaceId()).toBe("space-second");
  });

  it("never re-saves a target the server refuses, and recovers to its default on retry", async () => {
    const fallback = new fallbackModule.DeletedSpaceFallback("space-stale");
    expect(await fallback.recover()).toBe(false);
    expect(storage.storageControl.saved).toEqual([]);
    expect(storage.storageControl.removed).toBe(1);
    expect(session.selectedSpaceId()).toBe("");
    expect(await fallback.recover()).toBe(true);
    expect(storage.storageControl.saved).toEqual(["space-fake"]);
    expect(session.selectedSpaceId()).toBe("space-fake");
    expect(spaceStore.spaceStore.currentName).toBe("Ada’s Space");
    expect(spaceStore.spaceStore.loaded).toBe(true);
  });

  it("refuses an answer for another Space without saving the asked one", async () => {
    const fallback = new fallbackModule.DeletedSpaceFallback("space-other");
    expect(await fallback.recover()).toBe(false);
    expect(storage.storageControl.saved).toEqual([]);
    expect(session.selectedSpaceId()).toBe("");
  });

  it("surfaces a storage failure to remove the refused Space", async () => {
    storage.storageControl.failRemove = 1;
    const fallback = new fallbackModule.DeletedSpaceFallback("space-stale");
    await expect(fallback.recover()).rejects.toThrow("disk locked");
    expect(session.selectedSpaceId()).toBe("");
  });

  it("stops when the session changes mid-recovery", async () => {
    const late = deferred<Record<string, unknown>>();
    replay.pending.set("spaces/list", late.promise);
    const fallback = new fallbackModule.DeletedSpaceFallback("space-second");
    const running = fallback.recover();
    await drain();
    session.sessionControl.invalidate();
    late.resolve(
      contractSchema(appContract, "spaces.list", "output")?.parse(
        spaceNavigation("space-second"),
      ) as Record<string, unknown>,
    );
    expect(await running).toBe(false);
    expect(storage.storageControl.saved).toEqual([]);
  });
});

describe("organization settings deletion", () => {
  it("keeps a retry that only switches, after the delete has committed", async () => {
    const list = decoders.decodeOrganizationList(fixtureAnswer("/rpc/organizations/list", {}))!;
    const target = list.organizations.find((row) => row.id === "org-second")!;
    store.storeControl.list = list;
    store.storeControl.active = (): unknown => target;
    const page = new settingsModule.OrganizationSettingsPage();
    page.aboutToAppear();
    page.confirmation = target.name;
    const outcomes = [false, true];
    const seen: unknown[] = [];
    store.storeControl.leaveDeleted = async (recovery: unknown): Promise<boolean> => {
      seen.push(recovery);
      return outcomes.shift() ?? false;
    };

    page.removeNow();
    await drain();
    expect(page.recovery).not.toBeNull();
    expect(page.removal.error).toBe("Could not switch spaces");
    expect(page.stack.cleared).toBe(0);

    page.retrySwitch();
    await drain();
    expect(seen).toEqual([page.recovery, page.recovery]);
    expect(page.stack.cleared).toBe(1);
    // The committed delete is sent once; a retry only asks the store to switch again.
    expect(reads("organizations/remove")).toHaveLength(1);
  });

  it("re-reads billing on each signal while the confirmation is open, latest answer wins", async () => {
    const list = decoders.decodeOrganizationList(fixtureAnswer("/rpc/organizations/list", {}))!;
    store.storeControl.list = list;
    store.storeControl.active = (): unknown => list.organizations[0];
    const page = new settingsModule.OrganizationSettingsPage();
    page.aboutToAppear();
    store.storeControl.signal();
    await drain();
    expect(reads("billing/status")).toHaveLength(0);

    page.confirmingDelete = true;
    const stale = deferred<Record<string, unknown>>();
    replay.pending.set("billing/status", stale.promise);
    store.storeControl.signal();
    await drain();
    store.storeControl.signal();
    await drain();
    expect(reads("billing/status")).toHaveLength(2);

    stale.resolve({ storeCancelRequired: true });
    await drain();
    expect(page.storeCancelRequired).toBe(false);
    control({ storeCancelRequired: true });
    store.storeControl.signal();
    await drain();
    expect(page.storeCancelRequired).toBe(true);
  });
});
