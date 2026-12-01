// @vitest-environment jsdom
import { deferred, flush } from "@rakazo/core/test-async";
import type { ReactNode } from "react";
import { act, useEffect } from "react";
import type { Root } from "react-dom/client";
import { createRoot } from "react-dom/client";
import { afterEach, beforeEach, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({
  rpc: vi.fn(),
  alert: vi.fn(),
  focused: true,
  router: { push: vi.fn() },
  params: {} as Record<string, string | undefined>,
  addToSearchInbox: vi.fn(),
  openFromSettingsSheet: vi.fn(),
  searchInboxSession: vi.fn(() => "this session"),
}));
vi.mock("../layout/side-insets", () => ({ useSideInsets: () => ({}) }));
vi.mock("../api/api", () => ({
  rpc: mocks.rpc,
  currentApiBase: () => "https://app.example.test",
  selectedSpaceId: () => "space-1",
  captureApiRequestContext: async (spaceId: string | null = "space-1") => ({
    apiBase: "https://app.example.test",
    sessionGeneration: 1,
    headers: spaceId ? { "x-rakazo-space-id": spaceId } : {},
  }),
}));
vi.mock("../api/session", () => ({ currentSessionGeneration: () => 1 }));
vi.mock("../i18n/i18n", () => ({ useUiLocale: () => "en" }));
vi.mock("../platform/app-foreground", () => ({ useAppForeground: () => true }));
vi.mock("../search/search-inbox", () => ({
  addToSearchInbox: mocks.addToSearchInbox,
  searchInboxSession: mocks.searchInboxSession,
}));
vi.mock("../settings/settings-sheet", () => ({
  openFromSettingsSheet: mocks.openFromSettingsSheet,
}));
vi.mock("@rakazo/i18n/cron", () => ({ cronLabels: () => ({}) }));
vi.mock("@rakazo/chat-ui/native", () => ({
  ChatMarkdown: ({ children }: { children?: ReactNode }) => <div>{children}</div>,
}));
vi.mock("../native/native", () => ({
  native: {},
  useMobileTokens: () => ({}),
  useResolvedAppearance: () => "light",
  useThemedStyles: (create: () => unknown) => create(),
}));
vi.mock("react-native", () => {
  const View = ({ children }: { children?: ReactNode }) => <div>{children}</div>;
  return {
    View,
    ScrollView: View,
    Text: View,
    ActivityIndicator: () => <span role="status" />,
    Alert: { alert: mocks.alert },
    StyleSheet: { create: (styles: unknown) => styles },
  };
});
vi.mock("react-native-safe-area-context", () => ({
  SafeAreaView: ({ children }: { children?: ReactNode }) => <div>{children}</div>,
}));
vi.mock("../../components/bots/bot-market-icon", () => ({ BotMarketIcon: () => null }));
vi.mock("../../components/integrations/connector-icon", () => ({ ConnectorIcon: () => null }));
vi.mock("../../components/native/native-symbol", () => ({ NativeSymbol: () => null }));
vi.mock("../../components/native/native-action-button", () => ({
  NativeActionButton: ({
    label,
    onPress,
    busy,
  }: {
    label: string;
    onPress: () => void;
    busy?: boolean;
  }) => (
    <button type="button" aria-busy={Boolean(busy)} onClick={onPress}>
      {label}
    </button>
  ),
}));
vi.mock("../../components/settings/settings-group", () => ({
  SettingsGroup: ({ label, children }: { label?: string; children?: ReactNode }) => (
    <section>
      {label ? <h2>{label}</h2> : null}
      {children}
    </section>
  ),
  SettingsRow: ({
    title,
    detail,
    accessibilityState,
    onPress,
  }: {
    title: string;
    detail?: string;
    accessibilityState?: { expanded?: boolean };
    onPress?: () => void;
  }) => (
    <button type="button" aria-expanded={accessibilityState?.expanded} onClick={onPress}>
      {title}
      {detail}
    </button>
  ),
}));
vi.mock("expo-router", () => ({
  useFocusEffect: (effect: () => undefined | (() => void)) =>
    useEffect(() => (mocks.focused ? effect() : undefined), [effect, mocks.focused]),
  useLocalSearchParams: () => mocks.params,
  useNavigation: () => ({ isFocused: () => mocks.focused }),
  useRouter: () => mocks.router,
}));

