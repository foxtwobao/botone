// Differential tests execute the real ArkTS organization ports beside the core, contracts and i18n
// functions they were ported from, over rows the fixture answers and the contract accepts.
import { i18n } from "@lingui/core";
import type {
  AuditEventFilter,
  AuditEventPage,
  ModelCatalogEntry,
  OrganizationList,
  OrganizationMembers,
  OrganizationPolicy,
  RpcOutput,
} from "@rakazo/contracts";
import {
  AuditEventListInputSchema,
  OrganizationModelConnectInputSchema,
  parseCreditBudget,
} from "@rakazo/contracts";
import { appContract } from "@rakazo/contracts/app-contract";
import type { AuditFilterDraft, MemberFilter } from "@rakazo/core";
import {
  accountDisplay,
  activeOrganizationForSpace,
  auditExportPath,
  auditFilter,
  canDeleteOrganization,
  canManageOrganizationMembers,
  filterOrganizationMembers,
  hasMultipleOrganizations,
  invitationAddresses,
  localDateKey,
  organizationInventoryAvailable,
  organizationLandingSpaceId,
  organizationOfSpace,
} from "@rakazo/core";
import {
  integrationSummary,
  inventoryNote,
  inventoryUnavailable,
} from "@rakazo/i18n/integration-summary";
import { organizationMemberView } from "@rakazo/i18n/member-usage";
import { organizationProviderChoices } from "@rakazo/i18n/model-provider";
import { organizationPolicyRows } from "@rakazo/i18n/organization-policy";
import { formatCalendarDay } from "@rakazo/mobile/lib/native/calendar-day.js";
import { describe, expect, it } from "vitest";
import { handleModelsRpc, resetModelsFixture } from "../scripts/model-fixture.mjs";
import {
  handleOrganizationsRpc,
  resetOrganizationsFixture,
} from "../scripts/organizations/fixture.mjs";
import {
  decode,
  decodeOrganizations,
  modelRules,
  presenter,
  rules,
} from "./organization-port-loader.ts";
import type { Answer } from "./organization-test-helpers.ts";
import { AT_HOME, AUTH, contractSchema, json, respond } from "./organization-test-helpers.ts";

i18n.load("en", {});
i18n.activate("en");

function must<T>(value: T | null | undefined): T {
  if (value === null || value === undefined) throw new Error("missing value");
  return value;
}

/** Asks the organization fixture, which answers only what the contract's output schema accepts. */
function served<T>(
  url: string,
  input: Record<string, unknown> = {},
  headers: Record<string, string> = AT_HOME,
): T {
  const result: Answer = { status: 0, body: "", handled: false };
  handleOrganizationsRpc(
    { url, headers },
    respond(result),
    JSON.stringify({ json: input }),
    () => {},
  );
  return must(json<{ json: T | null }>(result).json);
}

/** Parses a request body as the server would, after the wire's JSON round trip. */
function accepted(path: string, body: Record<string, unknown>): unknown {
  const parsed = must(contractSchema(appContract, path, "input")).safeParse(
    JSON.parse(JSON.stringify(body)),
  );
  expect(parsed.success, path).toBe(true);
  return parsed.data;
}

const ids = (rows: ReadonlyArray<{ userId?: string; id?: string }>): (string | undefined)[] =>
  rows.map((row) => row.userId ?? row.id);

resetOrganizationsFixture();
resetModelsFixture({ id: "user-fake" });
const ORGANIZATION = { organizationId: "org-home" };
const list = served<OrganizationList>("/rpc/organizations/list");
const members = served<OrganizationMembers>("/rpc/organizations/members/list", ORGANIZATION);
const events = served<AuditEventPage>("/rpc/audit/events", { limit: 50 }).events;
const integrations = served<RpcOutput<"organizations/integrations">>(
  "/rpc/organizations/integrations",
);
const modelResult: Answer = { status: 0, body: "", handled: false };
handleModelsRpc({ url: "/rpc/models/list", headers: AUTH }, respond(modelResult), "{}", {
  id: "user-fake",
});
const catalog = json<{ json: ModelCatalogEntry[] }>(modelResult).json;

