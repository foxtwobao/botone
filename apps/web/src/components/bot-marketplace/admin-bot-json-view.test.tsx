// @vitest-environment jsdom
import { act } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { listingFields } from "./admin-bot-form";
import { AdminBotJsonView } from "./admin-bot-json-view";

const listing = {
  id: "morning-briefing",
  version: 3,
  name: "Morning briefing",
  summary: "A custom summary.",
  sample: "**Today**",
  description: "Copied from the bot.",
  instructions: "Summarise the day.",
  skills: [],
  routines: [],
  apps: ["gmail"],
  author: { name: "Someone" },
  license: "MIT",
  category: "sales",
  tagline: "Your weekday morning overview.",
  outcomes: ["A scannable briefing."],
  tags: ["morning"],
} as Parameters<typeof listingFields>[0];
const { form, base } = listingFields(listing);

let container: HTMLDivElement;
let root: ReturnType<typeof createRoot>;
let kept: typeof listing | null = listing;
let draft: string | null = null;
let applied = false;
let copiedText: string | null = null;
let issues: { field: string; message: string }[] | null = null;

function view() {
  return (
    <AdminBotJsonView
      form={form}
      base={base}
      fallbackId="bot-fallback"
      kept={kept}
      draft={draft}
      onDraftChange={(text) => {
        draft = text;
      }}
      issues={issues}
      onApply={() => {
        applied = true;
      }}
    />
  );
}

async function rerender() {
  await act(async () => {
    root.render(view());
  });
}

async function open() {
  draft = null;
  issues = null;
  applied = false;
  kept = listing;
  await rerender();
}

beforeEach(() => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  Object.defineProperty(navigator, "clipboard", {
    value: {
      writeText: async (text: string) => {
        copiedText = text;
      },
    },
    configurable: true,
  });
  container = document.createElement("div");
  document.body.append(container);
  root = createRoot(container);
  draft = null;
  applied = false;
  copiedText = null;
  issues = null;
});

afterEach(async () => {
  await act(async () => root.unmount());
  container.remove();
  vi.unstubAllGlobals();
  Reflect.deleteProperty(navigator, "clipboard");
});

const field = () => {
  const found = document.querySelector<HTMLTextAreaElement>('[aria-label="Listing JSON"]');
  if (!found) throw new Error("Missing JSON field");
  return found;
};

function button(name: string) {
  const found = [...document.querySelectorAll("button")].find((node) =>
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

async function edit(text: string) {
  const target = field();
  await act(async () => {
    Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, "value")?.set?.call(
      target,
      text,
    );
    target.dispatchEvent(new Event("input", { bubbles: true }));
  });
  // The textarea is controlled by the parent's draft state; take the change in.
  await rerender();
}

it("shows the whole form listing as JSON", async () => {
  await open();
  expect(JSON.parse(field().value)).toMatchObject({ id: "morning-briefing" });
});

it("hands Apply to the parent and reports its issues", async () => {
  await open();
  await edit(JSON.stringify({ id: "evening-briefing" }));
  expect(applied).toBe(false);
  await click(button("Apply JSON"));
  expect(applied).toBe(true);
  // The parent's refusal comes back as the issues prop, on the field and the alert.
  issues = [{ field: "id", message: "kept" }];
  await rerender();
  await vi.waitFor(() => expect(field().getAttribute("aria-invalid")).toBe("true"));
  expect(document.querySelector('[role="alert"]')?.textContent).toContain("id");
  // Editing again clears the refusal, as the parent does on every change.
  issues = null;
  draft = null;
  await rerender();
  expect(field().getAttribute("aria-invalid")).toBe("false");
  expect(document.querySelector('[role="alert"]')).toBeNull();
});

it("refuses Apply until a paste differs from the form's listing", async () => {
  await open();
  expect((button("Apply JSON") as HTMLButtonElement).disabled).toBe(true);
  await edit("{}");
  expect((button("Apply JSON") as HTMLButtonElement).disabled).toBe(false);
});

it("copies the text the field shows, not the last applied listing", async () => {
  await open();
  await edit(JSON.stringify({ id: "typed-over", name: "Typed" }));
  await click(button("Copy JSON"));
  await vi.waitFor(() => expect(copiedText).not.toBeNull());
  expect(JSON.parse(copiedText!)).toMatchObject({ id: "typed-over" });
});
