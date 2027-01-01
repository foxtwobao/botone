import { XMLParser } from "fast-xml-parser";

// JSDOM walks the ancestors of each node it inserts. Check depth without building
// a second tree, so a long chain of nested fields cannot stall the whole process.
const MAX_FEED_DEPTH = 256;

export function isDeepFeed(xml: string, roots: ReadonlySet<string>): boolean {
  // Most documents have too few tags to reach the limit.
  let start = -1;
  for (let i = 0; i <= MAX_FEED_DEPTH; i++) {
    start = xml.indexOf("<", start + 1);
    if (start === -1) return false;
  }

  let root: string | undefined;
  let deep = false;
  const parser = new XMLParser({
    ignoreDeclaration: true,
    ignorePiTags: true,
    removeNSPrefix: true,
    processEntities: false,
    parseTagValue: false,
    preserveOrder: true,
    jPath: false,
    maxNestedTags: MAX_FEED_DEPTH,
    updateTag(name, path) {
      root ??= name;
      if (typeof path !== "string" && path.getDepth() > MAX_FEED_DEPTH) deep = true;
      return false;
    },
  });
  try {
    parser.parse(xml);
  } catch {
    // The parser stops at its nesting limit. Leave other XML errors to JSDOM.
    if (!deep) return false;
  }
  return deep && root !== undefined && roots.has(root);
}
