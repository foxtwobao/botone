// The organization surface of the offline fixture server (B13): the organizations the account
// belongs to, their members, invitations, policies and allowed domains, the audit log and its
// export, the store-billing flag deletion warns about, and the shared model keys an admin adds.
// Every request input and every response crosses the real appContract schemas, so a page that runs
// here runs against the shapes the server sends. Mounted from spike-sse-server.mjs through
// organizations/spike-routes.mjs. Every id, address and name here is a fake probe, never a real one.

import { tsImport } from "tsx/esm/api";
import { outputJson, requestInput } from "../bots/fixture-contract.mjs";
import { bearer, json, rpcError } from "../fixture-http.mjs";
import {
  forgetSharedSelection,
  nextSharedModelId,
  sharedModelConnections,
} from "../model-fixture.mjs";
import { navigation as spaceNavigation } from "../space-fixture.mjs";

const { appContract } = await tsImport("@rakazo/contracts/app-contract", import.meta.url);
const { AuditEventFilterSchema, InvitationEmailSchema } = await tsImport(
  "@rakazo/contracts",
  import.meta.url,
);
const { normalizeAllowedDomain, emailMatchesAllowedDomains, MAX_ORGANIZATION_ALLOWED_DOMAINS } =
  await tsImport("@rakazo/core", import.meta.url);

const SPACE_HOME = "space-fake";
const SPACE_SECOND = "space-second";
const ORG_HOME = "org-home";
const ORG_SECOND = "org-second";
/** A Space an organization created in this run opens on; this fixture answers spaces/list for it. */
const CREATED_SPACE_PREFIX = "space-org-";
const OWNER = "user-fake";
/** The fixture never keeps or reports a key in the clear. */
const REDACTED = "***";
const INVITE_EXPIRES = "2027-01-14T00:00:00.000Z";
/** The whole log, as the export streams it. */
const EVERY_EVENT = Number.MAX_SAFE_INTEGER;

