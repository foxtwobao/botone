// The M14 market decoders and rules, replayed from the real ArkTS sources so their parse rules
// are checked offline on every push (hypium needs a device). The sources are the .ets files
// loaded as erasable TypeScript (the trick the other harmony port tests use); the outDir mirrors
// the real layout so the relative imports stay untouched. RpcError is replaced with a stand-in
// carrying just the status and reason the changed-rule reads.
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { BOT_MARKETPLACE_CHANGED, MarketplaceBotSchema } from "@rakazo/contracts";
import { afterAll, describe, expect, it } from "vitest";
import type * as decodeMarket from "../entry/src/main/ets/contract/decode-market.ets";
import type * as marketRules from "../entry/src/main/ets/features/market/market-rules.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-market-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));

const copy = (etsPath: string, outPath: string, transform: (source: string) => string): void => {
  const file = path.join(outDir, outPath);
  mkdirSync(path.dirname(file), { recursive: true });
  writeFileSync(file, transform(readFileSync(path.join(appRoot, etsPath), "utf8")));
};
const asTs = (source: string): string =>
  source
    .replace(/from '(\.[^']*?)'/g, "from '$1.ts'")
    .replace(/Record<string, Object>/g, "Record<string, object>");

copy("entry/src/main/ets/contract/decode-market.ets", "contract/decode-market.ts", asTs);
copy("entry/src/main/ets/contract/decode.ets", "contract/decode.ts", (source) =>
  source.replace(
    "import type { UploadLimits } from '../thread/attachments';",
    "interface UploadLimits { maxUploadSizeBytes?: number; maxAttachmentsPerMessage?: number }",
  ),
);
copy(
  "entry/src/main/ets/features/market/market-rules.ets",
  "features/market/market-rules.ts",
  asTs,
);
copy("entry/src/main/ets/net/errors.ets", "net/errors.ts", (source) =>
  source
    // The shared file's remaining imports (i18n) are irrelevant to the two fields the rules read;
    // only the class shape is ported, matching the fields isMarketplaceChanged consumes.
    .replace(
      /^[\s\S]*$/,
      [
        "export class RpcError extends Error {",
        "  status: number;",
        "  code: string = '';",
        "  retryAfterMs: number = -1;",
        "  transport: boolean = false;",
        "  timedOut: boolean = false;",
        "  reason: string = '';",
        "  constructor(message: string, status: number = 0) {",
        "    super(message);",
        "    this.status = status;",
        "  }",
        "}",
        "export function errorText(error: RpcError | null, fallback: string = ''): string {",
        "  return error === null ? fallback : error.message || fallback;",
        "}",
        "export function isServerUnreachable(error: RpcError | null): boolean {",
        "  return error !== null && (error.transport || error.timedOut);",
        "}",
        "",
      ].join("\n"),
    ),
);
const decoder: typeof decodeMarket = await import(
  pathToFileURL(path.join(outDir, "contract/decode-market.ts")).href
);
const rules = (await import(
  pathToFileURL(path.join(outDir, "features/market/market-rules.ts")).href
)) as typeof marketRules;

/** A minimal published listing body, valid under the real MarketplaceBotSchema. */
function listingBody(over: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    id: "topic-watch",
    version: 3,
    name: "Topic Watch",
    summary: "One line.",
    sample: "**Example**",
    description: "What it does.",
    instructions: "Do the job.",
    skills: [{ name: "Watch", description: "Watches.", body: "the skill text" }],
    routines: [{ name: "Weekly digest", prompt: "Digest.", crons: ["0 9 * * 1"] }],
    apps: [],
    author: { name: "BotONE Team" },
    license: "Apache-2.0",
    category: "personal",
    tagline: "A weekly digest.",
    outcomes: ["A digest every Monday.", "Source links."],
    ...over,
  };
}

