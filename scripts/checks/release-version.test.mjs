import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

// The fork's client release version (botone-release.json, consumed by botone-release-tag.yml via
// client-update-config.mjs) must match the desktop manifest version that merges bring in from
// upstream releases. Upstream's own release commits bump apps/desktop/package.json, so a sync
// lands the new number here while botone-release.json stays behind — the v0.21.0 tag then failed
// release validation ("Tag v0.21.0 does not match desktop version 0.18.0"). This check turns that
// drift into a named `pnpm checks` failure: bump botone-release.json in the same PR as the sync.
const desktop = JSON.parse(readFileSync("apps/desktop/package.json", "utf8")).version;
const release = JSON.parse(readFileSync("botone-release.json", "utf8")).version;

test("the client release version tracks the desktop manifest version", () => {
  assert.equal(
    release,
    desktop,
    `botone-release.json is ${release} but apps/desktop/package.json is ${desktop}; ` +
      "bump botone-release.json to the version this branch ships.",
  );
});
