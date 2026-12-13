import { existsSync, readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import {
  BUILTIN_AGENT_SKILLS,
  RAKAZO_DOCS_TOPICS,
  RAKAZO_DOCS_URLS,
} from "./builtin-skills.prompt.js";

const repoFile = (path: string) => new URL(`../../../../${path}`, import.meta.url);
const publishedSlugs = [
  ...readFileSync(repoFile("apps/www/src/docs.ts"), "utf8").matchAll(/slug: "([\w-]+)"/g),
].map((match) => match[1]);
const CHANGELOG_URL = "https://rakazo.com/changelog.md";

describe("BotONE skill", () => {
  it("lists the docs index's topics and links only the docs entry page", () => {
    const skill = BUILTIN_AGENT_SKILLS.find((s) => s.name === "BotONE")!;
    const urls = [...skill.content.matchAll(/https?:\/\/\S+/g)].map((match) =>
      match[0].replace(/\.$/, ""),
    );
    expect(urls).toEqual(["https://rakazo.com/docs"]);
    for (const topics of RAKAZO_DOCS_TOPICS) expect(skill.content, topics).toContain(topics);
  });

  it("keeps every index topic on a published docs page, so the topics stay real", () => {
    for (const url of RAKAZO_DOCS_URLS.filter((url) => url !== CHANGELOG_URL)) {
      const slug =
        url === "https://rakazo.com/docs.md"
          ? publishedSlugs[0]
          : /^https:\/\/rakazo\.com\/docs\/([\w-]+)\.md$/.exec(url)?.[1];
      expect(publishedSlugs, url).toContain(slug);
      expect(existsSync(repoFile(`docs/${slug}.md`)), url).toBe(true);
    }
  });

  it("links the release notes the site serves from the repository's changelog", () => {
    expect(RAKAZO_DOCS_URLS).toContain(CHANGELOG_URL);
    // The route must serve the repository's own changelog, not a copy of it.
    expect(readFileSync(repoFile("apps/www/src/pages/changelog.md.ts"), "utf8")).toContain(
      'getCollection("changelog")',
    );
    // The collection reads the repository's own changelog, so there is no second copy.
    expect(readFileSync(repoFile("apps/www/src/content.config.ts"), "utf8")).toContain(
      'new URL("../../../CHANGELOG.md", import.meta.url)',
    );
  });
});
describe("built-in skills", () => {
  it("lists each skill with the description the model reads every turn", () => {
    expect(BUILTIN_AGENT_SKILLS.map(({ name, description }) => ({ name, description }))).toEqual([
      {
        name: "Grill Me",
        description: "Interview me relentlessly about a plan or design until we align.",
      },
      {
        name: "BotONE",
        description: "What BotONE is and how to use it: chat apps, computers, billing, hosting",
      },
    ]);
  });

  it("opens each skill body with its instructions", () => {
    const [grillMe, botone] = BUILTIN_AGENT_SKILLS;
    expect(grillMe?.content).toContain(
      "---\n\nInterview the user relentlessly about every aspect of their plan or design until you reach a shared understanding.",
    );
    expect(botone?.content).toContain(
      "---\n\nAnswer questions about BotONE itself from this index. Answer briefly in your own words from what the index says.",
    );
    // The model context holds topics only: no per-page upstream URLs.
    expect(botone?.content).not.toContain("https://rakazo.com/docs/");
  });
});
