// @vitest-environment jsdom
import { MarketplaceBotSchema } from "@rakazo/contracts";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { listingFields } from "./admin-bot-form";
import { AdminBotJsonView } from "./admin-bot-json-view";

const listing = MarketplaceBotSchema.parse({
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
});

let container: HTMLDivElement;
let root: ReturnType<typeof createRoot>;
let imported: { form: unknown; base: unknown } | null = null;
let copiedText: string | null = null;

async function open(props: { name?: string } = {}) {
  const { form, base } = listingFields(listing);
  await act(async () => {
    root.render(
      <AdminBotJsonView
        form={props.name ? { ...form, name: props.name } : form}
        base={base}
        fallbackId="bot-fallback"
        onImport={(next) => {
          imported = next;
        }}
      />,
    );
  });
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
  imported = null;
  copiedText = null;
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
}

it("shows the whole form listing as JSON, and copying exports it", async () => {
  await open({ name: "Renamed" });
  expect(JSON.parse(field().value)).toMatchObject({ id: "morning-briefing", name: "Renamed" });
  await click(button("Copy JSON"));
  await vi.waitFor(() => expect(copiedText).not.toBeNull());
  expect(JSON.parse(copiedText!)).toMatchObject({ id: "morning-briefing", name: "Renamed" });
});

it("applies a pasted listing to the form", async () => {
  await open();
  const changed = { ...listing, name: "Pasted bot", tagline: "From JSON." };
  await edit(JSON.stringify(changed, null, 2));
  await click(button("Apply JSON"));
  await vi.waitFor(() => expect(imported).not.toBeNull());
  expect(imported!.form).toMatchObject(listingFields(changed).form);
  expect(imported!.base).toEqual(listingFields(changed).base);
  // The document shows the form again once the paste has been taken in.
  await vi.waitFor(() => expect(field().value).not.toContain("From JSON."));
});

it("reports a broken paste by field and changes nothing", async () => {
  await open();
  await edit(JSON.stringify({ ...listing, tagline: "" }));
  await click(button("Apply JSON"));
  await vi.waitFor(() => expect(document.querySelector('[role="alert"]')).not.toBeNull());
  expect(document.querySelector('[role="alert"]')?.textContent).toContain("tagline");
  expect(imported).toBeNull();
  expect(copiedText).toBeNull();
});
