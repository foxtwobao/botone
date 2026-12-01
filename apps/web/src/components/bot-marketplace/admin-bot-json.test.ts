import { MarketplaceBotSchema } from "@rakazo/contracts";
import { expect, it } from "vitest";
import { listingFields, newListing } from "./admin-bot-form";
import { importListingJson, listingJson } from "./admin-bot-json";

const listing = MarketplaceBotSchema.parse({
  id: "morning-briefing",
  version: 3,
  name: "Morning briefing",
  summary: "A custom summary.",
  sample: "**Today**",
  description: "Copied from the bot.",
  instructions: "Summarise the day.",
  skills: [{ name: "Weather check", description: "Looks up the forecast.", body: "Use the API." }],
  routines: [{ name: "Briefing", prompt: "Send it.", crons: ["0 8 * * 1-5"] }],
  apps: ["gmail"],
  author: { name: "Someone", url: "https://example.com" },
  license: "MIT",
  category: "sales",
  tagline: "Your weekday morning overview.",
  outcomes: ["A scannable briefing."],
  setupMinutes: 5,
  homepage: "https://example.com/bot",
  tags: ["morning"],
  versionNote: "Added weather.",
  intro: "I brief you every morning.",
  firstQuestion: "Which city?",
});

it("exports the whole listing the form describes, including fields it does not edit", () => {
  const { form, base } = listingFields(listing);
  const text = listingJson(form, base, "bot-fallback");
  expect(JSON.parse(text)).toEqual(listing);
});

it("imports a pasted listing into every form field, including the base it does not edit", () => {
  const imported = importListingJson(JSON.stringify(listing));
  expect(imported.ok).toBe(true);
  if (!imported.ok) return;
  expect(imported.form).toEqual(listingFields(listing).form);
  expect(imported.base).toEqual(listingFields(listing).base);
  expect(imported.form.outcomes).toBe("A scannable briefing.");
  expect(imported.form.apps).toBe("gmail");
  expect(imported.base.author).toEqual({ name: "Someone", url: "https://example.com" });
  expect(imported.base.homepage).toBe("https://example.com/bot");
  expect(imported.base.setupMinutes).toBe(5);
  expect(imported.base.versionNote).toBe("Added weather.");
});

it("reports the field a schema-breaking paste broke, and imports nothing", () => {
  const broken = { ...listing, tagline: "" };
  const imported = importListingJson(JSON.stringify(broken));
  expect(imported.ok).toBe(false);
  if (imported.ok) return;
  expect(imported.issues).toEqual([{ field: "tagline", message: expect.any(String) }]);
});

it("reports nested paths and unknown fields of a broken paste", () => {
  const imported = importListingJson(
    JSON.stringify({ ...listing, author: { name: "Someone", url: "ftp://x" }, extra: true }),
  );
  expect(imported.ok).toBe(false);
  if (imported.ok) return;
  expect(imported.issues).toEqual([
    { field: "author.url", message: expect.any(String) },
    { field: "", message: expect.stringContaining("extra") },
  ]);
});

it("reports invalid JSON text itself", () => {
  const imported = importListingJson("{not json");
  expect(imported).toEqual({
    ok: false,
    issues: [{ field: "json", message: expect.any(String) }],
  });
});

it("round-trips a new listing through export and import", () => {
  const { form, base } = newListing();
  const filled = {
    ...form,
    name: "Daily Digest",
    tagline: "A digest.",
    outcomes: "Lists things.",
    sample: "10:00 review",
    instructions: "Summarise the day.",
  };
  const text = listingJson(filled, base, "bot-fallback");
  const imported = importListingJson(text);
  expect(imported.ok).toBe(true);
  if (!imported.ok) return;
  expect(imported.form).toMatchObject({ name: "Daily Digest", tagline: "A digest." });
  expect(imported.base.id).toBe("daily-digest");
});

it("exports an incomplete new listing as-is, which import then refuses by schema", () => {
  const { form, base } = newListing();
  const filled = { ...form, name: "Daily Digest", tagline: "A digest." };
  const text = listingJson(filled, base, "bot-fallback");
  expect(JSON.parse(text)).toMatchObject({ id: "daily-digest", name: "Daily Digest" });
  const imported = importListingJson(text);
  expect(imported.ok).toBe(false);
});
