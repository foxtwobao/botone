// B13 pure ports: core account/organizations.ts and audit-filter.ts, contracts parseCreditBudget,
// and the request bodies the organization pages send. No device and no network, so the vitest
// port test loads this file as TypeScript and replays each function against the original.
import type {
  OrganizationInvitationView,
  OrganizationListView,
  OrganizationMemberView,
  OrganizationMembersView,
  OrganizationView,
} from '../../contract/decode-organizations';

/** Everyone in the organization; its owner and admins also invite, change roles and remove. */
export type MemberFilter = string;

/** The filter controls as the person filled them in; a calendar day is local, YYYY-MM-DD. */
export interface AuditFilterDraft {
  actorLabel?: string;
  action?: string;
  /** success | failure | denied */
  outcome?: string;
  from?: string;
  through?: string;
}

/** The filter audit/events and the export take: day bounds become instants just before UTC midnight. */
export interface AuditFilterView {
  actorLabel?: string;
  action?: string;
  outcome?: string;
  from?: string;
  to?: string;
}

export function hasMultipleOrganizations(list: OrganizationListView | null): boolean {
  return (list?.organizations.length ?? 0) > 1;
}

/** Its default Space must be one the user can open right now. */
export function organizationInventoryAvailable(organization: OrganizationView): boolean {
  return organization.spaceIds.includes(organization.defaultSpaceId)
    && !organization.pausedSpaceIds.includes(organization.defaultSpaceId);
}

/** The Space last used in the organization on this device, else its default. */
export function organizationLandingSpaceId(organization: OrganizationView, savedSpaceId: string): string {
  return savedSpaceId && organization.spaceIds.includes(savedSpaceId)
    && !organization.pausedSpaceIds.includes(savedSpaceId)
    ? savedSpaceId
    : organization.defaultSpaceId;
}

export function organizationOfSpace(organizations: OrganizationView[], spaceId: string): OrganizationView | null {
  if (!spaceId) return null;
  for (const organization of organizations) {
    if (organization.spaceIds.includes(spaceId)) return organization;
  }
  return null;
}

/** The selected Space takes priority over the server's last active organization. */
export function activeOrganizationForSpace(list: OrganizationListView | null, spaceId: string): OrganizationView | null {
  if (list === null) return null;
  const selected = organizationOfSpace(list.organizations, spaceId);
  if (selected !== null) return selected;
  for (const organization of list.organizations) {
    if (organization.id === list.activeOrganizationId) return organization;
  }
  return null;
}

/**
 * Its owner can delete it while nobody else belongs to it and they still own another
 * organization to land in.
 */
export function canDeleteOrganization(organizations: OrganizationView[], organization: OrganizationView): boolean {
  if (!(organization.canManage && organization.memberCount === 1)) return false;
  return organizations.filter((entry: OrganizationView): boolean => entry.canManage).length > 1;
}

/** The owner and admins invite people, change their roles and remove them. */
export function canManageOrganizationMembers(organization: OrganizationView): boolean {
  return organization.role !== 'member';
}

/** The addresses typed into the invite field: lower-cased, split on spaces, commas and semicolons. */
export function invitationAddresses(text: string): string[] {
  const unique: string[] = [];
  for (const address of text.toLowerCase().split(/[\s,;]+/)) {
    if (address && !unique.includes(address)) unique.push(address);
  }
  return unique;
}

export interface VisibleMembers {
  members: OrganizationMemberView[];
  invitations: OrganizationInvitationView[];
}

export function filterOrganizationMembers(
  list: OrganizationMembersView | null,
  search: string,
  filter: MemberFilter,
): VisibleMembers {
  const term = search.trim().toLowerCase();
  const matches = (value: string): boolean => value.toLowerCase().includes(term);
  const members: OrganizationMemberView[] = [];
  for (const person of list?.members ?? []) {
    const role = person.guest ? 'guest' : person.role;
    if ((filter === 'all' || role === filter) && (matches(person.email) || matches(person.name))) {
      members.push(person);
    }
  }
  const invitations: OrganizationInvitationView[] = [];
  if (filter === 'all' || filter === 'invited') {
    for (const invitation of list?.invitations ?? []) {
      if (matches(invitation.email)) {
        invitations.push(invitation);
      }
    }
  }
  const visible: VisibleMembers = { members: members, invitations: invitations };
  return visible;
}

/** Calendar days are local and inclusive. The API ends just before the next local midnight. */
export function auditFilter(draft: AuditFilterDraft): AuditFilterView {
  const filter: AuditFilterView = {};
  const actorLabel = draft.actorLabel?.trim();
  const action = draft.action?.trim();
  if (actorLabel) filter.actorLabel = actorLabel;
  if (action) filter.action = action;
  if (draft.outcome) filter.outcome = draft.outcome;
  if (draft.from) filter.from = new Date(`${draft.from}T00:00:00`).toISOString();
  if (draft.through) {
    const end = new Date(`${draft.through}T00:00:00`);
    end.setHours(24, 0, 0, 0);
    filter.to = end.toISOString();
  }
  return filter;
}

/** The body of one audit/events page. The next page starts just after the event `cursor` names. */
export function auditEventsBody(filter: AuditFilterView, cursor: string, limit: number): Record<string, Object> {
  const body: Record<string, Object> = {};
  if (filter.actorLabel) body['actorLabel'] = filter.actorLabel;
  if (filter.action) body['action'] = filter.action;
  if (filter.outcome) body['outcome'] = filter.outcome;
  if (filter.from) body['from'] = filter.from;
  if (filter.to) body['to'] = filter.to;
  if (cursor) body['cursor'] = cursor;
  body['limit'] = limit;
  return body;
}