import { queryClient } from "../query/query";
import "../i18n/i18n";
import BotMarketDetailScreen from "../../app/(settings)/market/detail";
import BotMarketScreen from "../../app/(settings)/market/index";

const listing = {
  id: "standup-scribe",
  version: 2,
  name: "Standup Scribe",
  summary: "Collects updates",
  sample: "Yesterday, today, blockers",
  description: "Runs the daily round.",
  instructions: "Ask each person.",
  skills: [],
  routines: [],
  apps: [],
  author: { name: "Rakazo" },
  license: "Apache-2.0",
  category: "engineering" as const,
  tagline: "Never chase updates again",
  outcomes: ["A daily summary"],
  tags: [],
};
const bot = { id: "bot-9", name: "Standup Scribe" };
const changed = Object.assign(new Error("changed"), { data: { reason: "listing_changed" } });

let container: HTMLDivElement;
let root: Root;
beforeEach(() => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  queryClient.clear();
  mocks.focused = true;
  mocks.params = {};
  container = document.createElement("div");
  document.body.appendChild(container);
  root = createRoot(container);
});
afterEach(async () => {
  await act(async () => root.unmount());
  container.remove();
  vi.unstubAllGlobals();
  vi.resetAllMocks();
});

async function settle() {
  await act(flush);
}
async function render(screen: ReactNode) {
  await act(async () => root.render(screen));
  await settle();
}
/** The screen's NativeActionButton (the only mock that renders one with aria-busy). */
const action = () => container.querySelector("button[aria-busy]") as HTMLButtonElement;
/** Answers the named read, and holds the named call open so a test decides how it ends. */
function hold(call: string, answer: () => unknown = listingAnswer) {
  let finish!: (outcome: unknown) => void;
  mocks.rpc.mockImplementation((proc: string) => {
    if (proc === call)
      return new Promise((resolve, reject) => {
        finish = (outcome) => (outcome instanceof Error ? reject(outcome) : resolve(outcome));
      });
    if (proc === "botMarketplace/catalog") return Promise.resolve({ entries: [catalogEntry()] });
    if (proc === "botMarketplace/get") return Promise.resolve(answer());
    return Promise.reject(new Error(`Unexpected ${proc}`));
  });
  return {
    finish: async (outcome: unknown) => {
      await act(async () => finish(outcome));
      await settle();
    },
    calls: () => mocks.rpc.mock.calls.filter(([proc]) => proc === call),
  };
}
function catalogEntry() {
  return {
    slug: "standup-scribe",
    name: "Standup Scribe",
    tagline: "Never chase updates again",
    category: "engineering",
    version: 2,
    featured: true,
    sortOrder: 0,
    author: { name: "Rakazo" },
    apps: [],
    botId: null as string | null,
  };
}
function listingAnswer() {
  return { listing: { ...listing }, botId: null as string | null, installedVersion: null };
}

it("lists the market by category and opens a listing's detail", async () => {
  const entry = catalogEntry();
  entry.category = "sales";
  mocks.rpc.mockImplementation((proc: string) =>
    proc === "botMarketplace/catalog"
      ? Promise.resolve({ entries: [entry, { ...entry, slug: "other", name: "Other" }] })
      : Promise.resolve(listingAnswer()),
  );
  await render(<BotMarketScreen />);
  expect(container.textContent).toContain("Sales");
  expect(container.textContent).toContain("Standup Scribe");
  expect(container.textContent).toContain("Never chase updates again");

  await act(async () => {
    (container.querySelector("button") as HTMLElement)?.click();
  });
  expect(mocks.router.push.mock.calls).toEqual([
    [{ pathname: "/market/detail", params: { slug: "standup-scribe" } }],
  ]);
});

