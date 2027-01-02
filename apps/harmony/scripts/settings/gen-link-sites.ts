// Codegen: the public suffix rules a HAP needs to name a link's site. Web and mobile read the
// site from core's hostSite, which runs tldts; the device has neither, so this writes the rules
// from the same trie tldts ships. A rule of one label decides nothing against the list's default
// rule (* makes the right-most label the suffix), so only rules of two labels or more, wildcard
// rules and exception rules are kept. Output: rawfile/link-sites.json.
import { writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
// tldts is a dependency of core, resolved from where core resolves it (apps/web/server/tldts-trie.test.ts).
const require = createRequire(path.resolve(here, "../../../../packages/core/package.json"));
const tldtsRoot = path.dirname(require.resolve("tldts/package.json"));
const trie = (await import(
  pathToFileURL(path.join(tldtsRoot, "dist/es6/src/data/trie.js")).href
)) as {
  edgeChild: Uint32Array;
  edgeLength: Uint16Array;
  edgeStart: Uint32Array;
  exceptionsRoot: number;
  labelText: string;
  nodeFlags: Uint8Array;
  rulesRoot: number;
};

// Each edge's label is a slice of one shared text, edges in node order.
const edgeOffset = new Uint32Array(trie.edgeLength.length);
let cursor = 0;
const nodes = trie.nodeFlags.length;
for (let node = 0; node < nodes; node += 1) {
  for (let edge = trie.edgeStart[node]; edge < trie.edgeStart[node + 1]; edge += 1) {
    edgeOffset[edge] = cursor;
    cursor += trie.edgeLength[edge];
  }
}

/** Every rule stored under `root`, in domain order (left-most label first). */
function rulesUnder(root: number): string[] {
  const rules: string[] = [];
  const visit = (node: number, suffix: string): void => {
    // A node carrying the ICANN or PRIVATE bit ends a rule.
    if ((trie.nodeFlags[node] & 3) !== 0) rules.push(suffix);
    for (let edge = trie.edgeStart[node]; edge < trie.edgeStart[node + 1]; edge += 1) {
      const label = trie.labelText.slice(
        edgeOffset[edge],
        edgeOffset[edge] + trie.edgeLength[edge],
      );
      visit(trie.edgeChild[edge], suffix ? `${label}.${suffix}` : label);
    }
  };
  visit(root, "");
  return rules;
}

const exceptions = rulesUnder(trie.exceptionsRoot).sort();
const rules = rulesUnder(trie.rulesRoot)
  .filter((rule) => rule.includes("."))
  .sort();
if (!exceptions.length || rules.length < 1000) {
  throw new Error(`gen-link-sites: unexpected suffix list (${rules.length} rules)`);
}
const out = path.resolve(here, "../../entry/src/main/resources/rawfile/link-sites.json");
writeFileSync(out, `${JSON.stringify({ exceptions, rules }, null, 2)}\n`);
console.log(`gen-link-sites: ${rules.length} rules, ${exceptions.length} exceptions`);
