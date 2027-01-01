import { expect, it } from "vitest";
import { isDeepFeed } from "./feed-depth.js";

it("counts nested feed elements, ignoring siblings, CDATA and non-feed XML", () => {
  const roots = new Set(["feed"]);
  const nested = `${"<div>".repeat(300)}text${"</div>".repeat(300)}`;
  const atom = (body: string) =>
    `<?xml version="1.0"?><a:feed xmlns:a="http://www.w3.org/2005/Atom">${body}</a:feed>`;

  expect(isDeepFeed(atom(nested), roots)).toBe(true);
  expect(isDeepFeed(atom("<entry/>".repeat(500)), roots)).toBe(false);
  expect(isDeepFeed(atom(`<![CDATA[${nested}]]>`), roots)).toBe(false);
  expect(isDeepFeed(`<data>${nested}</data>`, roots)).toBe(false);
});