const sole: OrganizationList = {
  activeOrganizationId: "org-a",
  organizations: [
    {
      id: "org-a",
      name: "A",
      defaultSpaceId: "s-a",
      spaceIds: ["s-a", "s-b"],
      pausedSpaceIds: ["s-a"],
      canManage: true,
      role: "owner",
      memberCount: 1,
    },
  ],
};
const shared: OrganizationList = {
  activeOrganizationId: "org-b",
  organizations: [
    sole.organizations[0]!,
    {
      id: "org-b",
      name: "B",
      defaultSpaceId: "s-c",
      spaceIds: ["s-c"],
      canManage: false,
      role: "member",
      memberCount: 4,
    },
  ],
};
const LISTS: OrganizationList[] = [list, sole, shared];
const FILTERS: MemberFilter[] = ["all", "owner", "admin", "member", "guest", "invited"];
const SEARCHES = ["", "  GRACE ", "example.com", "nobody", "ada"];
const listView = must(decodeOrganizations.decodeOrganizationList(list));
const memberList = must(decodeOrganizations.decodeOrganizationMembers(members));

describe("Harmony organization decoders", () => {
  it("read every answer the server's schema accepts", () => {
    expect(
      listView.organizations.map((row) => [row.id, row.memberCount, row.pausedSpaceIds]),
    ).toEqual([
      ["org-home", 2, []],
      ["org-second", 1, []],
    ]);
    expect(listView.organizations[0]?.policy?.allowCustomApis).toBe(false);
    expect(memberList.members.map((row) => [row.userId, row.guest, row.roleChangeable])).toEqual([
      ["user-fake", false, false],
      ["user-admin", false, true],
      ["user-guest", true, false],
    ]);
    expect(memberList.members[0]?.monthlyUsage?.reservedUsd).toBe(0.02);
    expect(memberList.allowedDomains).toEqual(["example.com", "silent.example"]);
    const page = must(
      decodeOrganizations.decodeAuditEvents(
        served<AuditEventPage>("/rpc/audit/events", { limit: 2 }),
      ),
    );
    expect([page.events[0]?.id, page.nextCursor]).toEqual(["audit-3", "audit-2"]);
    expect(
      must(decodeOrganizations.decodeAuditEvents({ events: [], nextCursor: null })).nextCursor,
    ).toBe("");
    expect(
      must(decodeOrganizations.decodeOrganizationIntegrations(integrations)).map((row) => row.name),
    ).toEqual(["Gmail", null]);
  });

  it("decode the success answers the real output schemas produce", () => {
    const output = (path: string, value: unknown): object =>
      must(contractSchema(appContract, path, "output")).parse(value) as object;
    expect(
      decodeOrganizations.decodeCreatedOrganization(
        output("organizations.create", { id: "org-1", name: "Probe", defaultSpaceId: "space-1" }),
      ),
    ).toEqual({ id: "org-1", name: "Probe", defaultSpaceId: "space-1" });
    expect(
      decodeOrganizations.decodeInviteResult(
        output("organizations.invitations.createMany", {
          failed: ["outsider@elsewhere.example"],
          manual: [{ email: "kai@silent.example", url: "https://fixture.example/join/invite-2" }],
        }),
      ),
    ).toEqual({
      failed: ["outsider@elsewhere.example"],
      manual: [{ email: "kai@silent.example", url: "https://fixture.example/join/invite-2" }],
    });
    expect(
      decodeOrganizations.decodeRemovedOrganization(
        output("organizations.remove", { ok: true, activeSpaceId: "space-1" }),
      ),
    ).toBe("space-1");
  });

  it("accept what the contracts accept: an empty member email, and no unknown audit actor", () => {
    const empty = { ...members, members: [{ ...members.members[0], email: "" }] };
    expect(
      must(contractSchema(appContract, "organizations.members.list", "output")).safeParse(empty)
        .success,
    ).toBe(true);
    expect(decodeOrganizations.decodeOrganizationMembers(empty as object)).not.toBeNull();
    const unknown = { events: [{ ...events[0], actorType: "robot" }], nextCursor: null };
    expect(
      must(contractSchema(appContract, "audit.events", "output")).safeParse(unknown).success,
    ).toBe(false);
    expect(decodeOrganizations.decodeAuditEvents(unknown as object)).toBeNull();
  });

  it("refuse an answer a field of which is missing or of another kind", () => {
    const listBroken = (value: unknown): void => {
      expect(decodeOrganizations.decodeOrganizationList(value as object)).toBeNull();
    };
    listBroken(undefined);
    listBroken({ ...list, activeOrganizationId: null });
    expect(decodeOrganizations.decodeInviteResult({ manual: [] })).toBeNull();
    listBroken({ organizations: {} });
    listBroken({ ...list, organizations: [{ ...list.organizations[0], canManage: "yes" }] });
    listBroken({ ...list, organizations: [{ ...list.organizations[0], memberCount: 0 }] });
    listBroken({
      ...list,
      organizations: [{ ...list.organizations[0], policy: { allowGuests: "true" } }],
    });
    listBroken({
      ...list,
      organizations: [{ ...list.organizations[0], spaceIds: ["space-fake", 7] }],
    });

    const membersBroken = (value: unknown): void => {
      expect(decodeOrganizations.decodeOrganizationMembers(value as object)).toBeNull();
    };
    const owner = members.members[0]!;
    membersBroken({ ...members, canManage: "true" });
    membersBroken({ ...members, allowedDomains: "example.com" });
    membersBroken({ ...members, members: [{ ...owner, monthlyUsage: { editable: true } }] });
    membersBroken({
      ...members,
      members: [{ ...owner, monthlyUsage: { ...owner.monthlyUsage, tokens: "12" } }],
    });

    const eventsBroken = (value: unknown): void => {
      expect(decodeOrganizations.decodeAuditEvents(value as object)).toBeNull();
    };
    eventsBroken({ events, nextCursor: 7 });
    eventsBroken({ events: [{ ...events[0], outcome: undefined }], nextCursor: null });
    expect(
      decodeOrganizations.decodeOrganizationIntegrations([{ kind: "app", name: "Gmail" }]),
    ).toBeNull();
    expect(
      decodeOrganizations.decodeCreatedOrganization({
        id: "",
        name: "A",
        defaultSpaceId: "s",
      }),
    ).toBeNull();
    expect(decodeOrganizations.decodeRemovedOrganization({ ok: false })).toBe("");
    expect(decodeOrganizations.decodeRemovedOrganization({ ok: true, activeSpaceId: "s" })).toBe(
      "s",
    );
    expect(
      decodeOrganizations.decodeInviteResult({ failed: ["a@b.co"], manual: [{ email: "" }] }),
    ).toBeNull();
  });
});

