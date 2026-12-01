import { MarketplaceBotSchema } from "@rakazo/contracts";
import { expect, it } from "vitest";
import { listingFields, newListing, parseListing } from "./admin-bot-form";
import { importListingJson, listingJson } from "./admin-bot-json";

/** Tests that do not exercise the rename refusal still have to word it; this one stays unused. */
const unusedCopy = () => "";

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
  const text = listingJson(form, base, "bot-fallback", listing);
  expect(JSON.parse(text)).toEqual(listing);
});

it("imports a pasted listing into every form field, including the base it does not edit", () => {
  const imported = importListingJson(JSON.stringify(listing), null, unusedCopy);
  expect(imported.ok).toBe(true);
  if (!imported.ok) return;
  expect(imported.form).toEqual(listingFields(listing).form);
  expect(imported.base).toEqual(listingFields(listing).base);
  expect(imported.listing).toEqual(listing);
  expect(imported.form.outcomes).toBe("A scannable briefing.");
  expect(imported.form.apps).toBe("gmail");
  expect(imported.base.author).toEqual({ name: "Someone", url: "https://example.com" });
  expect(imported.base.homepage).toBe("https://example.com/bot");
  expect(imported.base.setupMinutes).toBe(5);
  expect(imported.base.versionNote).toBe("Added weather.");
});

it("keeps an outcome with a line break inside and a spaced tagline through export and save", () => {
  const pasted = MarketplaceBotSchema.parse({
    ...listing,
    outcomes: ["First\nsecond"],
    tagline: "  Spaced tagline  ",
  });
  const imported = importListingJson(JSON.stringify(pasted), null, unusedCopy);
  expect(imported.ok).toBe(true);
  if (!imported.ok) return;
  // The document and the save are built the way the component builds them: untouched fields
  // carry the parsed values verbatim, not the form's reshape of them.
  expect(
    JSON.parse(listingJson(imported.form, imported.base, "bot-fallback", imported.listing)),
  ).toEqual(pasted);
  const parsed = parseListing(imported.form, imported.base, "bot-fallback", imported.listing);
  expect(parsed.success && parsed.data).toEqual(pasted);
});

it("keeps an outcome that contains CRLF through export and save", () => {
  const crlf = MarketplaceBotSchema.parse({
    ...listing,
    outcomes: ["One\r\nTwo"],
    instructions: "Line one\r\nLine two",
  });
  const imported = importListingJson(JSON.stringify(crlf), null, unusedCopy);
  expect(imported.ok).toBe(true);
  if (!imported.ok) return;
  // A textarea reads CRLF as LF, so the control shows the same text the rendering produces.
  expect(imported.form.outcomes).toBe("One\nTwo");
  expect(
    JSON.parse(listingJson(imported.form, imported.base, "bot-fallback", imported.listing)),
  ).toEqual(crlf);
  const parsed = parseListing(imported.form, imported.base, "bot-fallback", imported.listing);
  expect(parsed.success && parsed.data.outcomes).toEqual(["One\r\nTwo"]);
});

it("reshapes a field once its control no longer shows the applied value", () => {
  const imported = importListingJson(JSON.stringify(listing), null, unusedCopy);
  expect(imported.ok).toBe(true);
  if (!imported.ok) return;
  const parsed = parseListing(
    { ...imported.form, outcomes: "First\nsecond" },
    imported.base,
    "bot-fallback",
    imported.listing,
  );
  expect(parsed.success && parsed.data.outcomes).toEqual(["First", "second"]);
});

it("labels a root-level schema failure as JSON", () => {
  const imported = importListingJson("[]", null, unusedCopy);
  expect(imported.ok).toBe(false);
  if (imported.ok) return;
  expect(imported.issues[0]?.field).toBe("JSON");
});

it("refuses a paste that renames a listing under edit, worded by the caller", () => {
  const renamed = JSON.stringify({ ...listing, id: "evening-briefing" });
  const underEdit = importListingJson(
    renamed,
    listing.id,
    ({ pastedId }) => `keep ${pastedId} out`,
  );
  expect(underEdit.ok).toBe(false);
  if (underEdit.ok) return;
  expect(underEdit.issues).toEqual([{ field: "id", message: "keep evening-briefing out" }]);
  expect(importListingJson(renamed, null, unusedCopy).ok).toBe(true);
});

it("reports the field a schema-breaking paste broke, and imports nothing", () => {
  const broken = { ...listing, tagline: "" };
  const imported = importListingJson(JSON.stringify(broken), null, unusedCopy);
  expect(imported.ok).toBe(false);
  if (imported.ok) return;
  expect(imported.issues).toEqual([{ field: "tagline", message: expect.any(String) }]);
});

it("reports nested paths and unknown fields of a broken paste", () => {
  const imported = importListingJson(
    JSON.stringify({ ...listing, author: { name: "Someone", url: "ftp://x" }, extra: true }),
    null,
    unusedCopy,
  );
  expect(imported.ok).toBe(false);
  if (imported.ok) return;
  expect(imported.issues).toEqual([
    { field: "author.url", message: expect.any(String) },
    { field: "JSON", message: expect.stringContaining("extra") },
  ]);
});

it("reports invalid JSON text itself", () => {
  const imported = importListingJson("{not json", null, unusedCopy);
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
  const imported = importListingJson(text, null, unusedCopy);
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
  const imported = importListingJson(text, null, unusedCopy);
  expect(imported.ok).toBe(false);
});
