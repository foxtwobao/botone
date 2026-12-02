// @vitest-environment jsdom
import type { MarketplaceBotAdminRow } from "@rakazo/contracts";
import { MarketplaceBotSchema } from "@rakazo/contracts";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import type { ReactNode } from "react";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, beforeEach, expect, it, vi } from "vitest";

const api = vi.hoisted(() => ({
  create: vi.fn(),
  update: vi.fn(),
  setStatus: vi.fn(),
  fromBot: vi.fn(),
  sources: vi.fn(),
  navigate: vi.fn(),
}));

vi.mock("../../lib/query/query", () => ({
  useSpaceQueries: () => ({
    botMarketplace: {
      admin: {
        list: { key: () => ["admin-bots"] },
        sources: {
          queryOptions: () => ({ queryKey: ["sources"], queryFn: () => api.sources() }),
        },
      },
    },
  }),
  useSave: ({
    save,
    onSaved,
  }: {
    save: (input: never, client: unknown) => Promise<unknown>;
    onSaved?: (saved: unknown) => void;
  }) => ({
    run: (input: never) =>
      // The real hook records the failure as its error; this double keeps only the success path.
      void save(input, { botMarketplace: { admin: api } })
        .then((saved) => onSaved?.(saved))
        .catch(() => undefined),
    pending: false,
    error: null,
    reset: () => undefined,
  }),
}));
vi.mock("../../lib/query/user-error", () => ({ errorText: (error: Error) => error.message }));
vi.mock("@rakazo/i18n/cron", () => ({ cronLabels: () => ({}) }));
vi.mock("@rakazo/core", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@rakazo/core")>()),
  formatCron: (cron: string) => `at ${cron}`,
}));
vi.mock("react-router-dom", () => ({
  Link: ({ children, to }: { children: ReactNode; to: string }) => <a href={to}>{children}</a>,
  useNavigate: () => api.navigate,
}));
vi.mock("./admin-bot-listing-preview", () => ({
  AdminBotListingPreview: ({ listing }: { listing: { name: string; tagline: string } }) => (
    <div data-testid="bot-preview">
      {listing.name}: {listing.tagline}
    </div>
  ),
}));
vi.mock("@lingui/react/macro", () => ({
  useLingui: () => ({
    i18n: { locale: "en" },
    t: (strings: TemplateStringsArray, ...values: unknown[]) =>
      strings.reduce((text, part, index) => `${text}${values[index - 1] ?? ""}${part}`),
  }),
  Trans: ({ children }: { children: ReactNode }) => children,
  Plural: ({ value, one, other }: { value: number; one: string; other: string }) =>
    (value === 1 ? one : other).replace("#", String(value)),
}));

import { listingFields } from "./admin-bot-form";
import { AdminBotListingForm } from "./admin-bot-listing-form";

const listing = MarketplaceBotSchema.parse({
  id: "morning-briefing",
  version: 2,
  name: "Morning briefing",
  summary: "A weekday morning overview.",
  sample: "**Today**",
  description: "",
  instructions: "Summarise the day.",
  skills: [],
  routines: [{ name: "Daily", prompt: "Go.", crons: ["0 8 * * 1-5"] }],
  apps: ["gmail"],
  author: { name: "BotONE Team" },
  license: "Apache-2.0",
  category: "personal",
  tagline: "Your weekday morning overview.",
  outcomes: ["A scannable briefing."],
});
const row = (status: MarketplaceBotAdminRow["status"]): MarketplaceBotAdminRow => ({
  slug: listing.id,
  version: 2,
  status,
  featured: false,
  sortOrder: 0,
  listing,
  publishedAt: null,
  createdAt: "2026-11-12T00:00:00.000Z",
  updatedAt: "2026-11-12T00:00:00.000Z",
});

let container: HTMLDivElement;
let root: ReturnType<typeof createRoot>;

