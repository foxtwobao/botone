import { expandSkillReferencesInPrompt } from "@rakazo/core";
import { describe, expect, it } from "vitest";
import { BUILTIN_AGENT_SKILLS, RAKAZO_DOCS_TOPICS } from "./builtin-skills.prompt.js";
import { builtinAgentSkillRecords, mapLegacyBuiltinSkillMentions } from "./skill-tools.js";

describe("BotONE skill", () => {
  it("lists the docs index's topics and links only the docs entry page", () => {
    const skill = BUILTIN_AGENT_SKILLS.find((s) => s.name === "BotONE")!;
    const urls = [...skill.content.matchAll(/https?:\/\/\S+/g)].map((match) =>
      match[0].replace(/\.$/, ""),
    );
    expect(urls).toEqual(["https://rakazo.com/docs"]);
    for (const topics of RAKAZO_DOCS_TOPICS) expect(skill.content, topics).toContain(topics);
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
    // The model context holds topics only: no per-page upstream URLs or fetch instructions.
    expect(botone?.content).not.toContain("https://rakazo.com/docs/");
    expect(botone?.content).not.toContain("web_fetch");
    expect(botone?.content).toContain("currentRun");
    expect(botone?.content).toContain("find_tool");
  });
});

describe("mapLegacyBuiltinSkillMentions", () => {
  const botone = builtinAgentSkillRecords().find((skill) => skill.name === "BotONE")!;

  it("expands a saved prompt's @Rakazo mention as the renamed built-in skill", () => {
    const prompt = "Check what @Rakazo says about routines, then report.";
    const expanded = expandSkillReferencesInPrompt(mapLegacyBuiltinSkillMentions(prompt, []), [
      botone,
    ]);
    expect(expanded).toContain(`Use skill: BotONE`);
    expect(expanded).toContain(botone.content.trim());
    expect(expanded).not.toMatch(/@Rakazo/i);
  });

  it("leaves a stored skill named Rakazo alone", () => {
    const stored = { name: "Rakazo", content: "My own notes about Rakazo." };
    const prompt = "Run @Rakazo for me.";
    expect(mapLegacyBuiltinSkillMentions(prompt, [stored])).toBe(prompt);
  });

  it("leaves a stored skill named BotONE alone instead of pointing @Rakazo at it", () => {
    const stored = { name: "BotONE", content: "Someone else's BotONE skill." };
    const prompt = "Run @Rakazo for me.";
    expect(mapLegacyBuiltinSkillMentions(prompt, [stored])).toBe(prompt);
  });
});
