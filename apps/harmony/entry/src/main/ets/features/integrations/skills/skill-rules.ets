// Skill browse/search and editor form rules shared by the native screens and contract tests.
import type { AgentSkillEntryView, AgentSkillView } from '../../../contract/decode-skills';
import type { PluginEntryView } from '../../../contract/decode-integrations';
import type { SkillDirectoryEntryView } from '../../../contract/decode-plugins';
import type { PluginOpenParams } from '../plugins/plugin-rules';
import { gitImportParams } from '../plugins/plugin-rules';
import { matchesWordPrefixes } from '../catalog/catalog-rules';

export const SKILL_DIRECTORY_DEBOUNCE_MS: number = 300;
export const NEW_SKILL_TEMPLATE: string = `---
name: my-skill
description: What this skill does and when the agent should use it.
---

Steps the agent should follow.
`;

export interface SkillDirectoryQuery {
  term: string;
  eligible: boolean;
  requested: boolean;
}

export function skillDirectoryQuery(value: string, requestedTerm: string): SkillDirectoryQuery {
  const term = value.trim();
  const eligible = term.length >= 2 && term.length <= 100;
  return { term: term, eligible: eligible, requested: eligible && requestedTerm === term };
}

export function skillPacks(entries: PluginEntryView[], query: string): PluginEntryView[] {
  const trimmed = query.trim();
  return entries.filter((entry: PluginEntryView): boolean => {
    if (entry.hasConnector || (!trimmed && !entry.featured)) return false;
    const text = [entry.name, entry.displayName, entry.description, entry.category,
      ...entry.keywords, ...entry.domains].join(' ');
    return matchesWordPrefixes(text, query);
  });
}

export function browseSkillPacks(packs: PluginEntryView[], installedSources: Set<string>,
  query: string): PluginEntryView[] {
  if (query.trim()) return packs;
  return packs.filter((entry: PluginEntryView): boolean => !installedSources.has(entry.installedSource.toLowerCase()));
}

export function sortOwnSkills(skills: AgentSkillEntryView[]): AgentSkillEntryView[] {
  return skills.filter((skill: AgentSkillEntryView): boolean => skill.source !== 'plugin')
    .sort((a: AgentSkillEntryView, b: AgentSkillEntryView): number =>
      (a.source === 'builtin' ? 1 : 0) - (b.source === 'builtin' ? 1 : 0));
}

export function filterSkillDirectoryResults(results: SkillDirectoryEntryView[],
  localSources: Set<string>): SkillDirectoryEntryView[] {
  return results.filter((entry: SkillDirectoryEntryView): boolean => !localSources.has(entry.source.toLowerCase()));
}

export function directoryPluginParams(source: string, name: string): PluginOpenParams {
  const params = gitImportParams(source);
  params.name = name;
  return params;
}

export function skillCanSave(id: string, skill: AgentSkillView | null, draft: string): boolean {
  const unloaded = Boolean(id) && skill === null;
  return !unloaded && !skill?.readOnly && Boolean(draft.trim()) && draft !== (skill?.content ?? '');
}

export function skillDeleteAction(skill: AgentSkillView | null): string {
  if (skill === null || (skill.readOnly && skill.source !== 'builtin')) return '';
  return skill.source === 'builtin' ? 'remove' : 'delete';
}