async function open(editing: MarketplaceBotAdminRow | null) {
  await act(async () => {
    root.render(
      <QueryClientProvider
        client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
      >
        <AdminBotListingForm row={editing} />
      </QueryClientProvider>,
    );
  });
}

beforeEach(() => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  api.create.mockReset().mockResolvedValue(row("draft"));
  api.update.mockReset().mockResolvedValue(row("draft"));
  api.setStatus.mockReset().mockResolvedValue(row("published"));
  api.navigate.mockReset();
  api.sources
    .mockReset()
    .mockResolvedValue([
      { botId: "bot-1", name: "晨间简报", spaceName: "Ops", skills: 1, routines: 1 },
    ]);
  api.fromBot.mockReset().mockResolvedValue({
    name: "晨间简报",
    description: "",
    instructions: "Summarise the day.",
    skills: [{ name: "Calendar", description: "Reads the day.", body: "List meetings." }],
    routines: [{ name: "Daily", prompt: "Use @Calendar", crons: ["0 8 * * 1-5"] }],
  });
  container = document.createElement("div");
  document.body.append(container);
  root = createRoot(container);
});

afterEach(async () => {
  await act(async () => root.unmount());
  container.remove();
  vi.unstubAllGlobals();
});

const scope = () => document.body;

function control(label: string) {
  const found = [...scope().querySelectorAll("label")].find((node) =>
    node.textContent?.trim().startsWith(label),
  );
  const target = found && scope().querySelector<HTMLInputElement>(`#${CSS.escape(found.htmlFor)}`);
  if (!target) throw new Error(`Missing field ${label}`);
  return target;
}

async function fill(label: string, value: string) {
  const target = control(label);
  const proto =
    target instanceof HTMLTextAreaElement
      ? HTMLTextAreaElement.prototype
      : HTMLInputElement.prototype;
  await act(async () => {
    Object.getOwnPropertyDescriptor(proto, "value")?.set?.call(target, value);
    target.dispatchEvent(new Event("input", { bubbles: true }));
  });
}

function button(name: string) {
  const found = [...scope().querySelectorAll("button")].find((node) =>
    node.textContent?.trim().startsWith(name),
  );
  if (!found) throw new Error(`Missing button ${name}`);
  return found;
}

async function click(node: HTMLElement) {
  await act(async () => {
    node.dispatchEvent(new MouseEvent("click", { bubbles: true }));
  });
}

async function writeListing() {
  await fill("One-line intro", "Know which meetings need prep.");
  await fill("What it does for users", "Lists the meetings.");
  await fill("Example output", "10:00 review");
}

it("asks for what is missing and stays on the form", async () => {
  await open(null);
  expect(scope().textContent).toContain("No bot chosen");
  expect(scope().textContent).toContain("Unsaved");
  await click(button("Preview listing"));
  expect(scope().querySelector('[data-testid="bot-preview"]')).toBeNull();
  expect([...scope().querySelectorAll('[role="alert"]')].map((node) => node.textContent)).toContain(
    "Required",
  );
});

it("copies a chosen bot, previews the listing and publishes it", async () => {
  await open(null);
  await click(button("Choose a bot"));
  await vi.waitFor(() => expect(scope().textContent).toContain("Ops"));
  await click(scope().querySelector<HTMLElement>("li button")!);
  await vi.waitFor(() => expect(api.fromBot).toHaveBeenCalledWith({ botId: "bot-1" }));
  await vi.waitFor(() => expect(control("Display name").value).toBe("晨间简报"));
  expect(scope().textContent).toContain("1 skill");
  expect(scope().textContent).toContain("1 routine");

  await writeListing();
  await click(button("Preview listing"));
  expect(scope().querySelector('[data-testid="bot-preview"]')?.textContent).toBe(
    "晨间简报: Know which meetings need prep.",
  );

  await click(button("Publish to market"));
  expect(api.create).toHaveBeenCalledWith({
    listing: expect.objectContaining({
      version: 1,
      name: "晨间简报",
      tagline: "Know which meetings need prep.",
      outcomes: ["Lists the meetings."],
      instructions: "Summarise the day.",
      skills: [{ name: "Calendar", description: "Reads the day.", body: "List meetings." }],
    }),
  });
  await vi.waitFor(() =>
    expect(api.setStatus).toHaveBeenCalledWith({
      slug: "morning-briefing",
      status: "published",
    }),
  );
  await vi.waitFor(() => expect(api.navigate).toHaveBeenCalledWith("/admin/bots"));
});