describe("Harmony organization rules beside core", () => {
  it("find the organization of a Space and the active one as core does", () => {
    for (const source of LISTS) {
      const view = must(decodeOrganizations.decodeOrganizationList(source));
      for (const spaceId of ["", "space-fake", "s-b", "s-c", "space-missing", "s-paused"]) {
        expect(rules.organizationOfSpace(view.organizations, spaceId)?.id).toBe(
          organizationOfSpace(source.organizations, spaceId)?.id,
        );
        expect(rules.activeOrganizationForSpace(view, spaceId)?.id).toBe(
          activeOrganizationForSpace(source, spaceId)?.id,
        );
      }
      expect(rules.hasMultipleOrganizations(view)).toBe(hasMultipleOrganizations(source));
    }
    expect(rules.activeOrganizationForSpace(null, "space-fake")).toBeNull();
    expect(rules.hasMultipleOrganizations(null)).toBe(hasMultipleOrganizations(undefined));
  });

  it("know where an organization opens, who manages it, and whether it can be deleted", () => {
    for (const source of LISTS) {
      const view = must(decodeOrganizations.decodeOrganizationList(source));
      source.organizations.forEach((row, index) => {
        const ported = must(view.organizations[index]);
        expect(rules.organizationInventoryAvailable(ported)).toBe(
          organizationInventoryAvailable(row),
        );
        for (const saved of ["", "s-a", "s-b", "space-fake", "space-second", "space-paused"]) {
          expect(rules.organizationLandingSpaceId(ported, saved)).toBe(
            organizationLandingSpaceId(row, { [row.id]: saved }),
          );
        }
        expect(rules.canDeleteOrganization(view.organizations, ported)).toBe(
          canDeleteOrganization(source.organizations, row),
        );
        expect(rules.canManageOrganizationMembers(ported)).toBe(canManageOrganizationMembers(row));
      });
    }
  });

  it("filter members and invitations as core does", () => {
    for (const filter of FILTERS) {
      for (const search of SEARCHES) {
        const ported = rules.filterOrganizationMembers(memberList, search, filter);
        const expected = filterOrganizationMembers(members, search, filter);
        expect(ids(ported.members), `${filter} / ${search}`).toEqual(ids(expected.members));
        expect(ids(ported.invitations), `${filter} / ${search}`).toEqual(ids(expected.invitations));
      }
    }
    expect(rules.filterOrganizationMembers(null, "", "all").members).toEqual([]);
    for (const text of [
      "a@x.io, B@x.io;b@x.io\nA@X.IO  c@x.io",
      "",
      " , ; ",
      "Ünïcode@Example.COM",
    ]) {
      expect(rules.invitationAddresses(text)).toEqual(invitationAddresses(text));
    }
  });

  it("filter the activity log as core does, and build the link and the request from it", () => {
    const drafts: AuditFilterDraft[] = [
      {},
      { actorLabel: "  Ada  " },
      { action: "tool.call" },
      { outcome: "denied" },
      { from: "2026-12-29" },
      { through: "2026-12-29" },
      { through: "2026-12-31" },
      {
        actorLabel: "   ",
        action: "",
        from: "2026-02-01",
        through: "2026-12-31",
        outcome: "failure",
      },
      {
        actorLabel: "Ada O'Neil !~*() & =+#? 中",
        action: "a b",
        outcome: "denied",
        through: "2026-12-02",
      },
    ];
    for (const draft of drafts) {
      const ported = rules.auditFilter(draft);
      const expected = auditFilter(draft);
      expect(ported).toEqual(expected);
      expect(rules.auditFilterActive(ported)).toBe(Object.keys(expected).length > 0);
      expect(rules.auditExportPath(ported)).toBe(auditExportPath(expected));
      // Export and list must carry the same filter.
      const query = Object.fromEntries(
        new URL(rules.auditExportPath(ported), "http://fixture").searchParams,
      );
      expect(AuditEventListInputSchema.parse(query)).toEqual(
        AuditEventListInputSchema.parse(expected),
      );
    }
    // The link carries what the list sends, character for character.
    const awkward: AuditEventFilter = {
      actorLabel: "Ada O'Neil !~*() & =+#? 中",
      action: "a b",
      outcome: "denied",
      from: "2026-12-01T00:00:00.000Z",
      to: "2026-12-02T00:00:00.000Z",
    };
    expect(rules.auditExportPath(awkward)).toBe(auditExportPath(awkward));
    expect(rules.auditEventsBody(rules.auditFilter({ actorLabel: "Ada" }), "audit-2", 50)).toEqual(
      AuditEventListInputSchema.parse({ actorLabel: "Ada", cursor: "audit-2", limit: 50 }),
    );
    for (const date of [
      new Date(2026, 0, 5, 23, 59),
      new Date(2026, 11, 31),
      new Date(2024, 1, 29),
    ]) {
      expect(rules.localDateKey(date)).toBe(localDateKey(date));
    }
  });

  it("shows local filter days like mobile across all three locales", () => {
    for (const locale of ["en", "zh-CN", "zh-TW"]) {
      for (const date of ["2024-02-29", "2026-03-08", "2026-11-01", "2026-12-31"]) {
        expect(presenter.calendarDayLabel(date, locale)).toBe(formatCalendarDay(date, locale));
      }
    }
  });

  it("read a budget as the contract does", () => {
    const texts = [
      "",
      "  ",
      "12",
      "12.3",
      "12.34",
      "12,5",
      "12,345",
      "-1",
      "1e3",
      "abc",
      "0",
      "0.004",
      "0.005",
      "1.999",
      "21474836.47",
      "21474836.48",
      "1,234.00",
      " 7 ",
    ];
    for (const text of texts)
      expect(rules.parseCreditBudget(text), JSON.stringify(text)).toBe(parseCreditBudget(text));
  });

  it("build request bodies the contract accepts", () => {
    expect(accepted("organizations.create", rules.organizationNameBody("Probe"))).toEqual({
      name: "Probe",
    });
    expect(
      accepted("organizations.rename", rules.organizationRenameBody("org-home", "Acme Labs")),
    ).toEqual({
      organizationId: "org-home",
      name: "Acme Labs",
    });
    expect(accepted("organizations.remove", rules.organizationTargetBody("org-second"))).toEqual({
      organizationId: "org-second",
    });
    expect(
      accepted(
        "organizations.setPolicy",
        rules.organizationPolicyBody("org-home", "allowGuests", false),
      ),
    ).toEqual({ organizationId: "org-home", key: "allowGuests", allowed: false });
    expect(
      accepted("organizations.members.remove", rules.memberTargetBody("org-home", "user-guest")),
    ).toEqual({
      ...ORGANIZATION,
      userId: "user-guest",
    });
    expect(
      accepted(
        "organizations.members.setRole",
        rules.memberRoleBody("org-home", "user-admin", "member"),
      ),
    ).toEqual({ ...ORGANIZATION, userId: "user-admin", role: "member" });
    // A blank budget is a JSON null, which survives the wire and means "no limit".
    expect(
      accepted(
        "organizations.members.setBudget",
        rules.memberBudgetBody("org-home", "user-admin", null),
      ),
    ).toEqual({ ...ORGANIZATION, userId: "user-admin", budgetCents: null });
    expect(
      accepted(
        "organizations.members.setBudget",
        rules.memberBudgetBody("org-home", "user-admin", 1250),
      ),
    ).toEqual({ ...ORGANIZATION, userId: "user-admin", budgetCents: 1250 });
    expect(
      accepted(
        "organizations.members.addAllowedDomain",
        rules.allowedDomainBody("org-home", "Example.com"),
      ),
    ).toEqual({ ...ORGANIZATION, domain: "Example.com" });
    expect(
      accepted(
        "organizations.invitations.createMany",
        rules.invitationsBody("org-home", ["a@x.io", "b@x.io"]),
      ),
    ).toEqual({ ...ORGANIZATION, emails: ["a@x.io", "b@x.io"] });
    expect(
      accepted(
        "organizations.invitations.cancel",
        rules.invitationCancelBody("org-home", "invite-ishaan"),
      ),
    ).toEqual({ ...ORGANIZATION, invitationId: "invite-ishaan" });
    expect(
      accepted(
        "models.organizationConnections.remove",
        rules.organizationModelRemoveBody("org-model-1"),
      ),
    ).toEqual({ id: "org-model-1" });
  });
});

