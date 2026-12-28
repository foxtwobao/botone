// The market surface of the offline fixture server (M14): the catalog and listing reads, the
// install write (idempotent per slug, records the bot in the roster) and the control routes
// (/__marketControl: failReads, bump). Mounted from spike-sse-server.mjs, the server's one
// daemon. Every listing, slug, bot and id here is a fake probe, never a real one.

import { seededBot } from "./bots/fixture.mjs";
import { outputJson } from "./bots/fixture-contract.mjs";
import { bearer, json, rpcError } from "./fixture-http.mjs";
import { installRoutineTemplate } from "./routines/fixture.mjs";

const CHANGED_REASON = "listing_changed";

function seedListings() {
  return [
    {
      slug: "topic-watch",
      name: "Topic Watch",
      tagline: "A weekly digest of your topics.",
      category: "personal",
      version: 2,
      author: { name: "BotONE Team" },
      license: "Apache-2.0",
      description: "What the digest covers.",
      instructions: "Write a concise weekly digest with source links.",
      sample: "**Example**\n\ndigest body",
      outcomes: ["A digest every Monday.", "Source links."],
      versionNote: null,
      skills: [{ name: "Watch", description: "Watches your topics.", body: "skill text" }],
      routines: [{ name: "Weekly digest", prompt: "Send the digest.", crons: ["0 9 * * 1"] }],
      apps: ["gmail", "notion"],
      intro: "Every Monday I send the digest.",
    },
    {
      slug: "pr-reviewer",
      name: "PR Reviewer",
      tagline: "A first review of every pull request.",
      category: "engineering",
      version: 1,
      author: { name: "BotONE Team" },
      license: "Apache-2.0",
      description: "Reviews before you open them.",
      instructions: "Review the diff and report correctness risks first.",
      sample: "**Review**\n\nthe points",
      outcomes: ["The most important points first."],
      versionNote: null,
      skills: [],
      routines: [],
      apps: [],
      intro: "Paste a pull request link and I review it.",
    },
  ];
}

let listings = seedListings();
const installedBySlug = new Map(); // slug -> { botId, botName, version }
let installs = [];
let failReads = false;

export function resetMarketFixture(rosterBots) {
  listings = seedListings();
  installedBySlug.clear();
  installs = [];
  failReads = false;
  // A roster bot the seed pretends one install made, so a default catalog row shows its Added
  // mark; the bot row itself lives in the roster the server already seeds.
  installedBySlug.set("pr-reviewer", {
    botId: rosterBots.some((bot) => bot.id === "bot-2") ? "bot-2" : "bot-market-seed",
    botName: "PR Reviewer",
    version: 1,
  });
}

function listingOf(entry) {
  return {
    id: entry.slug,
    version: entry.version,
    name: entry.name,
    summary: entry.tagline,
    category: entry.category,
    tagline: entry.tagline,
    description: entry.description,
    instructions: entry.instructions,
    sample: entry.sample,
    outcomes: entry.outcomes,
    versionNote: entry.versionNote ?? undefined,
    skills: entry.skills,
    routines: entry.routines,
    apps: entry.apps,
    author: entry.author,
    license: entry.license,
    intro: entry.intro,
  };
}

/** The market RPCs; true when this route answered. rosterBots is the server's live roster array
 *  (the one resetRoster rebuilds), so an install can add the bot row the roster reads. */
export function handleMarketRpc(req, res, body, rosterBots) {
  if (!req.url.startsWith("/rpc/botMarketplace/")) return false;
  if (bearer(req) !== "fake-token") {
    rpcError(res, 401, "UNAUTHORIZED", "Session expired");
    return true;
  }
  if (failReads && req.url !== "/rpc/botMarketplace/install") {
    res.destroy();
    return true;
  }
  const input = JSON.parse(body || "{}").json ?? {};
  if (req.url === "/rpc/botMarketplace/catalog") {
    outputJson(res, "botMarketplace.catalog", {
      entries: listings.map((entry) => {
        const made = installedBySlug.get(entry.slug);
        return {
          slug: entry.slug,
          name: entry.name,
          tagline: entry.tagline,
          category: entry.category,
          version: entry.version,
          featured: false,
          sortOrder: 0,
          author: entry.author,
          apps: entry.apps,
          botId: made ? made.botId : null,
        };
      }),
    });
    return true;
  }
  if (req.url === "/rpc/botMarketplace/get") {
    const entry = listings.find((row) => row.slug === input.slug);
    if (!entry) {
      rpcError(res, 404, "NOT_FOUND", "No bot has that slug.");
      return true;
    }
    const made = installedBySlug.get(entry.slug);
    outputJson(res, "botMarketplace.get", {
      listing: listingOf(entry),
      botId: made ? made.botId : null,
      installedVersion: made ? made.version : null,
    });
    return true;
  }
  if (req.url === "/rpc/botMarketplace/install") {
    const entry = listings.find((row) => row.slug === input.slug);
    if (!entry) {
      rpcError(res, 404, "NOT_FOUND", "No bot has that slug.");
      return true;
    }
    installs.push({ slug: input.slug, version: input.version });
    const existing = installedBySlug.get(entry.slug);
    if (existing) {
      const bot =
        rosterBots.find((row) => row.id === existing.botId) ??
        seededBot(existing.botId, existing.botName);
      outputJson(res, "botMarketplace.install", { bot, created: false });
      return true;
    }
    if (entry.version !== input.version) {
      // The 412 carries the reason the client recognizes; the shared rpcError has no data field,
      // so this answer is written directly (plan §10).
      json(res, 412, {
        json: {
          code: "PRECONDITION_FAILED",
          status: 412,
          message: "This bot changed. Look at it again before adding it.",
          data: { reason: CHANGED_REASON },
        },
      });
      return true;
    }
    const botId = `market-${entry.slug}`;
    installedBySlug.set(entry.slug, { botId, botName: entry.name, version: entry.version });
    installRoutineTemplate(entry.routines, botId);
    // The install's bot joins the roster (the real server creates a row); the client's explicit
    // reload reads it, because no roster signal is sent (plan: gap 1 stays a follow-up PR).
    let createdBot = rosterBots?.find((bot) => bot.id === botId);
    if (rosterBots && !createdBot) {
      createdBot = seededBot(botId, entry.name, {
        spaceId: "space-fake",
        description: entry.description,
        instructions: entry.instructions,
      });
      rosterBots.push(createdBot);
    }
    createdBot ??= seededBot(botId, entry.name, {
      description: entry.description,
      instructions: entry.instructions,
    });
    outputJson(res, "botMarketplace.install", { bot: createdBot, created: true });
    return true;
  }
  return false;
}

/** The market control routes; true when this route answered. */
export function handleMarketControl(req, res, body) {
  if (req.url === "/__marketControl") {
    const input = body ? JSON.parse(body) : {};
    if (typeof input.failReads === "boolean") failReads = input.failReads;
    if (typeof input.bump === "string") {
      const entry = listings.find((row) => row.slug === input.bump);
      if (entry) entry.version += 1;
    }
    json(res, 200, { ok: true, failReads, installs: installs.length });
    return true;
  }
  if (req.url === "/__marketState") {
    json(res, 200, { installs, installed: [...installedBySlug.keys()] });
    return true;
  }
  return false;
}