it("leaves out a skill that is unticked", async () => {
  await open(null);
  await click(button("Choose a bot"));
  await vi.waitFor(() => expect(scope().textContent).toContain("Ops"));
  await click(scope().querySelector<HTMLElement>("li button")!);
  await vi.waitFor(() => expect(control("Display name").value).toBe("晨间简报"));
  const skill = scope().querySelector<HTMLElement>('[role="checkbox"]');
  if (!skill) throw new Error("Missing skill checkbox");
  expect(skill.getAttribute("aria-checked")).toBe("true");
  await click(skill);
  expect(skill.getAttribute("aria-checked")).toBe("false");
  await writeListing();
  await click(button("Save draft"));
  await vi.waitFor(() =>
    expect(api.create).toHaveBeenCalledWith({
      listing: expect.objectContaining({ skills: [] }),
    }),
  );
});

it("goes back to the market list from the header", async () => {
  await open(null);
  const back = scope().querySelector<HTMLElement>('[aria-label="Back to Bot market"]');
  if (!back) throw new Error("Missing back button");
  await click(back);
  expect(api.navigate).toHaveBeenCalledWith("/admin/bots");
});

it("keeps a typed name when another bot is chosen", async () => {
  await open(null);
  await fill("Display name", "My briefing");
  await click(button("Choose a bot"));
  await vi.waitFor(() => expect(scope().textContent).toContain("Ops"));
  await click(scope().querySelector<HTMLElement>("li button")!);
  await vi.waitFor(() => expect(scope().textContent).toContain("1 skill"));
  expect(control("Display name").value).toBe("My briefing");
});

it("carries a JSON edit into the form fields and a form edit back into JSON", async () => {
  await open(row("draft"));
  await click(button("JSON"));
  const document = () => {
    const found = scope().querySelector<HTMLTextAreaElement>('[aria-label="Listing JSON"]');
    if (!found) throw new Error("Missing JSON view");
    return found;
  };
  expect(JSON.parse(document().value)).toMatchObject({
    id: "morning-briefing",
    tagline: "Your weekday morning overview.",
  });

  // A paste applied in JSON fills the form fields it covers, including the base author.
  const changed = { ...listing, tagline: "From JSON.", author: { name: "Someone Else" } };
  await act(async () => {
    Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, "value")?.set?.call(
      document(),
      JSON.stringify(changed, null, 2),
    );
    document().dispatchEvent(new Event("input", { bubbles: true }));
  });
  await click(button("Apply JSON"));
  await click(button("Form"));
  await vi.waitFor(() => expect(control("One-line intro").value).toBe("From JSON."));

  // Editing a field afterwards updates the JSON document again.
  await fill("One-line intro", "Back on the form.");
  await click(button("JSON"));
  await vi.waitFor(() =>
    expect(JSON.parse(document().value)).toMatchObject({ tagline: "Back on the form." }),
  );
});

it("carries an applied paste's base fields, like the author, into the save", async () => {
  await open(row("draft"));
  await click(button("JSON"));
  const document = () => {
    const found = scope().querySelector<HTMLTextAreaElement>('[aria-label="Listing JSON"]');
    if (!found) throw new Error("Missing JSON view");
    return found;
  };
  const changed = { ...listing, tagline: "From JSON.", author: { name: "Someone Else" } };
  await act(async () => {
    Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, "value")?.set?.call(
      document(),
      JSON.stringify(changed, null, 2),
    );
    document().dispatchEvent(new Event("input", { bubbles: true }));
  });
  await click(button("Apply JSON"));
  await click(button("Form"));
  await writeListing();
  await click(button("Save draft"));
  await vi.waitFor(() => expect(api.update).toHaveBeenCalled());
  expect(api.update).toHaveBeenCalledWith({
    slug: "morning-briefing",
    listing: expect.objectContaining({
      tagline: "Know which meetings need prep.",
      author: { name: "Someone Else" },
    }),
  });
});