it("shows an empty market, and offers Retry for a catalogue read failure", async () => {
  const first = deferred<{ entries: unknown[] }>();
  mocks.rpc
    .mockImplementationOnce(() => first.promise)
    .mockImplementation((proc: string) =>
      proc === "botMarketplace/catalog"
        ? Promise.resolve({ entries: [] })
        : Promise.reject(new Error("Unexpected")),
    );
  await render(<BotMarketScreen />);
  expect(container.querySelector('[role="status"]')).not.toBeNull();

  await act(async () => first.reject(new Error("Catalogue could not be reached")));
  await settle();
  expect(action().textContent).toBe("Retry");

  await act(async () => action().click());
  await settle();
  expect(container.textContent).toContain("No bots on the market yet.");
});

it("installs the listing as shown, busy meanwhile, then opens its chat", async () => {
  mocks.params = { slug: "standup-scribe" };
  const install = hold("botMarketplace/install");
  await render(<BotMarketDetailScreen />);
  expect(action().textContent).toBe("Add bot");
  await act(async () => action().click());
  expect(action().getAttribute("aria-busy")).toBe("true");
  expect(install.calls()[0]?.slice(0, 2)).toEqual([
    "botMarketplace/install",
    { slug: "standup-scribe", version: 2, name: "Standup Scribe" },
  ]);

  await install.finish({ bot, created: true });
  expect(mocks.addToSearchInbox.mock.calls).toEqual([[{ kind: "bot", bot }, "this session"]]);
  expect(mocks.openFromSettingsSheet.mock.calls).toEqual([
    [mocks.router, { pathname: "/thread", params: { botId: "bot-9", name: "Standup Scribe" } }],
  ]);
  expect(action().getAttribute("aria-busy")).toBe("false");
  expect(mocks.alert).not.toHaveBeenCalled();
});

it("opens the bot an earlier install made", async () => {
  mocks.params = { slug: "standup-scribe" };
  const get = hold("bots/get", () => ({ ...listingAnswer(), botId: "bot-9" }));
  await render(<BotMarketDetailScreen />);
  expect(action().textContent).toBe("Open");
  await act(async () => action().click());
  await settle();
  expect(action().getAttribute("aria-busy")).toBe("true");
  expect(get.calls()[0]?.slice(0, 2)).toEqual(["bots/get", { botId: "bot-9" }]);

  await get.finish(bot);
  expect(mocks.openFromSettingsSheet.mock.calls).toEqual([
    [mocks.router, { pathname: "/thread", params: { botId: "bot-9", name: "Standup Scribe" } }],
  ]);
});

it("asks to check a listing that changed since it was shown, and reads it again", async () => {
  mocks.params = { slug: "standup-scribe" };
  const install = hold("botMarketplace/install");
  await render(<BotMarketDetailScreen />);
  expect(mocks.rpc.mock.calls.filter(([proc]) => proc === "botMarketplace/get")).toHaveLength(1);
  await act(async () => action().click());
  await install.finish(changed);
  expect(mocks.alert.mock.calls).toEqual([["This bot was just updated. Check it again."]]);
  expect(mocks.rpc.mock.calls.filter(([proc]) => proc === "botMarketplace/get")).toHaveLength(2);
});

it("says in an alert why a bot was not installed", async () => {
  mocks.params = { slug: "standup-scribe" };
  const install = hold("botMarketplace/install");
  await render(<BotMarketDetailScreen />);
  await act(async () => action().click());
  await install.finish(new Error("Server said no"));
  expect(mocks.alert.mock.calls).toEqual([["Could not add the bot", "Server said no"]]);
  expect(action().getAttribute("aria-busy")).toBe("false");
  expect(mocks.addToSearchInbox).not.toHaveBeenCalled();
  expect(mocks.openFromSettingsSheet).not.toHaveBeenCalled();
});

