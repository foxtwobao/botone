// B13 wire views for organizations, their members, the audit log and the organization integrations.
// Like the other decoders: a missing or mistyped field fails the whole read, so a page never
// renders a half-understood answer.
import { asRecord, readBoolean, readNumber } from './decode';

function text(record: Record<string, Object>, key: string): string {
  const value = record[key];
  return typeof value === 'string' ? value as string : '';
}

/** An array of strings, or null when it is not one. */
function strings(value: Object | undefined): string[] | null {
  if (!Array.isArray(value)) return null;
  const out: string[] = [];
  for (const item of value as Object[]) {
    if (typeof item !== 'string') return null;
    out.push(item as string);
  }
  return out;
}

/** Seven policy switches; an older server may send only some of them. */
export interface OrganizationPolicyView {
  allowGuests?: boolean;
  allowPersonalMcp?: boolean;
  allowCustomApis?: boolean;
  allowPersonalPlugins?: boolean;
  allowPersonalModels?: boolean;
  allowNeverAsk?: boolean;
  allowPermanentApprovals?: boolean;
}

function decodePolicy(value: Object): OrganizationPolicyView | null {
  const row = asRecord(value);
  if (row === null) return null;
  const allowGuests = optionalFlag(row, 'allowGuests');
  const allowPersonalMcp = optionalFlag(row, 'allowPersonalMcp');
  const allowCustomApis = optionalFlag(row, 'allowCustomApis');
  const allowPersonalPlugins = optionalFlag(row, 'allowPersonalPlugins');
  const allowPersonalModels = optionalFlag(row, 'allowPersonalModels');
  const allowNeverAsk = optionalFlag(row, 'allowNeverAsk');
  const allowPermanentApprovals = optionalFlag(row, 'allowPermanentApprovals');
  if (allowGuests === null || allowPersonalMcp === null || allowCustomApis === null
    || allowPersonalPlugins === null || allowPersonalModels === null || allowNeverAsk === null
    || allowPermanentApprovals === null) {
    return null;
  }
  const policy: OrganizationPolicyView = {};
  if (allowGuests !== undefined) policy.allowGuests = allowGuests;
  if (allowPersonalMcp !== undefined) policy.allowPersonalMcp = allowPersonalMcp;
  if (allowCustomApis !== undefined) policy.allowCustomApis = allowCustomApis;
  if (allowPersonalPlugins !== undefined) policy.allowPersonalPlugins = allowPersonalPlugins;
  if (allowPersonalModels !== undefined) policy.allowPersonalModels = allowPersonalModels;
  if (allowNeverAsk !== undefined) policy.allowNeverAsk = allowNeverAsk;
  if (allowPermanentApprovals !== undefined) policy.allowPermanentApprovals = allowPermanentApprovals;
  return policy;
}

/** An absent switch (undefined), its value, or null when the field is not a boolean. */
function optionalFlag(row: Record<string, Object>, key: string): boolean | null | undefined {
  const field = row[key];
  if (field === undefined) return undefined;
  return typeof field === 'boolean' ? field as boolean : null;
}

export interface OrganizationView {
  id: string;
  name: string;
  /** Where the user lands in it: its default Space if they belong to it, else their own. */
  defaultSpaceId: string;
  spaceIds: string[];
  /** Spaces in it the user cannot open now. */
  pausedSpaceIds: string[];
  /** Whether the user owns it, so can rename or delete it. */
  canManage: boolean;
  /** owner | admin | member */
  role: string;
  /** Everyone in it but guests, the user included. */
  memberCount: number;
  policy?: OrganizationPolicyView;
  hasUnread?: boolean;
}

export interface OrganizationListView {
  activeOrganizationId: string;
  organizations: OrganizationView[];
}

export function decodeOrganizationList(value: Object | undefined): OrganizationListView | null {
  const root = asRecord(value);
  const raw = root?.['organizations'];
  if (root === null || !text(root, 'activeOrganizationId') || !Array.isArray(raw)) return null;
  const organizations: OrganizationView[] = [];
  for (const item of raw as Object[]) {
    const row = asRecord(item);
    const spaceIds = strings(row?.['spaceIds']);
    const count = row === null ? null : readNumber(row, 'memberCount');
    const paused = row === null || row['pausedSpaceIds'] === undefined ? [] : strings(row['pausedSpaceIds']);
    if (row === null || spaceIds === null || paused === null || count === null || !Number.isInteger(count) || count < 1
      || typeof row['canManage'] !== 'boolean' || optionalFlag(row, 'hasUnread') === null
      || !text(row, 'id') || !text(row, 'name') || !text(row, 'defaultSpaceId') || !['owner', 'admin', 'member'].includes(text(row, 'role'))) {
      return null;
    }
    const organization: OrganizationView = {
      id: text(row, 'id'),
      name: text(row, 'name'),
      defaultSpaceId: text(row, 'defaultSpaceId'),
      spaceIds: spaceIds,
      pausedSpaceIds: paused,
      canManage: row['canManage'] as boolean,
      role: text(row, 'role'),
      memberCount: count,
    };
    if (row['policy'] !== undefined) {
      const policy = decodePolicy(row['policy']);
      if (policy === null) return null;
      organization.policy = policy;
    }
    if (row['hasUnread'] === true) organization.hasUnread = true;
    organizations.push(organization);
  }
  const list: OrganizationListView = {
    activeOrganizationId: text(root, 'activeOrganizationId'),
    organizations: organizations,
  };
  return list;
}