it("saves the applied paste when save is pressed before Apply", async () => {
  await open(row("draft"));
  await click(button("JSON"));
  const document = () => {
    const found = scope().querySelector<HTMLTextAreaElement>('[aria-label="Listing JSON"]');
    if (!found) throw new Error("Missing JSON view");
    return found;
  };
  await act(async () => {
    Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, "value")?.set?.call(
      document(),
      JSON.stringify({ ...listing, tagline: "Applied at save." }, null, 2),
    );
    document().dispatchEvent(new Event("input", { bubbles: true }));
  });
  await click(button("Save draft"));
  await vi.waitFor(() => expect(api.update).toHaveBeenCalled());
  expect(api.update).toHaveBeenCalledWith({
    slug: "morning-briefing",
    listing: expect.objectContaining({ tagline: "Applied at save." }),
  });
});

it("refuses to save when the unapplied paste is broken, and shows the JSON view", async () => {
  await open(row("draft"));
  await click(button("JSON"));
  const document = () => {
    const found = scope().querySelector<HTMLTextAreaElement>('[aria-label="Listing JSON"]');
    if (!found) throw new Error("Missing JSON view");
    return found;
  };
  await act(async () => {
    Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, "value")?.set?.call(
      document(),
      JSON.stringify({ ...listing, tagline: "" }),
    );
    document().dispatchEvent(new Event("input", { bubbles: true }));
  });
  await click(button("Save draft"));
  expect(api.update).not.toHaveBeenCalled();
  // The JSON view is shown with the field-level problem.
  await vi.waitFor(() => expect(document()).not.toBeNull());
  expect(scope().querySelector('[role="alert"]')?.textContent).toContain("tagline");
});

it("keeps an unapplied paste when switching tabs, and refuses to save one that renames the listing", async () => {
  await open(row("draft"));
  await click(button("JSON"));
  const document = () => {
    const found = scope().querySelector<HTMLTextAreaElement>('[aria-label="Listing JSON"]');
    if (!found) throw new Error("Missing JSON view");
    return found;
  };
  await act(async () => {
    Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, "value")?.set?.call(
      document(),
      JSON.stringify({ ...listing, id: "other-slug", tagline: "Pasted." }),
    );
    document().dispatchEvent(new Event("input", { bubbles: true }));
  });

  // The paste survives a trip through the form tab.
  await click(button("Form"));
  await click(button("JSON"));
  expect(JSON.parse(document().value)).toMatchObject({ id: "other-slug", tagline: "Pasted." });

  // Saving does not apply it: the id would change under an existing listing.
  await click(button("Save draft"));
  expect(api.update).not.toHaveBeenCalled();
  expect(scope().querySelector('[role="alert"]')?.textContent).toContain("id");
});

it("shows Unsaved when only a base field changed", async () => {
  await open(row("published"));
  expect(scope().textContent).not.toContain("Unsaved");
  await click(button("JSON"));
  const document = () => {
    const found = scope().querySelector<HTMLTextAreaElement>('[aria-label="Listing JSON"]');
    if (!found) throw new Error("Missing JSON view");
    return found;
  };
  await act(async () => {
    Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, "value")?.set?.call(
      document(),
      JSON.stringify({ ...listing, tags: ["morning"] }),
    );
    document().dispatchEvent(new Event("input", { bubbles: true }));
  });
  await click(button("Apply JSON"));
  expect(scope().textContent).toContain("Unsaved");
});

