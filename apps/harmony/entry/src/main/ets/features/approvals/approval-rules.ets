// Native port of core approval-rule-settings: fixed effect groups, the built-in tool picker and
// the saved-rule merge. Match values remain structured; there is deliberately no free-form regex.
import type { ApprovalRuleView, AutoReviewView } from '../../contract/decode-approvals';
import type { ModelMenuChoice } from '../models/ui/model-controls';
import { t } from '../../i18n/i18n';
import { BUILTIN_APPROVAL_TOOLS, COMMON_APPROVAL_COMMANDS, STANDING_APPROVAL_COMMANDS,
  STANDING_APPROVAL_DISABLED_TOOLS } from '../../contract/approval-catalog.generated';

export const APPROVAL_RULE_EFFECTS: string[] = ['always_allow', 'require_approval', 'deny'];

export interface ApprovalRuleChoice {
  matchKind: string;
  matchValue: string;
  label: string;
}

export interface ApprovalRuleGroup {
  effect: string;
  rules: ApprovalRuleView[];
}

interface ConnectionToolTarget {
  connectionId: string;
  path: string;
  connectionName: string;
}

function humanizeToolName(name: string): string {
  const spaced = name.replace(/_/g, ' ').trim();
  if (!spaced) return name;
  const lower = spaced.toLowerCase();
  return lower.charAt(0).toUpperCase() + lower.slice(1);
}

function connectionToolTarget(value: string): ConnectionToolTarget | null {
  const prefix = 'connection-tool:';
  if (!value.startsWith(prefix)) return null;
  try {
    const parsed: Object = JSON.parse(value.slice(prefix.length)) as Object;
    if (typeof parsed !== 'object' || Array.isArray(parsed)) return null;
    const record = parsed as Record<string, Object>;
    if (typeof record['connectionId'] !== 'string' || typeof record['path'] !== 'string'
      || typeof record['connectionName'] !== 'string') return null;
    return {
      connectionId: record['connectionId'] as string,
      path: record['path'] as string,
      connectionName: record['connectionName'] as string,
    };
  } catch (error) {
    if (error instanceof SyntaxError) return null;
    throw new Error(String(error));
  }
}

