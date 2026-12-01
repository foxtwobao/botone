import { Button, FieldError, FieldGroup, Textarea, writeClipboard } from "@rakazo/ui-web";
import { useState } from "react";
import type { ListingBase, ListingForm } from "./admin-bot-form";
import type { JsonImportIssue } from "./admin-bot-json";
import { importListingJson, listingJson } from "./admin-bot-json";

/**
 * The form's listing as one editable JSON document: paste a full listing here (for example one
 * an AI wrote) and the form fields take its values, or copy the current one out to edit.
 */
export function AdminBotJsonView({
  form,
  base,
  fallbackId,
  onImport,
}: {
  form: ListingForm;
  base: ListingBase;
  fallbackId: string;
  onImport: (next: { form: ListingForm; base: ListingBase }) => void;
}) {
  const [issues, setIssues] = useState<JsonImportIssue[]>([]);
  const [copied, setCopied] = useState(false);
  // A paste in progress, kept with the listing JSON the form had when it started: once the form
  // moves on (another view changed a field), the paste no longer matches and is dropped.
  const [draft, setDraft] = useState<{ text: string; from: string } | null>(null);
  const current = listingJson(form, base, fallbackId);
  const value = draft && draft.from === current ? draft.text : current;

  const apply = () => {
    const tried = importListingJson(value);
    if (tried.ok) {
      setIssues([]);
      setDraft(null);
      onImport(tried);
    } else {
      setIssues(tried.issues);
    }
  };

  return (
    <section className="space-y-4">
      <FieldGroup>
        <Textarea
          aria-label="Listing JSON"
          className="font-mono"
          rows={20}
          spellCheck={false}
          value={value}
          aria-invalid={issues.length > 0}
          onChange={(event) => setDraft({ text: event.target.value, from: current })}
        />
        {issues.length ? (
          <div role="alert" className="space-y-1 text-body-sm text-destructive">
            {issues.map((issue, index) => (
              // Issues can repeat a path (author.url and author.name both fail), so they are
              // listed in order rather than keyed by path.
              <p key={index}>
                <span className="font-mono">{issue.field}</span>: {issue.message}
              </p>
            ))}
            <FieldError>The listing was not changed.</FieldError>
          </div>
        ) : null}
      </FieldGroup>
      <div className="flex flex-wrap items-center justify-end gap-3">
        <p aria-live="polite" className="mr-auto text-body-sm text-muted-foreground">
          {copied ? "Copied" : ""}
        </p>
        <Button
          type="button"
          variant="outline"
          onClick={() => {
            void writeClipboard(current).then((ok) => setCopied(ok));
          }}
        >
          Copy JSON
        </Button>
        <Button type="button" disabled={draft === null} onClick={apply}>
          Apply JSON
        </Button>
      </div>
    </section>
  );
}
