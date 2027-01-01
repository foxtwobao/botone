// B13 label builders ported from @rakazo/i18n (organization-policy, account/member-usage and
// integration-summary). They use the same msgids, so the shared catalog translates them; the vitest
// port test loads this file as TypeScript and compares each with the original.
import { t } from '../../i18n/i18n';
import { displayName } from '../../thread/message-text';
import type {
  AuditEventView,
  MemberUsageView,
  OrganizationIntegrationView,
  OrganizationMembersView,
  OrganizationPolicyView,
} from '../../contract/decode-organizations';
import { filterOrganizationMembers } from './organization-rules';
import type { MemberFilter, VisibleMembers } from './organization-rules';

export interface PolicyRowView {
  key: string;
  label: string;
  allowed: boolean;
}

function addPolicyRow(rows: PolicyRowView[], key: string, allowed: boolean | undefined): void {
  if (allowed === undefined) return;
  rows.push({ key: key, label: organizationPolicyLabel(key), allowed: allowed });
}

/** The switches shown, in the order the Organization screen lists them. */
export function organizationPolicyRows(policy: OrganizationPolicyView | undefined): PolicyRowView[] {
  const rows: PolicyRowView[] = [];
  if (policy === undefined) return rows;
  addPolicyRow(rows, 'allowGuests', policy.allowGuests);
  addPolicyRow(rows, 'allowPersonalMcp', policy.allowPersonalMcp);
  addPolicyRow(rows, 'allowCustomApis', policy.allowCustomApis);
  addPolicyRow(rows, 'allowPersonalPlugins', policy.allowPersonalPlugins);
  addPolicyRow(rows, 'allowPersonalModels', policy.allowPersonalModels);
  addPolicyRow(rows, 'allowNeverAsk', policy.allowNeverAsk);
  addPolicyRow(rows, 'allowPermanentApprovals', policy.allowPermanentApprovals);
  return rows;
}

function organizationPolicyLabel(key: string): string {
  if (key === 'allowGuests') return t('Allow new guests');
  if (key === 'allowPersonalMcp') return t('Allow personal MCP servers');
  if (key === 'allowCustomApis') return t('Allow custom API connections');
  if (key === 'allowPersonalPlugins') return t('Allow personal plugins');
  if (key === 'allowPersonalModels') return t('Allow personal model connections');
  if (key === 'allowNeverAsk') return t('Allow Never ask mode');
  return t('Allow permanent approvals');
}

/** How a person is named: the name unless it merely repeats the address, else the address (core accountDisplay). */
export function accountLabel(name: string, email: string, fallback: string): string {
  const address = email.trim();
  const shown = displayName(name, '');
  const comparable = shown.toLowerCase();
  const local = address.split('@')[0];
  const emailDerived = address !== ''
    && (comparable === address.toLowerCase() || comparable === local.toLowerCase());
  return (emailDerived ? '' : shown) || address || fallback;
}

export interface MemberFilterChoice {
  id: string;
  title: string;
}

export interface UsageRowView {
  userId: string;
  name: string;
  usage: MemberUsageView;
  summary: string;
}

export interface OrganizationMemberView {
  canManage: boolean;
  visible: VisibleMembers;
  filters: MemberFilterChoice[];
  selected: MemberFilterChoice | null;
  usageRows: UsageRowView[];
}

/** The same money precision and line breaks as the shared memberUsageSummary. */
function memberUsageSummary(usage: MemberUsageView, locale: string): string {
  const options: Intl.NumberFormatOptions = { style: 'currency', currency: 'USD', maximumFractionDigits: 6 };
  const money = new Intl.NumberFormat(locale || 'en', options);
  const activityValues: Record<string, string | number> = {};
  activityValues['calls'] = usage.calls;
  activityValues['tokens'] = usage.tokens.toLocaleString(locale || 'en');
  const activity = usage.missingTokens
    ? t('Calls: {calls}, known tokens: {tokens}', activityValues)
    : t('Calls: {calls}, tokens: {tokens}', activityValues);
  const costs: Record<string, string | number> = {};
  costs['measured'] = money.format(usage.measuredUsd);
  costs['estimated'] = money.format(usage.estimatedUsd);
  const parts: string[] = [activity, t('Measured: {measured}, estimated: {estimated}', costs)];
  if (usage.unpriced) {
    const unpricedValues: Record<string, string | number> = {};
    unpricedValues['unpriced'] = usage.unpriced;
    parts.push(t('Unpriced calls: {unpriced}', unpricedValues));
  }
  const creditValues: Record<string, string | number> = {};
  creditValues['spent'] = money.format(usage.settledUsd);
  creditValues['held'] = money.format(usage.reservedUsd);
  creditValues['limit'] = usage.budgetCents === null ? t('No limit') : money.format(usage.budgetCents / 100);
  parts.push(usage.reservedUsd
    ? t('Credits: {spent}, held: {held}, budget: {limit}', creditValues)
    : t('Credits: {spent}, budget: {limit}', creditValues));
  return parts.join('\n');
}