function connectionToolActionLabel(path: string): string {
  return humanizeToolName(path.replace(/^tools(?=[.[])/, '').replace(/([a-z0-9])([A-Z])/g, '$1 $2')
    .replace(/[.[\]"'-]+/g, ' '));
}

export function approvalRuleTitle(rule: ApprovalRuleView): string {
  if (rule.matchKind === 'command') return `Shell · ${rule.matchValue}`;
  if (rule.matchKind === 'site' && rule.matchValue === '*') return 'Every site';
  if (rule.matchKind === 'connection_tool') {
    const target = connectionToolTarget(rule.matchValue);
    if (target !== null) return `${connectionToolActionLabel(target.path)} · ${target.connectionName}`;
    return 'Tool rule';
  }
  if (rule.matchKind === 'site') return rule.matchValue;
  const appPrefix = 'app-tool/';
  if (rule.matchKind === 'tool' && rule.matchValue.startsWith(appPrefix)) {
    try {
      const parsed: Object = JSON.parse(rule.matchValue.slice(appPrefix.length)) as Object;
      if (Array.isArray(parsed)) {
        const parts = parsed as Object[];
        if (typeof parts[1] === 'string' && typeof parts[2] === 'string') {
          return `${humanizeToolName(parts[1] as string)} · ${humanizeToolName(parts[2] as string)}`;
        }
      }
    } catch (error) {
      if (!(error instanceof SyntaxError)) throw new Error(String(error));
    }
    return 'App tool';
  }
  return humanizeToolName(rule.matchValue);
}

export function approvalRulePath(rule: ApprovalRuleView): string {
  return rule.matchKind === 'connection_tool' ? connectionToolTarget(rule.matchValue)?.path ?? '' : '';
}

/** Never ask still enforces blocks; a Space following the account disables the whole editor. */
export function approvalRuleApplies(mode: string | null, effect: string, awayMode?: string): boolean {
  return mode !== 'never' || effect === 'deny' || awayMode === 'ask' || awayMode === 'auto';
}

function toolAllowsStandingApproval(toolName: string): boolean {
  const name = toolName.trim().toLowerCase();
  if (STANDING_APPROVAL_DISABLED_TOOLS.includes(name)) return false;
  return !/^(?:resume|installed\.resume(?:\.\d+)?|(?:installed\.)?installed__[^.]+__resume(?:\.\d+)?|(?:mcp\.)?mcp__[^.]+__resume(?:\.\d+)?)$/.test(name);
}

export function approvalRuleEffectChoices(rule: ApprovalRuleView): string[] {
  if (rule.matchKind === 'category') return [];
  if ((rule.matchKind === 'tool' && !toolAllowsStandingApproval(rule.matchValue))
    || (rule.matchKind === 'command' && !STANDING_APPROVAL_COMMANDS.includes(rule.matchValue.trim().toLowerCase()))) {
    return APPROVAL_RULE_EFFECTS.filter((effect: string): boolean => effect !== 'always_allow');
  }
  return [...APPROVAL_RULE_EFFECTS];
}

export function approvalRuleGroups(rules: ApprovalRuleView[]): ApprovalRuleGroup[] {
  return APPROVAL_RULE_EFFECTS.map((effect: string): ApprovalRuleGroup => ({
    effect: effect,
    rules: rules.filter((rule: ApprovalRuleView): boolean => rule.effect === effect),
  }));
}

function approvalRuleTargetKey(matchKind: string, matchValue: string): string {
  if (matchKind === 'connection_tool') {
    const target = connectionToolTarget(matchValue);
    if (target !== null) return JSON.stringify([target.connectionId, target.path]);
  }
  return matchValue.toLowerCase();
}

export function withSavedApprovalRule(current: ApprovalRuleView[], saved: ApprovalRuleView): ApprovalRuleView[] {
  const target = approvalRuleTargetKey(saved.matchKind, saved.matchValue);
  return [
    ...current.filter((rule: ApprovalRuleView): boolean => rule.matchKind !== saved.matchKind
      || approvalRuleTargetKey(rule.matchKind, rule.matchValue) !== target),
    saved,
  ];
}

/** Built-ins with no rule yet, sorted by their visible name exactly as the Expo picker. */
export function approvalRuleChoices(rules: ApprovalRuleView[]): ApprovalRuleChoice[] {
  const taken = new Set<string>();
  const takenCommands = new Set<string>();
  for (const rule of rules) {
    if (rule.matchKind === 'command') takenCommands.add(rule.matchValue.toLowerCase());
    if (rule.matchKind === 'tool') taken.add(rule.matchValue.toLowerCase());
  }
  const tools = BUILTIN_APPROVAL_TOOLS.filter((name: string): boolean => !taken.has(name))
    .map((name: string): ApprovalRuleChoice => ({
      matchKind: 'tool', matchValue: name, label: humanizeToolName(name),
    }));
  const commands = COMMON_APPROVAL_COMMANDS.filter((name: string): boolean => !takenCommands.has(name))
    .map((name: string): ApprovalRuleChoice => ({
      matchKind: 'command', matchValue: name, label: name,
    }));
  return tools.concat(commands)
    .sort((a: ApprovalRuleChoice, b: ApprovalRuleChoice): number => a.label.localeCompare(b.label));
}

export function searchApprovalRuleChoices(choices: ApprovalRuleChoice[], query: string): ApprovalRuleChoice[] {
  const needle = query.trim().toLowerCase();
  if (!needle) return choices;
  return choices.filter((choice: ApprovalRuleChoice): boolean =>
    choice.label.toLowerCase().includes(needle) || choice.matchValue.toLowerCase().includes(needle));
}

export function approvalRuleSetInput(scope: string, effect: string, matchKind: string,
  matchValue: string): Record<string, Object> {
  const input: Record<string, Object> = {};
  input['scope'] = scope;
  input['effect'] = effect;
  input['matchKind'] = matchKind;
  input['matchValue'] = matchValue;
  return input;
}

export function newApprovalRuleInput(scope: string, choice: ApprovalRuleChoice): Record<string, Object> {
  return approvalRuleSetInput(scope, 'require_approval', choice.matchKind, choice.matchValue);
}

// Changing the direct-chat mode must not silently stop approvals for unattended runs.
export function nextAwayModeForModeChange(settings: AutoReviewView, mode: string): string {
  if (mode === 'ask') return 'ask';
  if (mode === 'auto') return settings.awayMode === 'ask' ? 'ask' : 'auto';
  if (settings.mode === 'ask' || (settings.mode === 'auto' && settings.awayMode === 'ask')) return 'ask';
  if (settings.mode === 'auto') return 'auto';
  return settings.checkerAvailable ? 'auto' : 'ask';
}

export function autoReviewSetInput(scope: string, mode: string, awayMode: string): Record<string, Object> {
  const input: Record<string, Object> = {};
  input['scope'] = scope;
  input['mode'] = mode;
  input['awayMode'] = awayMode;
  return input;
}

export function approvalModeLabel(mode: string): string {
  if (mode === 'never') return t('Never ask');
  if (mode === 'auto') return t('Auto');
  if (mode === 'ask') return t('Ask');
  return '';
}

/** Auto needs an approval model; it stays listed while chosen so the choice is visible. */
export function approvalModeChoices(settings: AutoReviewView | null): ModelMenuChoice[] {
  const choices: ModelMenuChoice[] = [{ key: 'never', label: t('Never ask') }];
  if (settings?.checkerAvailable || settings?.mode === 'auto') {
    choices.push({ key: 'auto', label: t('Auto') });
  }
  choices.push({ key: 'ask', label: t('Ask') });
  return choices;
}

/** What the chosen mode does, in one line; empty while the settings are unknown. */
export function approvalModeDetail(settings: AutoReviewView | null): string {
  if (settings?.mode === 'auto' && !settings.checkerAvailable) {
    return t('Add a model in Settings to use this.');
  }
  if (settings?.mode === 'auto') {
    return t('A model approves routine actions and asks you about the rest.');
  }
  if (settings?.mode === 'never' && (settings.awayMode === 'ask' || settings.awayMode === 'auto')) {
    return t('In your chats, asks only before purchases and the first use of your computer.');
  }
  if (settings?.mode === 'never') {
    return t('Asks only before purchases and the first use of your computer. Only Block rules apply.');
  }
  if (settings?.mode === 'ask') {
    return t('Asks before sending, spending or changing anything in your apps.');
  }
  return '';
}