/** What organizations/create answers: the new organization and the Space it opens on. */
export interface CreatedOrganizationView {
  id: string;
  name: string;
  defaultSpaceId: string;
}

export function decodeCreatedOrganization(value: Object | undefined): CreatedOrganizationView | null {
  const row = asRecord(value);
  if (row === null || !text(row, 'id') || !text(row, 'name') || !text(row, 'defaultSpaceId')) return null;
  const created: CreatedOrganizationView = {
    id: text(row, 'id'), name: text(row, 'name'), defaultSpaceId: text(row, 'defaultSpaceId'),
  };
  return created;
}

/** The Space organizations/remove chose to open instead; '' when the answer is not a removal. */
export function decodeRemovedOrganization(value: Object | undefined): string {
  const row = asRecord(value);
  return row !== null && row['ok'] === true ? text(row, 'activeSpaceId') : '';
}

/** An invitation whose email could not be sent: its link is shared by hand. */
export interface ManualInviteView {
  email: string;
  url: string;
}

/** What organizations/invitations/createMany answers. */
export interface InviteResultView {
  /** The addresses that were refused. */
  failed: string[];
  manual: ManualInviteView[];
}

export function decodeInviteResult(value: Object | undefined): InviteResultView | null {
  const row = asRecord(value);
  const rawManual = row?.['manual'];
  if (row === null || !Array.isArray(rawManual)) return null;
  const failed = strings(row['failed']);
  if (failed === null) return null;
  const manual: ManualInviteView[] = [];
  for (const item of rawManual as Object[]) {
    const entry = asRecord(item);
    if (entry === null || typeof entry['email'] !== 'string' || !text(entry, 'url')) return null;
    const invite: ManualInviteView = { email: text(entry, 'email'), url: text(entry, 'url') };
    manual.push(invite);
  }
  const result: InviteResultView = { failed: failed, manual: manual };
  return result;
}

/** One member's month so far. budgetCents null means no limit. */
export interface MemberUsageView {
  editable: boolean;
  calls: number;
  tokens: number;
  /** Calls whose token count the server does not know. */
  missingTokens: number;
  measuredUsd: number;
  estimatedUsd: number;
  unpriced: number;
  settledUsd: number;
  reservedUsd: number;
  budgetCents: number | null;
}

export interface OrganizationMemberView {
  userId: string;
  name: string;
  email: string;
  /** owner | admin | member */
  role: string;
  /** Only managers see guests, who belong to individual Spaces. */
  guest: boolean;
  /** Whether the viewer may remove them: never the owner or themselves. */
  manageable: boolean;
  /** Whether the viewer may make them an admin or a member. */
  roleChangeable: boolean;
  monthlyUsage?: MemberUsageView;
}

export interface OrganizationInvitationView {
  id: string;
  email: string;
  /** The link to accept it, for sharing by hand when no email arrives. */
  url: string;
}

export interface OrganizationMembersView {
  members: OrganizationMemberView[];
  /** Pending invitations; empty for someone who cannot manage members. */
  invitations: OrganizationInvitationView[];
  /** True for the owner and admins: they invite, change roles and remove people. */
  canManage: boolean;
  /** Email domains new members must be on; empty lets anyone in. */
  allowedDomains: string[];
}

function decodeUsage(value: Object): MemberUsageView | null {
  const row = asRecord(value);
  if (row === null) return null;
  const editable = readBoolean(row, 'editable');
  const budget = row['budgetCents'];
  if (editable === null || (budget !== null && (typeof budget !== 'number' || !Number.isInteger(budget)
    || budget < 0 || budget > 2147483647))) return null;
  const calls = readNumber(row, 'calls');
  const tokens = readNumber(row, 'tokens');
  const missingTokens = readNumber(row, 'missingTokens');
  const measuredUsd = readNumber(row, 'measuredUsd');
  const estimatedUsd = readNumber(row, 'estimatedUsd');
  const unpriced = readNumber(row, 'unpriced');
  const settledUsd = readNumber(row, 'settledUsd');
  const reservedUsd = readNumber(row, 'reservedUsd');
  if (calls === null || tokens === null || missingTokens === null || measuredUsd === null
    || estimatedUsd === null || unpriced === null || settledUsd === null || reservedUsd === null) return null;
  const usage: MemberUsageView = {
    editable: editable, calls: calls, tokens: tokens, missingTokens: missingTokens,
    measuredUsd: measuredUsd, estimatedUsd: estimatedUsd, unpriced: unpriced,
    settledUsd: settledUsd, reservedUsd: reservedUsd, budgetCents: budget as number | null,
  };
  return usage;
}