/** A form-encoded value, as URLSearchParams writes one: space is `+`. */
function formEncode(value: string): string {
  return encodeURIComponent(value)
    .replace(/[!'()~]/g, (mark: string): string => `%${mark.charCodeAt(0).toString(16).toUpperCase()}`)
    .replace(/%20/g, '+');
}

/** Whether anything in this filter narrows the log. */
export function auditFilterActive(filter: AuditFilterView): boolean {
  return Boolean(filter.actorLabel || filter.action || filter.outcome || filter.from || filter.to);
}

export function auditExportPath(filter: AuditFilterView): string {
  const parts: string[] = [];
  if (filter.actorLabel) parts.push(`actorLabel=${formEncode(filter.actorLabel)}`);
  if (filter.action) parts.push(`action=${formEncode(filter.action)}`);
  if (filter.outcome) parts.push(`outcome=${formEncode(filter.outcome)}`);
  if (filter.from) parts.push(`from=${formEncode(filter.from)}`);
  if (filter.to) parts.push(`to=${formEncode(filter.to)}`);
  const query = parts.join('&');
  return `/api/audit-events/export${query ? `?${query}` : ''}`;
}

/** A calendar day as the filter keeps it: the local date, YYYY-MM-DD. */
export function localDateKey(date: Date): string {
  const year = String(date.getFullYear()).padStart(4, '0');
  const month = String(date.getMonth() + 1).padStart(2, '0');
  const day = String(date.getDate()).padStart(2, '0');
  return `${year}-${month}-${day}`;
}

/** A USD amount typed into the budget field: cents, null when blank (no limit), undefined when invalid. */
export function parseCreditBudget(text: string): number | null | undefined {
  const value = text.trim().replace(',', '.');
  if (!value) return null;
  if (!/^\d+(?:\.\d{1,2})?$/.test(value)) return undefined;
  const cents = Math.round(Number(value) * 100);
  return Number.isInteger(cents) && cents >= 0 && cents <= 2147483647 ? cents : undefined;
}

/** An explicit JSON null, which ArkTS cannot store in an object map directly. */
function noBudget(): Object {
  const body = JSON.parse('{"budgetCents":null}') as Record<string, Object>;
  return body['budgetCents'];
}

export function organizationTargetBody(organizationId: string): Record<string, Object> {
  const body: Record<string, Object> = {};
  body['organizationId'] = organizationId;
  return body;
}

export function organizationNameBody(name: string): Record<string, Object> {
  const body: Record<string, Object> = {};
  body['name'] = name;
  return body;
}

export function organizationRenameBody(organizationId: string, name: string): Record<string, Object> {
  const body = organizationTargetBody(organizationId);
  body['name'] = name;
  return body;
}

export function organizationPolicyBody(organizationId: string, key: string, allowed: boolean): Record<string, Object> {
  const body = organizationTargetBody(organizationId);
  body['key'] = key;
  body['allowed'] = allowed;
  return body;
}

export function memberTargetBody(organizationId: string, userId: string): Record<string, Object> {
  const body = organizationTargetBody(organizationId);
  body['userId'] = userId;
  return body;
}

export function memberRoleBody(organizationId: string, userId: string, role: string): Record<string, Object> {
  const body = memberTargetBody(organizationId, userId);
  body['role'] = role;
  return body;
}

export function memberBudgetBody(organizationId: string, userId: string,
  budgetCents: number | null): Record<string, Object> {
  const body = memberTargetBody(organizationId, userId);
  body['budgetCents'] = budgetCents === null ? noBudget() : budgetCents;
  return body;
}

export function allowedDomainBody(organizationId: string, domain: string): Record<string, Object> {
  const body = organizationTargetBody(organizationId);
  body['domain'] = domain;
  return body;
}

export function invitationsBody(organizationId: string, emails: string[]): Record<string, Object> {
  const body = organizationTargetBody(organizationId);
  body['emails'] = emails;
  return body;
}

export function invitationCancelBody(organizationId: string, invitationId: string): Record<string, Object> {
  const body = organizationTargetBody(organizationId);
  body['invitationId'] = invitationId;
  return body;
}

export function organizationModelRemoveBody(id: string): Record<string, Object> {
  const body: Record<string, Object> = {};
  body['id'] = id;
  return body;
}

/**
 * Which change the Members screen's one save controller flies. `kind` is invite, cancel
 * (an invitation), removeMember, role, addDomain or removeDomain; `target` is the typed addresses,
 * the member or invitation id, or the domain; `role` is the role a role change sets.
 */
export function actionBody(kind: string, target: string, role: string): Record<string, Object> {
  const body: Record<string, Object> = {};
  body['kind'] = kind;
  body['target'] = target;
  body['role'] = role;
  return body;
}

/** The shared key as the person typed it; Base URL only for the OpenAI-compatible provider. */
export function organizationModelCreateBody(provider: string, modelId: string, label: string, apiKey: string,
  baseUrl: string): Record<string, Object> {
  const body: Record<string, Object> = {};
  body['provider'] = provider;
  body['modelId'] = modelId;
  body['label'] = label;
  body['apiKey'] = apiKey;
  if (baseUrl) body['baseUrl'] = baseUrl;
  return body;
}