it("saves a new listing as a draft without publishing", async () => {
  await open(null);
  await fill("Display name", "Daily Digest");
  await writeListing();
  await fill("Instructions", "Summarise.");
  await click(button("Save draft"));
  await vi.waitFor(() => expect(api.create).toHaveBeenCalled());
  expect(api.create.mock.calls[0]?.[0].listing.id).toBe("daily-digest");
  await vi.waitFor(() => expect(api.navigate).toHaveBeenCalledWith("/admin/bots"));
  expect(api.setStatus).not.toHaveBeenCalled();
});

it("changes a published listing under its own slug, with no publish step", async () => {
  await open(row("published"));
  expect(scope().querySelector("h1")?.textContent).toBe("Edit listing");
  expect(scope().textContent).not.toContain("Unsaved");
  await fill("One-line intro", "A new promise.");
  expect(scope().textContent).toContain("Unsaved");
  await click(button("Preview listing"));
  expect(() => button("Publish to market")).toThrow();
  await click(button("Save"));
  await vi.waitFor(() =>
    expect(api.update).toHaveBeenCalledWith({
      slug: "morning-briefing",
      listing: expect.objectContaining({
        id: "morning-briefing",
        tagline: "A new promise.",
        apps: ["gmail"],
        summary: "A weekday morning overview.",
      }),
    }),
  );
  expect(api.create).not.toHaveBeenCalled();
});

it("offers a draft to be published", async () => {
  await open(row("draft"));
  await click(button("Preview listing"));
  await click(button("Publish to market"));
  await vi.waitFor(() =>
    expect(api.setStatus).toHaveBeenCalledWith({ slug: "morning-briefing", status: "published" }),
  );
});

/** Writes a listing as a paste in the JSON tab, then returns to the form tab unapplied. */
async function pasteAsJson(pasted: Record<string, unknown>) {
  await click(button("JSON"));
  const field = scope().querySelector<HTMLTextAreaElement>('[aria-label="Listing JSON"]');
  if (!field) throw new Error("Missing JSON view");
  await act(async () => {
    Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, "value")?.set?.call(
      field,
      JSON.stringify(pasted, null, 2),
    );
    field.dispatchEvent(new Event("input", { bubbles: true }));
  });
  await click(button("Form"));
}

/** The JSON tab's document, opening the tab when needed. */
async function jsonDocument() {
  if (!scope().querySelector('[aria-label="Listing JSON"]')) await click(button("JSON"));
  const field = scope().querySelector<HTMLTextAreaElement>('[aria-label="Listing JSON"]');
  if (!field) throw new Error("Missing JSON view");
  return field;
}

async function typeInto(field: HTMLTextAreaElement, text: string) {
  await act(async () => {
    Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, "value")?.set?.call(field, text);
    field.dispatchEvent(new Event("input", { bubbles: true }));
  });
}

it("saves an outcome with a line break and a spaced tagline exactly as pasted", async () => {
  await open(row("draft"));
  await pasteAsJson({
    ...listing,
    outcomes: ["First\nsecond"],
    tagline: "  Spaced tagline  ",
  });
  await click(button("Save draft"));
  await vi.waitFor(() => expect(api.update).toHaveBeenCalled());
  expect(api.update).toHaveBeenCalledWith({
    slug: "morning-briefing",
    listing: expect.objectContaining({
      outcomes: ["First\nsecond"],
      tagline: "  Spaced tagline  ",
    }),
  });
  // The document shows what was saved, line break and spaces included.
  expect(JSON.parse((await jsonDocument()).value)).toEqual(
    expect.objectContaining({ outcomes: ["First\nsecond"], tagline: "  Spaced tagline  " }),
  );
});