export function decodeOrganizationMembers(value: Object | undefined): OrganizationMembersView | null {
  const root = asRecord(value);
  const rawMembers = root?.['members'];
  const rawInvitations = root?.['invitations'];
  const domains = strings(root?.['allowedDomains']);
  if (root === null || typeof root['canManage'] !== 'boolean' || !Array.isArray(rawMembers)
    || !Array.isArray(rawInvitations) || domains === null) {
    return null;
  }
  const members: OrganizationMemberView[] = [];
  for (const item of rawMembers as Object[]) {
    const row = asRecord(item);
    if (row === null || typeof row['manageable'] !== 'boolean'
      || typeof row['roleChangeable'] !== 'boolean' || optionalFlag(row, 'guest') === null
      || !text(row, 'userId') || typeof row['email'] !== 'string'
      || !['owner', 'admin', 'member'].includes(text(row, 'role'))) {
      return null;
    }
    const member: OrganizationMemberView = {
      userId: text(row, 'userId'),
      name: text(row, 'name'),
      email: text(row, 'email'),
      role: text(row, 'role'),
      guest: row['guest'] === true,
      manageable: row['manageable'] as boolean,
      roleChangeable: row['roleChangeable'] as boolean,
    };
    if (row['monthlyUsage'] !== undefined) {
      const usage = decodeUsage(row['monthlyUsage']);
      if (usage === null) return null;
      member.monthlyUsage = usage;
    }
    members.push(member);
  }
  const invitations: OrganizationInvitationView[] = [];
  for (const item of rawInvitations as Object[]) {
    const row = asRecord(item);
    if (row === null || !text(row, 'id') || !text(row, 'email') || !text(row, 'url')) return null;
    const invitation: OrganizationInvitationView = {
      id: text(row, 'id'), email: text(row, 'email'), url: text(row, 'url'),
    };
    invitations.push(invitation);
  }
  const result: OrganizationMembersView = {
    members: members,
    invitations: invitations,
    canManage: root['canManage'] as boolean,
    allowedDomains: domains,
  };
  return result;
}

/** One audit event as the list shows it; a name the server sent null for reads as ''. */
export interface AuditEventView {
  id: string;
  createdAt: string;
  /** user | bot | system */
  actorType: string;
  actorLabel: string;
  /** A stable dotted name such as `tool.call`. */
  action: string;
  targetLabel: string;
  spaceName: string;
  /** success | failure | denied */
  outcome: string;
}

export interface AuditEventPageView {
  events: AuditEventView[];
  /** The id of the last event on this page, to ask for the next one; '' on the last page. */
  nextCursor: string;
}

export function decodeAuditEvents(value: Object | undefined): AuditEventPageView | null {
  const root = asRecord(value);
  const raw = root?.['events'];
  const cursor = root?.['nextCursor'];
  if (root === null || !Array.isArray(raw) || cursor !== null && typeof cursor !== 'string') return null;
  const events: AuditEventView[] = [];
  for (const item of raw as Object[]) {
    const row = asRecord(item);
    if (row === null || !text(row, 'id') || !text(row, 'createdAt')
      || !['user', 'bot', 'system'].includes(text(row, 'actorType'))
      || !text(row, 'action') || !['success', 'denied', 'failure'].includes(text(row, 'outcome'))
      || !Number.isFinite(Date.parse(text(row, 'createdAt')))) {
      return null;
    }
    const event: AuditEventView = {
      id: text(row, 'id'),
      createdAt: text(row, 'createdAt'),
      actorType: text(row, 'actorType'),
      actorLabel: text(row, 'actorLabel'),
      action: text(row, 'action'),
      targetLabel: text(row, 'targetLabel'),
      spaceName: text(row, 'spaceName'),
      outcome: text(row, 'outcome'),
    };
    events.push(event);
  }
  const page: AuditEventPageView = { events: events, nextCursor: cursor === null ? '' : cursor as string };
  return page;
}

/** One row of the organization's connection inventory. */
export interface OrganizationIntegrationView {
  /** app | mcp */
  kind: string;
  name: string | null;
  connectedMembers: number;
  shared: number;
}

export function decodeOrganizationIntegrations(value: Object | undefined): OrganizationIntegrationView[] | null {
  if (!Array.isArray(value)) return null;
  const rows: OrganizationIntegrationView[] = [];
  for (const item of value as Object[]) {
    const row = asRecord(item);
    const connected = row === null ? null : readNumber(row, 'connectedMembers');
    const shared = row === null ? null : readNumber(row, 'shared');
    const kind = row === null ? '' : text(row, 'kind');
    if (row === null || connected === null || shared === null || (kind !== 'app' && kind !== 'mcp')) {
      return null;
    }
    const rawName = row['name'];
    if ((rawName !== null && typeof rawName !== 'string') || connected < 0 || shared < 0
      || !Number.isInteger(connected) || !Number.isInteger(shared)) return null;
    const integration: OrganizationIntegrationView = {
      kind: kind, name: typeof rawName === 'string' ? rawName as string : null,
      connectedMembers: connected, shared: shared,
    };
    rows.push(integration);
  }
  return rows;
}
