import type { MarketplaceBot } from "@rakazo/contracts";
import { MarketplaceBotSchema } from "@rakazo/contracts";
import type { ListingBase, ListingForm } from "./admin-bot-form";
import { buildListing, listingFields } from "./admin-bot-form";

/**
 * The complete listing the form describes, pretty-printed for pasting into an AI chat. `kept`
 * passes through exactly as a save would save it: the document shows what would be saved.
 */
export function listingJson(
  form: ListingForm,
  base: ListingBase,
  fallbackId: string,
  kept: MarketplaceBot | null = null,
): string {
  return JSON.stringify(buildListing(form, base, fallbackId, kept), null, 2);
}

/** Where a pasted JSON went wrong, ready for the form's field-error display. */
export type JsonImportIssue = {
  /** The failing field of the listing, or `json` when the text is not a listing at all. */
  field: string;
  message: string;
};

export type JsonImport =
  | { ok: true; form: ListingForm; base: ListingBase; listing: MarketplaceBot }
  | { ok: false; issues: JsonImportIssue[] };

/** The plain pieces of the rename refusal, worded where the language lives. */
export type RenameRefusal = { keptId: string; pastedId: string };

/**
 * Reads a pasted listing: it must match `MarketplaceBotSchema`, the one check the server
 * enforces. `currentId` rejects a paste that would rename a listing being edited, which the
 * server refuses. `renameRefusal` words that one refusal, since the message belongs to the
 * caller's language. Nothing is written until it parses cleanly.
 */
export function importListingJson(
  text: string,
  currentId: string | null = null,
  renameRefusal: (refusal: RenameRefusal) => string = ({ pastedId }) =>
    `A listing keeps its id; create a new bot for "${pastedId}".`,
): JsonImport {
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
        field: issue.path.length
          ? issue.path.map(String).join(".")
          : // A root failure (an array, a bare string) names no field, so say it is the JSON itself.
            "JSON",
        message: issue.message,
      })),
    };
  }
  if (currentId && parsed.data.id !== currentId) {
    return {
      ok: false,
      issues: [
        {
          field: "id",
          message: renameRefusal({ keptId: currentId, pastedId: parsed.data.id }),
        },
      ],
    };
  }
  return { ok: true, ...listingFields(parsed.data), listing: parsed.data };
}