describe("Harmony organization presenters beside i18n", () => {
  const memberPage = (view: {
    canManage: boolean;
    filters: ReadonlyArray<{ id: string }>;
    selected: { id: string } | null | undefined;
    visible: {
      members: ReadonlyArray<{ userId: string }>;
      invitations: ReadonlyArray<{ id: string }>;
    };
    usageRows: ReadonlyArray<{ userId: string; name: string; summary: string }>;
  }) => ({
    canManage: view.canManage,
    filters: view.filters.map((choice) => choice.id),
    selected: view.selected?.id ?? null,
    members: ids(view.visible.members),
    invitations: ids(view.visible.invitations),
    usageRows: view.usageRows.map((row) => [row.userId, row.name, row.summary]),
  });

  it("build the member page as the shared i18n does", () => {
    for (const filter of FILTERS) {
      for (const search of SEARCHES) {
        expect(
          memberPage(presenter.organizationMemberView(memberList, search, filter, "en")),
          `${filter} / ${search}`,
        ).toEqual(memberPage(organizationMemberView(members, search, filter)));
      }
    }
    for (const member of [
      ...members.members,
      { name: "ada@example.com", email: "ada@example.com" },
      { name: "ada", email: "ada@example.com" },
      { name: "  ", email: "  " },
      { name: "𝕏𝕏𝕏", email: "x@example.com" },
    ]) {
      expect(presenter.accountLabel(member.name ?? "", member.email ?? "", "Someone")).toBe(
        accountDisplay({ name: member.name, email: member.email }, "Someone").label,
      );
    }
    expect(presenter.memberRoleLabel("owner", false)).toBe("Owner");
    expect(presenter.memberRoleLabel("admin", false)).toBe("Admin");
    expect(presenter.memberRoleLabel("member", true)).toBe("Guest");
    expect(presenter.memberRoleLabel("member", false)).toBe("");
  });

  it("hides admin filters and monthly usage from a plain member", () => {
    const restricted = { ...members, canManage: false, invitations: [] };
    const port = must(decodeOrganizations.decodeOrganizationMembers(restricted));
    expect(memberPage(presenter.organizationMemberView(port, "", "all", "en"))).toEqual(
      memberPage(organizationMemberView(restricted, "", "all")),
    );
  });

  it("list the policy switches as the shared i18n does", () => {
    const full = must(list.organizations[0]?.policy);
    const ported = presenter.organizationPolicyRows(listView.organizations[0]?.policy);
    expect(ported).toEqual(organizationPolicyRows(full));
    // Each switch is named once.
    expect(new Set(ported.map((row) => row.label)).size).toBe(7);
    const partial = { allowGuests: false, allowNeverAsk: true } as unknown as OrganizationPolicy;
    expect(presenter.organizationPolicyRows(partial)).toEqual(organizationPolicyRows(partial));
    expect(presenter.organizationPolicyRows(undefined)).toEqual([]);
  });

  it("summarize integrations as the shared i18n does", () => {
    const rows: RpcOutput<"organizations/integrations"> = [
      ...integrations,
      { kind: "app", name: "Calendar", connectedMembers: 1, shared: 1 },
      { kind: "mcp", name: null, connectedMembers: 0, shared: 0 },
    ];
    for (const row of rows) {
      const ported = must(decodeOrganizations.decodeOrganizationIntegrations([row]))[0];
      expect(presenter.integrationSummary(must(ported))).toEqual(integrationSummary(row));
    }
    expect(presenter.inventoryUnavailable()).toBe(inventoryUnavailable());
    expect(presenter.inventoryNote()).toBe(inventoryNote());
  });

  it("name an event's actor, target, Space and day without printing an empty one", () => {
    const detail = (event: Record<string, unknown>): string[] =>
      presenter
        .auditEventDetail(
          must(decodeOrganizations.decodeAuditEvents({ events: [event], nextCursor: null }))
            .events[0],
          "en",
        )
        .split("\n");
    const day = (createdAt: unknown): string => new Date(String(createdAt)).toLocaleString("en");
    // A bot that was refused a tool: who, what, where, when.
    expect(detail(events[1]!)).toEqual([
      "Alpha",
      "Web Search",
      "Ada’s Space",
      day(events[1]?.createdAt),
    ]);
    const opaque = "12345678-9abc-4def-8123-456789012345";
    expect(
      detail({ ...events[1], actorLabel: opaque, targetLabel: opaque, spaceName: opaque }),
    ).toEqual(["bot", day(events[1]?.createdAt)]);
    // A system event names no actor, target or Space: only what happened, and when.
    expect(
      detail({
        ...events[1],
        actorType: "system",
        actorLabel: null,
        targetLabel: null,
        spaceName: null,
      }),
    ).toEqual(["system", day(events[1]?.createdAt)]);
  });
});