describe("harmony market decoders", () => {
  it("decodes the catalog, dropping bad rows and reading botId null as null", () => {
    const catalog = decoder.decodeMarketCatalog({
      entries: [
        {
          slug: "topic-watch",
          name: "Topic Watch",
          tagline: "A weekly digest.",
          category: "personal",
          version: 2,
          featured: true,
          sortOrder: 10,
          apps: ["mail"],
          botId: null,
        },
        { slug: "", name: "No slug" },
        { slug: "ok-name" },
        "junk",
        {
          slug: "pr-reviewer",
          name: "PR Reviewer",
          tagline: "First review.",
          category: "engineering",
          version: 1,
          botId: "bot-9",
        },
      ],
    });
    expect(catalog).toEqual([
      {
        slug: "topic-watch",
        name: "Topic Watch",
        tagline: "A weekly digest.",
        category: "personal",
        version: 2,
        botId: null,
      },
      {
        slug: "pr-reviewer",
        name: "PR Reviewer",
        tagline: "First review.",
        category: "engineering",
        version: 1,
        botId: "bot-9",
      },
    ]);
    expect(decoder.decodeMarketCatalog({ entries: "no" })).toBeNull();
    expect(decoder.decodeMarketCatalog(null)).toBeNull();
  });

  it("decodes the listing; installedVersion absent reads null", () => {
    const listing = decoder.decodeMarketListingResult({
      listing: { ...listingBody(), versionNote: "Faster digest.", instructionsExtra: true },
      botId: "bot-7",
      unknownExtra: true,
    });
    expect(listing).toEqual({
      listing: {
        id: "topic-watch",
        version: 3,
        name: "Topic Watch",
        category: "personal",
        tagline: "A weekly digest.",
        description: "What it does.",
        instructions: "Do the job.",
        sample: "**Example**",
        outcomes: ["A digest every Monday.", "Source links."],
        versionNote: "Faster digest.",
        skills: [{ name: "Watch", description: "Watches.", body: "the skill text" }],
        routines: [{ name: "Weekly digest", prompt: "Digest.", crons: ["0 9 * * 1"] }],
        apps: [],
        authorName: "BotONE Team",
        license: "Apache-2.0",
      },
      botId: "bot-7",
      installedVersion: null,
    });
    const installed = decoder.decodeMarketListingResult({
      listing: listingBody(),
      botId: null,
      installedVersion: 2,
    });
    expect(installed?.installedVersion).toBe(2);
    expect(installed?.listing.versionNote).toBeNull();
    expect(decoder.decodeMarketListingResult({ listing: { id: "x" }, botId: null })).toBeNull();
    expect(decoder.decodeMarketListingResult(null)).toBeNull();
  });

  it("decodes the install output", () => {
    expect(
      decoder.decodeMarketInstallOutput({
        bot: { id: "bot-7", name: "Topic Watch" },
        created: true,
      }),
    ).toEqual({ botId: "bot-7", botName: "Topic Watch", created: true });
    expect(decoder.decodeMarketInstallOutput({ bot: { id: "bot-7" }, created: false })).toBeNull();
    expect(decoder.decodeMarketInstallOutput({ ok: true })).toBeNull();
  });
});

