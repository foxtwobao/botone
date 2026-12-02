// `playwright merge-reports -c apps/web/playwright.merge.config.ts` (in
// .github/workflows/playwright.yml) exists to combine blob reports recorded on machines with
// different checkout paths. Three invariants keep it working: the merge config keeps the same
// testDir as the real config (otherwise snippets resolve to a stale directory), it stays a plain
// object (the merge job has no workspace dependencies to resolve an @playwright/test import),
// and the workflow keeps passing the config (otherwise mixed-machine runs fail again).
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const web = path.join(root, "apps/web");

const mergeConfig = readFileSync(path.join(web, "playwright.merge.config.ts"), "utf8");
const realConfig = readFileSync(path.join(web, "playwright.config.ts"), "utf8");
const workflow = readFileSync(path.join(root, ".github/workflows/playwright.yml"), "utf8");

function testDirOf(source) {
  return /testDir: "([^"]+)"/.exec(source)?.[1];
}

test("the merge config keeps the real config's testDir", () => {
  const merge = testDirOf(mergeConfig);
  assert.ok(merge, "playwright.merge.config.ts has no testDir");
  const real = testDirOf(realConfig);
  assert.ok(real, "playwright.config.ts has no testDir");
  assert.equal(merge, real);
});

test("the merge config stays a plain object", () => {
  assert.doesNotMatch(mergeConfig, /(?:from|require\(|import\() ["']@playwright\/test["']/);
  assert.doesNotMatch(mergeConfig, /^\s*import\s/m);
});

test("the workflow merge step still passes the merge config", () => {
  assert.match(workflow, /--config playwright\.merge\.config\.ts/);
});