/** Who is listed under the current search and filter, the filter choices, and the usage to show. */
export function organizationMemberView(members: OrganizationMembersView | null, search: string,
  filter: MemberFilter, locale: string): OrganizationMemberView {
  const canManage = members?.canManage === true;
  const visible = filterOrganizationMembers(members, search, filter);
  const usageRows: UsageRowView[] = [];
  if (canManage) {
    for (const member of visible.members) {
      const usage = member.monthlyUsage;
      if (usage === undefined) continue;
      const row: UsageRowView = {
        userId: member.userId,
        name: accountLabel(member.name, member.email, member.email),
        usage: usage,
        summary: memberUsageSummary(usage, locale),
      };
      usageRows.push(row);
    }
  }
  const filters: MemberFilterChoice[] = [
    { id: 'all', title: t('Everyone') },
    { id: 'owner', title: t('Owner') },
    { id: 'admin', title: t('Admin') },
    { id: 'member', title: t('Member') },
  ];
  if (canManage) {
    filters.push({ id: 'guest', title: t('Guest') });
    filters.push({ id: 'invited', title: t('Invited') });
  }
  let selected: MemberFilterChoice | null = null;
  for (const choice of filters) {
    if (choice.id === filter) selected = choice;
  }
  const view: OrganizationMemberView = {
    canManage: canManage, visible: visible, filters: filters, selected: selected, usageRows: usageRows,
  };
  return view;
}

export interface IntegrationSummaryView {
  title: string;
  detail: string;
}

/** An inventory row: who connected it and how many connections are shared (i18n integrationSummary). */
export function integrationSummary(row: OrganizationIntegrationView): IntegrationSummaryView {
  const title = row.name ?? (row.kind === 'mcp' ? t('MCP servers') : t('Other apps'));
  const parts: string[] = [];
  if (row.connectedMembers) {
    const memberValues: Record<string, string | number> = {};
    memberValues['connectedMembers'] = row.connectedMembers;
    parts.push(t('{connectedMembers, plural, one {# member} other {# members}}', memberValues));
  }
  if (row.shared) {
    const sharedValues: Record<string, string | number> = {};
    sharedValues['shared'] = row.shared;
    parts.push(t('{shared, plural, one {# shared connection} other {# shared connections}}', sharedValues));
  }
  const summary: IntegrationSummaryView = { title: title, detail: parts.join(', ') };
  return summary;
}

export function inventoryUnavailable(): string {
  return t('You need an active Space in this organization to view integrations.');
}

export function inventoryNote(): string {
  return t('Counts use saved connection status and enabled MCP servers. Personal servers with unknown origins are excluded.');
}

/** The role a member row shows at its end; '' for a plain member. */
export function memberRoleLabel(role: string, guest: boolean): string {
  if (role === 'owner') return t('Owner');
  if (guest) return t('Guest');
  return role === 'admin' ? t('Admin') : '';
}

/** Who did what, to what and where, then when, one per line. */
export function auditEventDetail(event: AuditEventView, locale: string): string {
  const parts: string[] = [];
  parts.push(displayName(event.actorLabel, event.actorType));
  const target = displayName(event.targetLabel, '');
  const space = displayName(event.spaceName, '');
  if (target) parts.push(target);
  if (space) parts.push(space);
  parts.push(new Date(event.createdAt).toLocaleString(locale || 'en'));
  return parts.join('\n');
}

/** A calendar day of the filter as its row shows it (mobile formatCalendarDay). */
export function calendarDayLabel(day: string, locale: string): string {
  const options: Intl.DateTimeFormatOptions = { month: 'short', day: 'numeric', year: 'numeric' };
  return new Intl.DateTimeFormat(locale || 'en', options).format(new Date(`${day}T12:00:00`));
}
