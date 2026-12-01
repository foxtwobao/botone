import type { PrismaClient } from "@rakazo/db";

/**
 * One published bot listing, for the market screens. Its app is one the offline catalog offers
 * (GitHub), so the detail screen shows the app by name; all values are fixture copy.
 */
export async function ensureMarketListing(prisma: PrismaClient) {
  const listing = {
    id: "fixture-scribe",
    version: 1,
    name: "Fixture scribe",
    summary: "Collects the team's updates",
    sample: "**Yesterday**\n\n- Drafted the announcement\n\n**Blockers**\n\n- None",
    description: "Runs a daily round and posts one tidy summary.",
    instructions: [
      "Ask each teammate for their day's update.",
      "Post one summary before the workday ends.",
      "Never send a summary without showing the draft first.",
    ].join("\n"),
    skills: [
      {
        name: "Collect updates",
        description: "Gathers one update per teammate from the threads they answer in.",
        body: "Read each teammate's replies since the last round. One line per person: what they did and what blocks them. Skip anyone who already answered today's round.",
      },
    ],
    routines: [
      {
        name: "Evening round",
        prompt: "Collect the team's updates and post the day's summary.",
        crons: ["0 17 * * 1-5"],
      },
    ],
    apps: ["github"],
    author: { name: "Rakazo fixtures" },
    license: "Apache-2.0",
    category: "engineering" as const,
    tagline: "Never chase updates again",
    outcomes: [
      "A daily summary posted on time",
      "One question per teammate, not a form",
      "A routine you can pause in one tap",
    ],
    tags: ["fixture"],
  };
  await prisma.marketplaceBot.upsert({
    where: { slug: listing.id },
    create: {
      slug: listing.id,
      version: listing.version,
      status: "published",
      featured: true,
      sortOrder: 0,
      listing,
      publishedAt: new Date(),
      createdBy: "ios-screenshots",
      updatedBy: "ios-screenshots",
    },
    update: { listing, status: "published", featured: true, version: listing.version },
  });
}
