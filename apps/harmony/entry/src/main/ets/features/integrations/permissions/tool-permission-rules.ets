// App tool permission grouping and request construction. These are ordinary tool rules keyed by
// the provider's approvalKey; connection_tool is a different, scoped batch-approval rule kind.
import type { AppPermissionToolView } from '../../../contract/decode-integrations';
import type { ApprovalRuleView } from '../../../contract/decode-approvals';
import { appToolLabel } from '../mcp/mcp-rules';

const READ_ONLY = /(^|[_-])(get|list|search|find|read)([_-]|$)/i;
const MUTATING = /(^|[_-])(accept|add|approve|archive|assign|buy|cancel|charge|checkout|close|commit|copy|create|delete|deploy|disable|enable|execute|forward|grant|invite|link|mark|merge|modify|move|patch|pay|post|publish|purchase|put|register|reject|remove|rename|replace|reply|reset|revoke|run|schedule|send|set|share|start|stop|submit|subscribe|trigger|unassign|unlink|unsubscribe|update|upload|upsert|write)([_-]|$)/i;
const COMPOUND = /[_-](and|or|then)[_-]/i;

function requiresApproval(name: string, readOnly: boolean | undefined): boolean {
  if (readOnly === false) return true;
  if (MUTATING.test(name) || COMPOUND.test(name)) return true;
  return !READ_ONLY.test(name);
}

export interface AppToolGroup {
  key: string;
  tools: AppPermissionToolView[];
}

export function groupAppPermissionTools(tools: AppPermissionToolView[]): AppToolGroup[] {
  const reads: AppPermissionToolView[] = [];
  const other: AppPermissionToolView[] = [];
  for (const tool of tools) {
    const name = tool.approvalKey.startsWith('mcp__') ? tool.approvalKey : tool.name;
    if (requiresApproval(name, tool.readOnly)) other.push(tool);
    else reads.push(tool);
  }
  const groups: AppToolGroup[] = [];
  if (reads.length) groups.push({ key: 'reads', tools: reads });
  if (other.length) groups.push({ key: 'other', tools: other });
  return groups;
}

export interface AppToolInfo {
  key: string;
  label: string;
  description: string;
  value: string;
}

export function appToolInfo(tool: AppPermissionToolView, rules: ApprovalRuleView[], slug: string): AppToolInfo {
  const key = tool.approvalKey;
  const saved = key ? rules.find((rule: ApprovalRuleView): boolean => rule.matchKind === 'tool'
    && rule.matchValue.toLowerCase() === key.toLowerCase()) : undefined;
  return {
    key: key, label: appToolLabel(tool.name, slug),
    description: tool.description !== tool.name ? tool.description : '', value: saved?.effect ?? 'default',
  };
}

export interface AppToolPermissionRequest {
  kind: string;
  input: Record<string, Object>;
}

export function appToolPermissionRequest(key: string, permission: string, rules: ApprovalRuleView[],
  target: Record<string, Object>): AppToolPermissionRequest | null {
  const existing = rules.find((rule: ApprovalRuleView): boolean => rule.matchKind === 'tool'
    && rule.matchValue.toLowerCase() === key.toLowerCase());
  if (permission === 'default') {
    if (existing === undefined) return null;
    const input: Record<string, Object> = {};
    input['id'] = existing.id;
    input['expectedTarget'] = target;
    return { kind: 'remove', input: input };
  }
  const input: Record<string, Object> = {};
  input['effect'] = permission;
  input['matchKind'] = 'tool';
  input['matchValue'] = key;
  input['expectedTarget'] = target;
  return { kind: 'set', input: input };
}

export function appToolPermissionDisabled(mode: string, permission: string): boolean {
  return mode === 'never' && permission !== 'deny' && permission !== 'default';
}
