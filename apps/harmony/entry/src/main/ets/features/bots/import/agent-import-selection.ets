import grok from './grok-core.generated';
import type { AgentSelection, ImportPlan, PlanItem } from './grok-core.generated';

export function agentImportUncheckedByDefault(plan: ImportPlan): string[] {
  return grok.agentImportUncheckedByDefault(plan);
}

export function agentImportSelection(plan: ImportPlan, unchecked: Set<string>, modelUsable: boolean,
  destinations: Record<string, string> = {}): AgentSelection {
  return grok.agentImportSelection(plan, {
    unchecked: unchecked, modelUsable: modelUsable, destinations: destinations,
  });
}

export function disabledItem(item: PlanItem): boolean {
  return item.status?.kind === 'unsupported' || item.warnings?.includes('unsupported_command') === true;
}

// The server counts the combined instructions (including role headings), not the source files.
function instructionText(item: PlanItem): string {
  const text = (item.content ?? '').replace(/\r\n?/g, '\n').replace(/^\n+/, '').trimEnd();
  const name = item.title.split('/').pop() ?? item.title;
  const first = text.split('\n', 1)[0];
  if (name.endsWith('.md') && /^#\s/.test(first) && first.replace(/^#\s+/, '').startsWith(name)) {
    return text.slice(first.length).trim();
  }
  return text;
}

function roleText(items: PlanItem[], role: string): string {
  return items.filter((item: PlanItem): boolean => item.role === role).map(instructionText)
    .filter((text: string): boolean => text.length > 0).join('\n\n');
}

export function instructionLength(plan: ImportPlan, unchecked: Set<string>): number {
  const items = plan.instructions.filter((item: PlanItem): boolean => !unchecked.has(item.id));
  if (plan.source === 'rakazo' || plan.source === 'template') {
    return items.map((item: PlanItem): string => item.content ?? '').join('').length;
  }
  const persona = roleText(items, 'persona');
  const working = roleText(items, 'working');
  if (!persona || !working) return (persona || working).length;
  return ['# Persona', persona, '# Working instructions', working].join('\n\n').length;
}