/** A refusal the server would give, carried to the dispatcher. */
class Refused extends Error {
  constructor(status, code, message) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

function refuse(status, code, message) {
  throw new Refused(status, code, message);
}

let state = null;

function policy() {
  return {
    allowGuests: true,
    allowPersonalMcp: true,
    allowCustomApis: false,
    allowPersonalPlugins: true,
    allowPersonalModels: false,
    allowNeverAsk: false,
    allowPermanentApprovals: true,
  };
}

function usage(over = {}) {
  return {
    editable: true,
    calls: 0,
    tokens: 0,
    missingTokens: 0,
    measuredUsd: 0,
    estimatedUsd: 0,
    unpriced: 0,
    settledUsd: 0,
    reservedUsd: 0,
    budgetCents: null,
    ...over,
  };
}

/** One member as the server lists them for the owner: the owner is never removable or changed. */
function member(userId, name, email, role, over = {}) {
  const manageable = userId !== OWNER;
  return {
    userId,
    name,
    email,
    image: null,
    role,
    manageable,
    // A guest only belongs to individual Spaces, so their role is not one of the organization's.
    roleChangeable: manageable && over.guest !== true,
    ...(over.guest ? {} : { monthlyUsage: usage() }),
    ...over,
  };
}

const OWNER_UNCHANGEABLE = [
  400,
  "BAD_REQUEST",
  "The organization's owner cannot be removed or given another role",
];
const MEMBER_NOT_FOUND = [404, "NOT_FOUND", "Member not found"];

/** Who is in an organization, what is pending, and whether the viewer manages it. */
function roster(members, invitations = [], allowedDomains = []) {
  return { members, invitations, canManage: true, allowedDomains };
}

function seedRoster(organizationId) {
  if (organizationId !== ORG_HOME) {
    return roster([member(OWNER, "Ada", "ada@example.com", "owner")]);
  }
  return roster(
    [
      member(OWNER, "Ada", "ada@example.com", "owner", {
        monthlyUsage: usage({
          calls: 12,
          tokens: 48213,
          measuredUsd: 0.4213,
          estimatedUsd: 0.1802,
          unpriced: 1,
          settledUsd: 0.4,
          reservedUsd: 0.02,
          budgetCents: 2500,
        }),
      }),
      member("user-admin", "Grace", "grace@example.com", "admin", {
        monthlyUsage: usage({
          calls: 4,
          tokens: 9107,
          measuredUsd: 0.112,
          estimatedUsd: 0.03,
          settledUsd: 0.112,
        }),
      }),
      member("user-guest", "Henry", "henry@other.example", "member", { guest: true }),
    ],
    [
      {
        id: "invite-ishaan",
        email: "ishaan@example.com",
        url: "https://fixture.example/invite/ishaan",
        expiresAt: INVITE_EXPIRES,
      },
    ],
    // Addresses on silent.example may join, but the server cannot email them.
    ["example.com", "silent.example"],
  );
}

function event(over) {
  return {
    id: over.id,
    createdAt: over.createdAt,
    organizationId: over.organizationId,
    spaceId: over.spaceId ?? null,
    spaceName: over.spaceName ?? null,
    actorType: over.actorType,
    actorId: over.actorId ?? null,
    actorLabel: over.actorLabel ?? null,
    action: over.action,
    targetType: over.targetType ?? null,
    targetId: over.targetId ?? null,
    targetLabel: over.targetLabel ?? null,
    outcome: over.outcome,
    runId: null,
    threadId: null,
    ip: null,
    userAgent: null,
    metadata: {},
  };
}

/** Newest first, like the server lists them. */
function seedEvents() {
  return [
    event({
      id: "audit-3",
      createdAt: "2026-12-30T10:00:00.000Z",
      organizationId: ORG_HOME,
      spaceId: SPACE_HOME,
      spaceName: "Ada’s Space",
      actorType: "user",
      actorId: OWNER,
      actorLabel: "Ada",
      action: "organization.rename",
      targetType: "organization",
      targetId: ORG_HOME,
      targetLabel: "Fake Organization",
      outcome: "success",
    }),
    event({
      id: "audit-2",
      createdAt: "2026-12-29T08:15:00.000Z",
      organizationId: ORG_HOME,
      spaceId: SPACE_HOME,
      spaceName: "Ada’s Space",
      actorType: "bot",
      actorId: "bot-1",
      actorLabel: "Alpha",
      action: "tool.call",
      targetType: "tool",
      targetId: "web_search",
      targetLabel: "Web Search",
      outcome: "denied",
    }),
    event({
      id: "audit-1",
      createdAt: "2026-12-28T16:40:00.000Z",
      organizationId: ORG_HOME,
      actorType: "user",
      actorId: "user-admin",
      actorLabel: "grace@example.com",
      action: "credential.deleted",
      outcome: "failure",
    }),
    event({
      id: "audit-second-1",
      createdAt: "2026-12-27T09:00:00.000Z",
      organizationId: ORG_SECOND,
      spaceId: SPACE_SECOND,
      spaceName: "Second Space",
      actorType: "system",
      action: "space.created",
      outcome: "success",
    }),
  ];
}

function organization(id, name, spaceId) {
  return {
    id,
    name,
    defaultSpaceId: spaceId,
    spaceIds: [spaceId],
    canManage: true,
    role: "owner",
    policy: policy(),
  };
}

function dropModels(spaceId) {
  sharedModelConnections(spaceId).length = 0;
  forgetSharedSelection(spaceId);
}

/** A partial reset owns temporary Spaces, not the model picker's existing Spaces and selections. */
export function resetOrganizationsFixture() {
  for (const spaceId of state?.createdSpaces.keys() ?? []) dropModels(spaceId);
  state = {
    organizations: [
      organization(ORG_HOME, "Fake Organization", SPACE_HOME),
      organization(ORG_SECOND, "Second Org", SPACE_SECOND),
    ],
    rosters: new Map([
      [ORG_HOME, seedRoster(ORG_HOME)],
      [ORG_SECOND, seedRoster(ORG_SECOND)],
    ]),
    events: seedEvents(),
    // The Space each organization created in this run opens on, by Space id.
    createdSpaces: new Map(),
    activeOrganizationId: ORG_HOME,
    storeCancelRequired: false,
    failNext: null,
    creates: 0,
    exports: 0,
    invitationCreates: 0,
    writes: [],
  };
}

resetOrganizationsFixture();

function spaceOf(req) {
  return req.headers?.["x-rakazo-space-id"] || SPACE_HOME;
}

/** Everyone in it but guests, the user included. */
function memberCount(org) {
  return state.rosters.get(org.id).members.filter((person) => person.guest !== true).length;
}

function organizationView(org) {
  const view = {
    id: org.id,
    name: org.name,
    defaultSpaceId: org.defaultSpaceId,
    spaceIds: org.spaceIds,
    canManage: org.canManage,
    role: org.role,
    policy: org.policy,
    memberCount: memberCount(org),
  };
  if (org.pausedSpaceIds) view.pausedSpaceIds = org.pausedSpaceIds;
  if (org.hasUnread) view.hasUnread = true;
  return view;
}

function requireOrganization(id) {
  const org = state.organizations.find((entry) => entry.id === id);
  if (!org) refuse(404, "NOT_FOUND", "Organization not found");
  return org;
}

function requireRoster(id) {
  const found = state.rosters.get(id);
  if (!found) refuse(404, "NOT_FOUND", "Organization not found");
  return found;
}

function requireMember(rosterState, userId) {
  const found = rosterState.members.find((person) => person.userId === userId);
  if (!found) refuse(404, "NOT_FOUND", "Member not found");
  return found;
}

/** The organization a request's Space belongs to, as the server scopes its reads. */
function organizationOfSpace(spaceId) {
  return state.organizations.find((org) => org.spaceIds.includes(spaceId)) ?? null;
}

function requireAllowed(email, rosterState) {
  if (rosterState.members.some((member) => !member.guest && member.email.toLowerCase() === email)) {
    refuse(409, "ALREADY_MEMBER", "They are already a member");
  }
  if (!emailMatchesAllowedDomains(email, rosterState.allowedDomains)) {
    refuse(
      403,
      "EMAIL_DOMAIN_NOT_ALLOWED",
      "Only email addresses on this organization's allowed domains can be invited",
    );
  }
}

/** One invitation. Inviting the same address again renews it: the old link stops working. */
function invite(rosterState, email) {
  requireAllowed(email, rosterState);
  state.invitationCreates += 1;
  const invitation = {
    id: `invite-${state.invitationCreates}`,
    email,
    url: `https://fixture.example/join/invite-${state.invitationCreates}`,
    expiresAt: INVITE_EXPIRES,
  };
  rosterState.invitations = [
    ...rosterState.invitations.filter((pending) => pending.email !== email),
    invitation,
  ];
  return invitation;
}

/** Whether the server emailed the address; @silent.example gets a link to share by hand instead. */
function emailed(email) {
  return !email.toLowerCase().endsWith("@silent.example");
}

/** One page after `cursor`, with the filters the server applies (packages/db audit-events). */
function auditPage(org, input) {
  let events = state.events.filter((item) => item.organizationId === org.id);
  const label = typeof input.actorLabel === "string" ? input.actorLabel.toLowerCase() : "";
  if (label) events = events.filter((item) => (item.actorLabel ?? "").toLowerCase() === label);
  if (input.outcome) events = events.filter((item) => item.outcome === input.outcome);
  if (input.actorId) events = events.filter((item) => item.actorId === input.actorId);
  if (input.spaceId) events = events.filter((item) => item.spaceId === input.spaceId);
  if (input.action) events = events.filter((item) => item.action === input.action);
  if (input.from)
    events = events.filter((item) => new Date(item.createdAt) >= new Date(input.from));
  if (input.to) events = events.filter((item) => new Date(item.createdAt) < new Date(input.to));
  // The next page starts just after the event the cursor names; an unknown cursor matches nothing.
  const after = input.cursor ? events.findIndex((item) => item.id === input.cursor) : -1;
  if (input.cursor && after < 0) return { events: [], nextCursor: null };
  const rest = input.cursor ? events.slice(after + 1) : events;
  const limit = input.limit ?? 100;
  const page = rest.slice(0, limit);
  return { events: page, nextCursor: rest.length > limit ? page.at(-1).id : null };
}

const INTEGRATIONS = new Map([
  [
    ORG_HOME,
    [
      { kind: "app", name: "Gmail", connectedMembers: 2, shared: 1 },
      { kind: "mcp", name: null, connectedMembers: 1, shared: 0 },
    ],
  ],
]);

function listOrganizations(req) {
  return {
    activeOrganizationId: organizationOfSpace(spaceOf(req))?.id ?? state.activeOrganizationId,
    organizations: state.organizations.map(organizationView),
  };
}

function createOrganization(_req, input, signal) {
  const name = input.name.trim();
  state.creates += 1;
  const id = `org-created-${state.creates}`;
  const spaceId = `${CREATED_SPACE_PREFIX}${state.creates}`;
  state.organizations.push(organization(id, name, spaceId));
  state.rosters.set(id, seedRoster(id));
  state.createdSpaces.set(spaceId, { organizationId: id, name: `${name} Space` });
  state.activeOrganizationId = id;
  signal("organizations");
  return { id, name, defaultSpaceId: spaceId };
}

function renameOrganization(_req, input, signal) {
  const org = requireOrganization(input.organizationId);
  org.name = input.name.trim();
  signal("organizations");
  return { id: org.id, name: org.name };
}

function removeOrganization(_req, input, signal) {
  const org = requireOrganization(input.organizationId);
  if (state.organizations.length === 1) {
    refuse(400, "BAD_REQUEST", "Your only organization cannot be deleted");
  }
  if (memberCount(org) > 1) {
    refuse(400, "BAD_REQUEST", "An organization with other members cannot be deleted");
  }
  state.organizations = state.organizations.filter((entry) => entry.id !== org.id);
  state.rosters.delete(org.id);
  state.createdSpaces.delete(org.defaultSpaceId);
  dropModels(org.defaultSpaceId);
  state.events = state.events.filter((item) => item.organizationId !== org.id);
  state.activeOrganizationId = state.organizations[0].id;
  signal("organizations");
  return { ok: true, activeSpaceId: state.organizations[0].defaultSpaceId };
}

function setPolicy(_req, input, signal) {
  const org = requireOrganization(input.organizationId);
  org.policy[input.key] = input.allowed === true;
  signal("organizations");
  return { ok: true };
}

function integrations(req) {
  const spaceId = spaceOf(req);
  const org = organizationOfSpace(spaceId);
  if (!org || org.defaultSpaceId !== spaceId || org.pausedSpaceIds?.includes(spaceId)) {
    refuse(403, "FORBIDDEN", "Only owners and admins can view integrations.");
  }
  return INTEGRATIONS.get(org.id) ?? [];
}

function members(_req, input) {
  const rosterState = requireRoster(input.organizationId);
  return {
    members: rosterState.members,
    invitations: rosterState.invitations,
    canManage: rosterState.canManage,
    allowedDomains: rosterState.allowedDomains,
  };
}

function setBudget(_req, input, signal) {
  const person = requireMember(requireRoster(input.organizationId), input.userId);
  // A guest holds no organization budget, so for the server they are not a member.
  if (person.guest) refuse(...MEMBER_NOT_FOUND);
  person.monthlyUsage.budgetCents = input.budgetCents;
  signal("organizations");
  return { ok: true };
}

function setRole(_req, input, signal) {
  const person = requireMember(requireRoster(input.organizationId), input.userId);
  if (person.userId === OWNER) refuse(...OWNER_UNCHANGEABLE);
  if (person.guest) refuse(...MEMBER_NOT_FOUND);
  person.role = input.role;
  signal("organizations");
  return { ok: true };
}

function removeMember(_req, input, signal) {
  const rosterState = requireRoster(input.organizationId);
  const person = requireMember(rosterState, input.userId);
  if (person.userId === OWNER)
    refuse(403, "FORBIDDEN", "Only the organization's owner and admins can do that");
  // What they made in shared Spaces stays there.
  rosterState.members = rosterState.members.filter((entry) => entry.userId !== person.userId);
  signal("organizations");
  return { ok: true };
}

/** Limits who may join from now on. People already in, and invitations already out, stay. */
function addAllowedDomain(_req, input, signal) {
  const rosterState = requireRoster(input.organizationId);
  const domain = normalizeAllowedDomain(input.domain);
  if (!domain) refuse(400, "INVALID_ALLOWED_DOMAIN", "Enter a domain such as example.com");
  if (!rosterState.allowedDomains.includes(domain)) {
    if (rosterState.allowedDomains.length >= MAX_ORGANIZATION_ALLOWED_DOMAINS) {
      refuse(
        400,
        "INVALID_ALLOWED_DOMAIN",
        `Add at most ${MAX_ORGANIZATION_ALLOWED_DOMAINS} allowed domains`,
      );
    }
    rosterState.allowedDomains.push(domain);
    signal("organizations");
  }
  return { allowedDomains: rosterState.allowedDomains };
}

/** Removing the last domain lets anyone be invited again. */
function removeAllowedDomain(_req, input, signal) {
  const rosterState = requireRoster(input.organizationId);
  const before = rosterState.allowedDomains.length;
  const domain = normalizeAllowedDomain(input.domain) ?? input.domain.trim().toLowerCase();
  rosterState.allowedDomains = rosterState.allowedDomains.filter((entry) => entry !== domain);
  if (rosterState.allowedDomains.length !== before) signal("organizations");
  return { allowedDomains: rosterState.allowedDomains };
}

function createInvitation(_req, input, signal) {
  const rosterState = requireRoster(input.organizationId);
  const invitation = invite(rosterState, input.email.toLowerCase());
  signal("organizations");
  return { url: invitation.url, emailed: emailed(input.email) };
}

function createInvitations(_req, input, signal) {
  const rosterState = requireRoster(input.organizationId);
  const failed = [];
  const manual = [];
  const emails = [...new Set(input.emails.map((email) => email.toLowerCase()))];
  for (const email of emails) {
    try {
      // The contract's input takes any string here; the server checks each address on its own.
      if (!InvitationEmailSchema.safeParse(email).success)
        refuse(400, "INVALID_EMAIL", "Enter a valid email");
      const invitation = invite(rosterState, email);
      if (!emailed(email)) manual.push({ email, url: invitation.url });
    } catch (error) {
      if (!(error instanceof Refused) || emails.length === 1) throw error;
      failed.push(email);
    }
  }
  if (failed.length !== emails.length) signal("organizations");
  return { failed, manual };
}

function cancelInvitation(_req, input, signal) {
  const rosterState = requireRoster(input.organizationId);
  const before = rosterState.invitations.length;
  rosterState.invitations = rosterState.invitations.filter(
    (pending) => pending.id !== input.invitationId,
  );
  // Only a pending invitation of this organization's is recorded as cancelled.
  if (rosterState.invitations.length !== before) signal("organizations");
  return { ok: true };
}

function auditEvents(req, input) {
  const org = organizationOfSpace(spaceOf(req));
  if (!org) refuse(403, "FORBIDDEN", "Only members of an organization can read its activity.");
  return auditPage(org, input);
}

/** An own-key organization that never subscribed, as the server reports it. */
function billingStatus() {
  return {
    funding: "byok",
    access: true,
    canManage: true,
    trialAvailable: false,
    trialDays: 0,
    state: "none",
    price: null,
    seats: 0,
    trialEndsAt: null,
    currentPeriodEndsAt: null,
    cancelAtPeriodEnd: false,
    hasCustomer: false,
    // The app store keeps billing until the subscriber cancels there.
    ...(state.storeCancelRequired ? { storeCancelRequired: true } : {}),
  };
}

function listModelConnections(req) {
  const org = organizationOfSpace(spaceOf(req));
  if (!org) refuse(403, "FORBIDDEN", "Organization unavailable");
  return sharedModelConnections(org.defaultSpaceId);
}

function createModelConnection(req, input, signal) {
  const connection = {
    id: nextSharedModelId(),
    provider: input.provider.trim(),
    modelId: input.modelId.trim(),
    label: input.label.trim(),
  };
  listModelConnections(req).push(connection);
  signal("organizations");
  return connection;
}

function removeModelConnection(req, input, signal) {
  const connections = listModelConnections(req);
  const index = connections.findIndex((entry) => entry.id === input.id);
  if (index < 0) refuse(404, "NOT_FOUND", "Model connection not found");
  connections.splice(index, 1);
  forgetSharedSelection(spaceOf(req), input.id);
  signal("organizations");
  return { ok: true };
}

// A single key names both the route and its input/output schemas.
const procedures = new Map([
  ["organizations/list", listOrganizations],
  ["organizations/create", createOrganization],
  ["organizations/rename", renameOrganization],
  ["organizations/remove", removeOrganization],
  ["organizations/setPolicy", setPolicy],
  ["organizations/integrations", integrations],
  ["organizations/members/list", members],
  ["organizations/members/setBudget", setBudget],
  ["organizations/members/setRole", setRole],
  ["organizations/members/remove", removeMember],
  ["organizations/members/addAllowedDomain", addAllowedDomain],
  ["organizations/members/removeAllowedDomain", removeAllowedDomain],
  ["organizations/invitations/create", createInvitation],
  ["organizations/invitations/createMany", createInvitations],
  ["organizations/invitations/cancel", cancelInvitation],
  ["audit/events", auditEvents],
  ["billing/status", billingStatus],
  ["models/organizationConnections/list", listModelConnections],
  ["models/organizationConnections/create", createModelConnection],
  ["models/organizationConnections/remove", removeModelConnection],
]);

/** A copy of the request without the key, for the log every fixture keeps. */
function redacted(input) {
  if (typeof input.apiKey !== "string") return input;
  const { provider, modelId, label } = input;
  return { provider, modelId, label, apiKey: REDACTED };
}

/** The organization, audit and shared-key RPCs; true when this route answered. */
export function handleOrganizationsRpc(req, res, body, signal) {
  if (!req.url.startsWith("/rpc/")) return false;
  const route = req.url.slice(5);
  const procedure = procedures.get(route);
  if (!procedure) return false;
  const path = route.replaceAll("/", ".");
  if (bearer(req) !== "fake-token") {
    rpcError(res, 401, "UNAUTHORIZED", "Session expired");
    return true;
  }
  const input = requestInput(res, path, body);
  if (!input) return true;
  state.writes.push({ path: req.url, input: redacted(input), space: spaceOf(req) });
  try {
    if (state.failNext) {
      const failure = state.failNext;
      state.failNext = null;
      refuse(failure.status, failure.code, failure.message);
    }
    outputJson(res, path, procedure(req, input, signal));
  } catch (error) {
    if (!(error instanceof Refused)) throw error;
    rpcError(res, error.status, error.code, error.message);
  }
  return true;
}

/** GET /api/audit-events/export: the same filter as the list, as JSON Lines. */
export function handleOrganizationsHttp(req, res) {
  if (req.url.split("?")[0] !== "/api/audit-events/export" || req.method !== "GET") return false;
  const text = (status, message) => {
    res.writeHead(status, { "content-type": "text/plain", "cache-control": "no-store" });
    res.end(message);
  };
  if (bearer(req) !== "fake-token") {
    text(401, "Unauthorized");
    return true;
  }
  const query = Object.fromEntries(new URL(req.url, "http://fixture").searchParams);
  // The server validates the filter alone: it streams everything that matches, so a cursor or
  // limit in the link changes nothing.
  const parsed = AuditEventFilterSchema.safeParse(query);
  if (!parsed.success) {
    text(400, "Invalid filter");
    return true;
  }
  const org = organizationOfSpace(spaceOf(req));
  if (!org) {
    text(403, "Forbidden");
    return true;
  }
  // The server records the export before it streams, so the log it hands over names it.
  state.exports += 1;
  state.events.unshift(
    event({
      id: `audit-export-${state.exports}`,
      createdAt: new Date(Date.UTC(2026, 11, 31, 0, 0, state.exports)).toISOString(),
      organizationId: org.id,
      actorType: "user",
      actorId: OWNER,
      actorLabel: "ada@example.com",
      action: "audit_log.exported",
      outcome: "success",
    }),
  );
  const page = auditPage(org, { ...parsed.data, limit: EVERY_EVENT });
  const { events } = appContract.audit.events["~orpc"].outputSchema.parse(page);
  const lines = events.map((item) => JSON.stringify(item));
  res.writeHead(200, {
    "content-type": "application/x-ndjson",
    "content-disposition": "attachment",
    "cache-control": "no-store",
  });
  res.end(lines.length > 0 ? `${lines.join("\n")}\n` : "");
  return true;
}

/** spaces/list for a Space an organization created in this run; true when this route answered. */
export function handleOrganizationSpaces(req, res, body) {
  if (req.url !== "/rpc/spaces/list") return false;
  const spaceId = spaceOf(req);
  if (!state.createdSpaces.has(spaceId)) return false;
  if (bearer(req) !== "fake-token") {
    rpcError(res, 401, "UNAUTHORIZED", "Session expired");
    return true;
  }
  if (!requestInput(res, "spaces.list", body)) return true;
  const found = state.createdSpaces.get(spaceId);
  const base = spaceNavigation("");
  const created = {
    id: spaceId,
    name: found.name,
    isDefault: false,
    hasContent: false,
    bots: [],
    groups: [],
    externalConversations: [],
    botSections: [],
  };
  outputJson(res, "spaces.list", {
    ...base,
    current: { ...base.current, ...created },
    spaces: [...base.spaces, { ...created, inboxOrganizationId: found.organizationId }],
  });
  return true;
}

/** The controls the suites drive: /__organizationState and /__organizationControl. */
export function handleOrganizationsControl(req, res, body, signal = () => {}) {
  if (req.url === "/__organizationState") {
    const rosters = {};
    for (const [id, rosterState] of state.rosters) rosters[id] = rosterState;
    json(res, 200, {
      activeOrganizationId: state.activeOrganizationId,
      organizations: state.organizations.map(organizationView),
      rosters,
      eventIds: state.events.map((item) => item.id),
      modelConnections: sharedModelConnections(SPACE_HOME),
      writes: state.writes,
      storeCancelRequired: state.storeCancelRequired,
    });
    return true;
  }
  if (req.url === "/__organizationControl") {
    const input = body ? JSON.parse(body) : {};
    if (input.reset) resetOrganizationsFixture();
    if (input.pagedAudit) {
      // Exercise the actual UI page size without changing the default compact log.
      state.events = [
        ...seedEvents(),
        ...Array.from({ length: 50 }, (_, i) =>
          event({
            id: `audit-history-${i}`,
            createdAt: new Date(Date.UTC(2026, 11, 27, 0, 0, -i)).toISOString(),
            organizationId: ORG_HOME,
            actorType: "system",
            action: "space.created",
            outcome: "success",
          }),
        ),
      ];
    }
    if (typeof input.storeCancelRequired === "boolean") {
      state.storeCancelRequired = input.storeCancelRequired;
    }
    if ("failNext" in input) state.failNext = input.failNext ?? null;
    if (typeof input.pausedSpaceId === "string") {
      const org = organizationOfSpace(input.pausedSpaceId);
      if (org) org.pausedSpaceIds = [input.pausedSpaceId];
    }
    if (input.addMember) {
      // Another device adds someone; the page learns of it from the organizations signal.
      const rosterState = requireRoster(input.addMember.organizationId);
      rosterState.members.push(
        member(
          input.addMember.userId,
          input.addMember.name,
          input.addMember.email,
          typeof input.addMember.role === "string" ? input.addMember.role : "member",
        ),
      );
    }
    if (
      input.reset ||
      input.addMember ||
      input.pausedSpaceId ||
      typeof input.storeCancelRequired === "boolean"
    )
      signal("organizations");
    json(res, 200, { ok: true });
    return true;
  }
  return false;
}
