import { readdirSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { appContract } from "@rakazo/contracts";
import { expect, it } from "vitest";
import { createB13SmokeSteps } from "../scripts/organizations/smoke-b13.mjs";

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