it("previews the instructions and skill body folded away before install", async () => {
  mocks.params = { slug: "standup-scribe" };
  mocks.rpc.mockResolvedValue({
    listing: {
      ...listing,
      instructions: "Ask each person, then post the round.",
      skills: [{ name: "Collect", description: "Gathers updates", body: "Read every thread." }],
    },
    botId: null,
    installedVersion: null,
  });
  await render(<BotMarketDetailScreen />);
  // The instructions row carries the listing's name as its detail.
  const configRow = () =>
    [...container.querySelectorAll("button")].find((entry) =>
      entry.textContent?.startsWith("InstructionsStandup Scribe"),
    );
  // The instructions fold away behind their row; nothing shows until it opens.
  expect(container.textContent).not.toContain("Ask each person, then post the round.");
  expect(configRow()?.getAttribute("aria-expanded")).toBe("false");
  await act(async () => configRow()?.click());
  await settle();
  expect(configRow()?.getAttribute("aria-expanded")).toBe("true");
  expect(container.textContent).toContain("Ask each person, then post the round.");

  const skillRow = () =>
    [...container.querySelectorAll("button")].find((entry) =>
      entry.textContent?.startsWith("CollectGathers updates"),
    );
  await act(async () => skillRow()?.click());
  await settle();
  expect(container.textContent).toContain("Read every thread.");
});

it("shows a listing app the catalog does not know as its slug", async () => {
  mocks.params = { slug: "standup-scribe" };
  const catalogItem = {
    connectorId: "test",
    slug: "example",
    name: "Example app",
    logo: null,
    connected: false,
    noAuth: false,
  };
  mocks.rpc.mockImplementation((proc: string) =>
    proc === "connections/catalog"
      ? Promise.resolve([catalogItem])
      : proc === "bots/get"
        ? Promise.resolve(bot)
        : Promise.resolve({
            listing: { ...listing, apps: ["example", "unlisted-app"] },
            botId: null,
            installedVersion: null,
          }),
  );
  await render(<BotMarketDetailScreen />);
  // The known app shows its catalog name; the unknown one still shows, as its slug.
  await vi.waitFor(() => expect(container.textContent).toContain("Example app"));
  expect(container.textContent).toContain("unlisted-app");
});

it("keeps showing listing apps as slugs when the catalog read fails", async () => {
  mocks.params = { slug: "standup-scribe" };
  mocks.rpc.mockImplementation((proc: string) =>
    proc === "connections/catalog"
      ? Promise.reject(new Error("Catalogue could not be reached"))
      : proc === "bots/get"
        ? Promise.resolve(bot)
        : Promise.resolve({
            listing: { ...listing, apps: ["unlisted-app"] },
            botId: null,
            installedVersion: null,
          }),
  );
  await render(<BotMarketDetailScreen />);
  expect(container.textContent).toContain("unlisted-app");
});

it("prefers the connected entry when the catalog lists one app twice", async () => {
  mocks.params = { slug: "standup-scribe" };
  const entry = (name: string, connected: boolean) => ({
    connectorId: "test",
    slug: "example",
    name,
    logo: null,
    connected,
    noAuth: false,
  });
  mocks.rpc.mockImplementation((proc: string) =>
    proc === "connections/catalog"
      ? Promise.resolve([entry("Example draft", false), entry("Example live", true)])
      : proc === "bots/get"
        ? Promise.resolve(bot)
        : Promise.resolve({
            listing: { ...listing, apps: ["example"] },
            botId: null,
            installedVersion: null,
          }),
  );
  await render(<BotMarketDetailScreen />);
  await vi.waitFor(() => expect(container.textContent).toContain("Example live"));
  expect(container.textContent).not.toContain("Example draft");
});