describe("Harmony shared model rules beside contracts and i18n", () => {
  it("offer the providers the shared i18n does, from the same catalog", () => {
    const entries = [...catalog, { ...catalog[0]!, id: "other", providerName: "Latest label" }];
    const message = (id: string): string => i18n._(id);
    const ported = modelRules.organizationProviderChoices(
      must(decode.decodeModelCatalog(entries)),
      message,
    );
    expect(ported.map((choice) => [choice.id, choice.name])).toEqual(
      organizationProviderChoices(entries).map((choice) => [choice.id, choice.name]),
    );
    expect(ported.length).toBeGreaterThan(1);
    // A subscription name the catalog sends in English is looked up by its msgid, as upstream does.
    const subscription = entries.find((entry) => entry.subscriptionName)!;
    i18n.load("en", { [subscription.subscriptionName!]: "Localized Subscription" });
    const localized = modelRules.organizationProviderChoices(
      must(decode.decodeModelCatalog(entries)),
      message,
    );
    expect(localized.map((choice) => [choice.id, choice.name])).toEqual(
      organizationProviderChoices(entries).map((choice) => [choice.id, choice.name]),
    );
    expect(localized.find((choice) => choice.id === subscription.provider)?.name).toBe(
      "Localized Subscription",
    );
    i18n.load("en", {});
  });

  it("take a form exactly when the contract takes the request it builds", () => {
    const compatible = modelRules.isCompatibleProvider("openai-compatible");
    expect(compatible).toBe(true);
    expect(modelRules.isCompatibleProvider("anthropic")).toBe(false);
    const key = "dummy-test-value";
    const forms: [
      provider: string,
      modelId: string,
      label: string,
      apiKey: string,
      baseUrl: string,
    ][] = [
      ["openai-compatible", "gpt-probe", "Team key", key, " https://api.example/v1 "],
      ["openai-compatible", "gpt-probe", "Team key", key, ""],
      ["openai-compatible", " ", "Team key", key, "https://api.example"],
      ["anthropic", "claude-probe", "Team key", key, ""],
      ["anthropic", "claude-probe", "Team key", "short", ""],
      ["anthropic", "claude-probe", "Team key", "", ""],
      ["anthropic", "x".repeat(513), "Team key", key, ""],
      ["anthropic", "claude-probe", "n".repeat(81), key, ""],
      ["anthropic", "claude-probe", "  ", key, ""],
      ["anthropic", "claude-probe", "Team key", `  ${key}  `, ""],
    ];
    for (const [provider, modelId, label, apiKey, baseUrl] of forms) {
      const form = {
        provider,
        modelId,
        label,
        apiKey,
        baseUrl: provider === "openai-compatible" ? baseUrl : undefined,
      };
      const expected = OrganizationModelConnectInputSchema.safeParse(form).success;
      const ported = modelRules.organizationModelInput(
        provider === "openai-compatible",
        provider,
        modelId,
        label,
        apiKey,
        baseUrl,
      );
      expect(ported !== null, provider).toBe(expected);
      if (ported === null) continue;
      const body = rules.organizationModelCreateBody(
        ported.provider,
        ported.modelId,
        ported.label,
        ported.apiKey,
        ported.baseUrl,
      );
      expect(accepted("models.organizationConnections.create", body)).toEqual(
        OrganizationModelConnectInputSchema.parse({
          ...form,
          baseUrl: ported.baseUrl || undefined,
        }),
      );
    }
  });
});
