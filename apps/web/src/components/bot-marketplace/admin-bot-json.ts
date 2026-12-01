import { MarketplaceBotSchema } from "@rakazo/contracts";
import type { ListingBase, ListingForm } from "./admin-bot-form";
import { buildListing, listingFields } from "./admin-bot-form";

/** The complete listing the form describes, pretty-printed for pasting into an AI chat. */
export function listingJson(form: ListingForm, base: ListingBase, fallbackId: string): string {
  return JSON.stringify(buildListing(form, base, fallbackId), null, 2);
}

/** Where a pasted JSON went wrong, ready for the form's field-error display. */
export type JsonImportIssue = {
  /** The failing field of the listing, or `json` when the text is not a listing at all. */
  field: string;
  message: string;
};

export type JsonImport =
  | { ok: true; form: ListingForm; base: ListingBase }
  | { ok: false; issues: JsonImportIssue[] };

/**
 * Reads a pasted listing: it must match `MarketplaceBotSchema`, the one check the server
 * enforces. Nothing is written until it parses cleanly.
 */
export function importListingJson(text: string): JsonImport {
  let data: unknown;
  try {
    data = JSON.parse(text);
  } catch (error) {
    return { ok: false, issues: [{ field: "json", message: (error as Error).message }] };
  }
  const parsed = MarketplaceBotSchema.safeParse(data);
  if (!parsed.success) {
    return {
      ok: false,
      issues: parsed.error.issues.map((issue) => ({
        field: issue.path.map(String).join("."),
        message: issue.message,
      })),
    };
  }
  return { ok: true, ...listingFields(parsed.data) };
}
