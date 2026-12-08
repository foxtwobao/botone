import { useLingui } from "@lingui/react/macro";
import type { MarketplaceBot } from "@rakazo/contracts";
import { Button, FieldGroup, Textarea, writeClipboard } from "@rakazo/ui-web";
import { useState } from "react";
import { Notice } from "../Notice";
import type { ListingBase, ListingForm } from "./admin-bot-form";
import type { JsonImportIssue } from "./admin-bot-json";
import { listingJson } from "./admin-bot-json";

/**
 * The form's listing as one editable JSON document: paste a full listing here (for example one
 * an AI wrote) and the form fields take its values, or copy the current one out to edit.
 *
 * The parent owns the pasted-but-unapplied text and the apply, so a paste survives tab
 * switches and is applied before a save; `draft` is null when the document shows the form's
 * own listing again. `kept` is the listing last applied, and the document is built exactly
 * like a save builds it, so what the copy exports is what a save would save.
 */
export function AdminBotJsonView({
  form,
  base,
  fallbackId,
  kept,
  draft,
  onDraftChange,
  issues,
  onApply,
}: {
  form: ListingForm;
  base: ListingBase;
  fallbackId: string;
  /** The listing last applied, whose untouched reshaped fields pass through verbatim. */
  kept: MarketplaceBot | null;
  /** Unapplied paste, or null when the document shows the form's listing. */
  draft: string | null;
  onDraftChange: (text: string | null) => void;
  /** Problems of the last apply attempt, or null when none. */
  issues: JsonImportIssue[] | null;
  onApply: () => void;
}) {
  const { t } = useLingui();
  const [copied, setCopied] = useState(false);
  const value = draft ?? listingJson(form, base, fallbackId, kept);

  return (
    <section className="space-y-4">
      <FieldGroup>
        <Textarea
          aria-label={t`Listing JSON`}
          className="font-mono"
          rows={20}
          spellCheck={false}
          value={value}
          aria-invalid={Boolean(issues?.length)}
          onChange={(event) => onDraftChange(event.target.value)}
        />
        {issues?.length ? (
          <Notice tone="error" className="space-y-1">
            {issues.map((issue, index) => (
              // Issues can repeat a path (author.url and author.name both fail), so they are
              // listed in order rather than keyed by path.
              <span key={index} className="block">
                <span className="font-mono">{issue.field}</span>: {issue.message}
              </span>
            ))}
            <span className="block">{t`The listing was not changed.`}</span>
          </Notice>
        ) : null}
      </FieldGroup>
      <div className="flex flex-wrap items-center justify-end gap-3">
        <p aria-live="polite" className="mr-auto text-body-sm text-muted-foreground">
          {copied ? t`Copied` : ""}
        </p>
        <Button
          type="button"
          variant="outline"
          onClick={() => {
            // Copies the text the field shows, paste included, not the last applied listing.
            void writeClipboard(value).then((ok) => setCopied(ok));
          }}
        >
          {t`Copy JSON`}
        </Button>
        <Button type="button" variant="secondary" disabled={draft === null} onClick={onApply}>
          {t`Apply JSON`}
        </Button>
      </div>
    </section>
  );
}