it("previews an unapplied paste's values, and a broken paste returns to the edit step", async () => {
  await open(row("draft"));
  await pasteAsJson({ ...listing, tagline: "Previewed from JSON." });
  await click(button("Preview listing"));
  expect(scope().querySelector('[data-testid="bot-preview"]')?.textContent).toBe(
    "Morning briefing: Previewed from JSON.",
  );

  // Back on the edit step, a broken paste returns here with its field-level problem.
  await click(button("Back to edit"));
  await pasteAsJson({ ...listing, tagline: "" });
  await click(button("Preview listing"));
  expect(scope().querySelector('[data-testid="bot-preview"]')).toBeNull();
  expect(scope().querySelector('[role="alert"]')?.textContent).toContain("tagline");
  expect(api.update).not.toHaveBeenCalled();
});

it("opens the new-listing form on a plain-HTTP server where crypto.randomUUID is missing", async () => {
  vi.stubGlobal("crypto", {
    getRandomValues: (bytes: Uint8Array) => {
      bytes.fill(7);
      return bytes;
    },
  });
  await open(null);
  expect(scope().textContent).toContain("Display name");
});

it("saves the new bot's instructions after the source bot is changed", async () => {
  api.fromBot.mockResolvedValue({
    name: "晨间简报",
    description: "Copied.",
    instructions: "Brand new instructions.",
    skills: [],
    routines: [],
  });
  await open(row("draft"));
  await click(button("Change"));
  await vi.waitFor(() => expect(scope().textContent).toContain("Ops"));
  await click(scope().querySelector<HTMLElement>("li button")!);
  await vi.waitFor(() => expect(control("Instructions").value).toBe("Brand new instructions."));
  await click(button("Save draft"));
  await vi.waitFor(() => expect(api.update).toHaveBeenCalled());
  expect(api.update).toHaveBeenCalledWith({
    slug: "morning-briefing",
    listing: expect.objectContaining({ instructions: "Brand new instructions." }),
  });
});

it("clears Unsaved and passes the original through when a field is changed back", async () => {
  await open(row("draft"));
  const original = JSON.parse((await jsonDocument()).value);
  await click(button("Form"));
  await fill("What it does for users", "Scratch edit.\nStill scratch.");
  expect(scope().textContent).toContain("Unsaved");
  await fill("What it does for users", listingFields(listing).form.outcomes);
  expect(scope().textContent).not.toContain("Unsaved");
  await click(button("Save draft"));
  await vi.waitFor(() => expect(api.update).toHaveBeenCalled());
  expect(api.update).toHaveBeenCalledWith({
    slug: "morning-briefing",
    listing: expect.objectContaining(original),
  });
});

it("rejects a paste that renames a listing a failed publish created, and accepts its own id", async () => {
  const ownListing = { ...listing, id: "daily-digest" };
  api.create.mockResolvedValue({ ...row("draft"), slug: "daily-digest", listing: ownListing });
  await open(null);
  await fill("Display name", "Daily Digest");
  await writeListing();
  await fill("Instructions", "Summarise.");
  await click(button("Save draft"));
  await vi.waitFor(() => expect(api.create).toHaveBeenCalled());
  // The first save left createdSlug set to what the create made; the failing attempt's
  // rejection is consumed by its save, so one failure then success keeps every promise kept.
  api.update
    .mockRejectedValueOnce(new Error("publish failed"))
    .mockResolvedValue({ ...row("draft"), slug: "daily-digest", listing: ownListing });
  api.setStatus.mockRejectedValue(new Error("publish failed"));

  const field = await jsonDocument();
  await typeInto(field, JSON.stringify({ ...ownListing, id: "morning-briefing" }));
  await click(button("Save draft"));
  // The paste carries a different id than the slug the first create made; it is refused.
  expect(api.create).toHaveBeenCalledTimes(1);
  expect(scope().querySelector('[role="alert"]')?.textContent).toContain("daily-digest");

  await typeInto(field, JSON.stringify({ ...ownListing, tagline: "Retry." }));
  await click(button("Save draft"));
  await vi.waitFor(() => expect(api.update).toHaveBeenCalled());
  expect(api.update).toHaveBeenCalledWith({
    slug: "daily-digest",
    listing: expect.objectContaining({ id: "daily-digest", tagline: "Retry." }),
  });
});