describe("harmony market rules", () => {
  const entry = (category: string, slug: string) => ({
    slug,
    name: slug,
    tagline: "t",
    category,
    version: 1,
    botId: null,
  });

  it("groups in the contract's category order, empty groups out", () => {
    // The pin: the order IS MarketplaceBotSchema's own enum, not a hand-written list.
    expect(rules.MARKET_CATEGORIES).toEqual(
      MarketplaceBotSchema.shape.category.options as unknown as string[],
    );
    const groups = rules.groupCatalogEntries([
      entry("operations", "op-1"),
      entry("personal", "p-1"),
      entry("personal", "p-2"),
      entry("engineering", "e-1"),
    ]);
    expect(groups?.map((group) => group.map((row) => row.slug))).toEqual([
      ["p-1", "p-2"],
      ["e-1"],
      ["op-1"],
    ]);
  });

  it("recognizes the 412 listing_changed refusal by the contracts constant", async () => {
    expect(rules.MARKETPLACE_CHANGED).toBe(BOT_MARKETPLACE_CHANGED);
    const errors = (await import(pathToFileURL(path.join(outDir, "net/errors.ts")).href)) as {
      RpcError: new (message: string, status?: number) => { reason: string };
    };
    const changed = new errors.RpcError("changed", 412);
    changed.reason = BOT_MARKETPLACE_CHANGED;
    expect(rules.isMarketplaceChanged(changed as never)).toBe(true);
    const sameStatusNoReason = new errors.RpcError("other", 412);
    expect(rules.isMarketplaceChanged(sameStatusNoReason as never)).toBe(false);
    const wrongStatus = new errors.RpcError("older", 500);
    wrongStatus.reason = BOT_MARKETPLACE_CHANGED;
    expect(rules.isMarketplaceChanged(wrongStatus as never)).toBe(false);
    expect(rules.isMarketplaceChanged(null)).toBe(false);
  });

  it("sends exactly slug and version", () => {
    expect(rules.installInput("topic-watch", 3)).toEqual({ slug: "topic-watch", version: 3 });
  });

  it("flags a newer version only for an older install", () => {
    expect(rules.listingHasNewerVersion(2, 3)).toBe(true);
    expect(rules.listingHasNewerVersion(3, 3)).toBe(false);
    expect(rules.listingHasNewerVersion(4, 3)).toBe(false);
    expect(rules.listingHasNewerVersion(null, 3)).toBe(false);
  });

  it("shows a listing only to the page whose slug asked for it", () => {
    // The store keeps the last rows while a read is in flight or has failed; the gate is what
    // keeps an earlier visit's listing off a page whose route named another slug — render and
    // install both read through it.
    const listing = {
      listing: { id: "topic-watch", version: 2, name: "Topic Watch" },
      botId: null,
      installedVersion: null,
    } as unknown as Parameters<typeof rules.listingForSlug>[0];
    const stale = {
      listing: { id: "pr-reviewer", version: 1, name: "PR Reviewer" },
      botId: "bot-2",
      installedVersion: 1,
    } as unknown as Parameters<typeof rules.listingForSlug>[0];
    expect(rules.listingForSlug(listing, "topic-watch", "topic-watch")).toBe(listing);
    // Another page's slug: no data, no matter what the store still paints.
    expect(rules.listingForSlug(listing, "topic-watch", "pr-reviewer")).toBeNull();
    // The same shape after a failed re-read left the old rows: the gate refuses them too.
    expect(rules.listingForSlug(stale, "pr-reviewer", "topic-watch")).toBeNull();
    // No listing at all.
    expect(rules.listingForSlug(null, "", "topic-watch")).toBeNull();
  });

  it("decides the install tap from the same gates the page renders", () => {
    // MarketBotPage's onTap replays installTapDecision on its already slug-gated listing; these
    // pin the three outcomes so a device test and the page cannot drift apart on when a
    // refused version may be sent.
    const listing = (botId: string | null) =>
      ({
        listing: { id: "topic-watch", version: 2, name: "Topic Watch" },
        botId,
        installedVersion: null,
      }) as unknown as Parameters<typeof rules.installTapDecision>[0];
    // A fresh uninstalled listing sends.
    expect(rules.installTapDecision(listing(null), false)).toBe("send");
    // A refused version is blocked past the disabled state, even with rows on screen.
    expect(rules.installTapDecision(listing(null), true)).toBe("blocked");
    // An installed listing opens instead of sending.
    expect(rules.installTapDecision(listing("market-topic-watch"), false)).toBe("open");
    // No listing this page may act on.
    expect(rules.installTapDecision(null, false)).toBe("blocked");
  });
});
