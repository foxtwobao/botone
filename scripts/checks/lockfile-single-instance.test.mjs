import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

// Guards the pnpm-workspace.yaml overrides that keep single-instance packages single. When a
// sync drops or moves a pin, a package that must have exactly one runtime instance comes back
// with peer-variant duplicates (for example two @lingui/core builds loading in one process).
// Counted from the `snapshots:` section of pnpm-lock.yaml, where pnpm lists one entry per
// installed variant, key shape `name@version(peer@ver(...))` (quoted when it contains special
// characters, `: {}` when the package has no dependencies).
//
// Lingui shares a locale and Vitest shares assertion plugins across packages.
const BASELINES = {
  "@lingui/core": 1,
  vitest: 1,
};

/** Counts snapshot entries per base package name in the `snapshots:` section of a pnpm lockfile. */
function countSnapshotInstances(lockfile) {
  const counts = new Map();
  let inSnapshots = false;
  for (const line of lockfile.split("\n")) {
    if (/^\S/.test(line)) {
      inSnapshots = line.trim() === "snapshots:";
      continue;
    }
    if (!inSnapshots) continue;
    const entry = /^ {2}['"]?([^\s]+?)['"]?:(?: \{\})?$/.exec(line);
    if (!entry) continue;
    // First @ after index 1: a scoped name's leading @ must not split it (@lingui/core@6.12.0
    // → "@lingui/core", vitest@5.1.0 → "vitest").
    const name = entry[1].slice(0, entry[1].indexOf("@", 1));
    counts.set(name, (counts.get(name) ?? 0) + 1);
  }
  assert(counts.size > 0, "No snapshot entries found; cannot check instance counts");
  return counts;
}

test("pinned packages keep their single-instance baselines", () => {
  const lockfile = readFileSync(new URL("../../pnpm-lock.yaml", import.meta.url), "utf8");
  const counts = countSnapshotInstances(lockfile);
  for (const [name, limit] of Object.entries(BASELINES)) {
    assert(
      counts.has(name),
      `${name} not found in lockfile snapshots; the parser likely missed its entries`,
    );
    const actual = counts.get(name);
    assert(
      actual <= limit,
      `${name} has ${actual} lockfile snapshot instances, baseline allows ${limit}. ` +
        "A pnpm-workspace.yaml override pin was likely dropped or no longer converges during a " +
        "sync; see the comments on BASELINES and .agents/skills/upstream-sync/SKILL.md.",
    );
  }
});
