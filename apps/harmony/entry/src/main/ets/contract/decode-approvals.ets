// Approval RPC decoders. Scope stays in the pinned request context; these views contain no ids
// beyond the opaque rule id needed by Remove, and pages render names rather than that id.
import { asRecord, decodeRows, readBoolean, readString } from './decode';

export interface ApprovalRuleView {
  id: string;
  effect: string;
  matchKind: string;
  matchValue: string;
  createdAt: string;
}

export interface AutoReviewView {
  mode: string;
  awayMode?: string;
  enabled: boolean;
  checkerAvailable: boolean;
  skipApprovals: boolean;
}

function validEffect(value: string): boolean {
  return value === 'always_allow' || value === 'require_approval' || value === 'deny';
}

function validMatchKind(value: string): boolean {
  return value === 'tool' || value === 'command' || value === 'connector' || value === 'category' || value === 'site'
    || value === 'connection_tool';
}

export function decodeApprovalRule(json: Object | null): ApprovalRuleView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const id = readString(record, 'id');
  const effect = readString(record, 'effect');
  const matchKind = readString(record, 'matchKind');
  const matchValue = readString(record, 'matchValue');
  const createdAt = readString(record, 'createdAt');
  if (!id || effect === null || !validEffect(effect) || matchKind === null
    || !validMatchKind(matchKind) || !matchValue || createdAt === null) return null;
  return { id: id, effect: effect, matchKind: matchKind, matchValue: matchValue, createdAt: createdAt };
}

export function decodeApprovalRules(json: Object | null): ApprovalRuleView[] | null {
  return decodeRows(json, decodeApprovalRule);
}

export function decodeAutoReview(json: Object | null): AutoReviewView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const mode = readString(record, 'mode');
  const enabled = readBoolean(record, 'enabled');
  const checkerAvailable = readBoolean(record, 'checkerAvailable');
  const skipApprovals = readBoolean(record, 'skipApprovals');
  if ((mode !== 'never' && mode !== 'auto' && mode !== 'ask') || enabled === null
    || checkerAvailable === null || skipApprovals === null) return null;
  const view: AutoReviewView = { mode: mode, enabled: enabled, checkerAvailable: checkerAvailable, skipApprovals: skipApprovals };
  if (record['awayMode'] !== undefined) {
    const awayMode = readString(record, 'awayMode');
    if (awayMode !== 'never' && awayMode !== 'auto' && awayMode !== 'ask') return null;
    view.awayMode = awayMode;
  }
  return view;
}
