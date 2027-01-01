import { readdirSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { appContract } from "@rakazo/contracts/app-contract";
import { expect, it } from "vitest";
import { createB13SmokeSteps, onScreen, pressTarget } from "../scripts/organizations/smoke-b13.mjs";

function procedures(node: unknown, prefix = "", found = new Set<string>()): Set<string> {
  const record = node as Record<string, unknown>;
  if ("~orpc" in record) return found.add(prefix);
  for (const [key, child] of Object.entries(record)) {
    if (!key.startsWith("~")) procedures(child, prefix ? `${prefix}/${key}` : key, found);
  }
  return found;
}

it("finds the RPC names used by the native screens and their fixture in appContract", () => {
  const tree = procedures(appContract);
  const root = fileURLToPath(new URL("../entry/src/main/ets/", import.meta.url));
  const folder = `${root}features/organizations`;
  const sources = [
    ...readdirSync(folder).map((name) => `${folder}/${name}`),
    `${root}stores/organization-store.ets`,
    `${root}features/spaces/space-switch-controller.ets`,
    `${root}realtime/roster.ets`,
  ]
    .map((file) => readFileSync(file, "utf8"))
    .join("\n");
  const routes = new Set<string>();
  for (const hit of sources.matchAll(
    /'((?:organizations|audit|billing|models|spaces|notifications|cloudComputers)\/[A-Za-z/]+)'/g,
  )) {
    routes.add(hit[1]!);
  }
  const fixture = readFileSync(
    new URL("../scripts/organizations/fixture.mjs", import.meta.url),
    "utf8",
  );
  for (const hit of fixture.matchAll(/\["([\w/]+\/[\w/]+)",\s*\w+\]/g)) routes.add(hit[1]!);
  const picker = readFileSync(new URL("../scripts/model-fixture.mjs", import.meta.url), "utf8");
  for (const hit of picker.matchAll(/"\/rpc\/(models\/organizationConnections\/\w+)"/g))
    routes.add(hit[1]!);
  for (const route of routes) expect(tree, route).toContain(route);
  expect(routes).toContain("models/organizationConnections/available");
  expect(routes).toContain("spaces/list");
  console.log(`B13 procedures verified by walking appContract:\n${[...routes].sort().join("\n")}`);
});

it("constructs the B13 flow without starting a device or server", () => {
  expect(createB13SmokeSteps({}).runBasicOrganizationFlow).toBeTypeOf("function");
});

it("presses a menu choice in the menu, not the row behind it that repeats the word", () => {
  // The emulator's layout while the member filter menu is open, in dump order: the guest's own
  // role label comes before the menu item with the same text.
  const layout = [
    { text: "henry@other.example", type: "Text", bounds: [108, 1558, 616, 1618] },
    { text: "Guest", type: "Text", bounds: [989, 1562, 1080, 1615] },
    { text: "Guest", type: "MenuItem", bounds: [72, 1780, 600, 1924] },
  ];
  const guest = ["Guest", "访客", "訪客"];
  expect(pressTarget(layout, guest).bounds).toEqual([72, 1780, 600, 1924]);
  // With no menu open the same label is the row itself.
  expect(pressTarget(layout.slice(0, 2), guest).bounds).toEqual([989, 1562, 1080, 1615]);
  expect(pressTarget(layout, ["Owner"])).toBeUndefined();
});

it("finds a page's last lines, which reach below the scroll band other smokes keep to", () => {
  // The emulator's layout once the delete confirmation is open at the end of its page.
  expect(onScreen([60, 1946, 1260, 2052])).toBe(true);
  expect(onScreen([60, 1634, 1260, 1772])).toBe(true);
  // The title under the status bar and the system's gesture area are not page content.
  expect(onScreen([181, 181, 1260, 258])).toBe(false);
  expect(onScreen([0, 2150, 1320, 2230])).toBe(false);
});
