// B13 fixture contract: every answer the organization fixture gives is a shape the server's own
// output schema accepts (it parses each one before sending), and input the server would refuse gets
// the server's refusal. The behaviours here are the ones the Harmony screens rely on offline.
import type { RpcOutput } from "@rakazo/contracts";
import { appContract } from "@rakazo/contracts/app-contract";
import { beforeEach, describe, expect, it } from "vitest";
import { resetGroups } from "../scripts/group-fixture.mjs";
import { handleModelsRpc, resetModelsFixture } from "../scripts/model-fixture.mjs";
import {
  handleOrganizationSpaces,
  handleOrganizationsControl,
  handleOrganizationsRpc,
  resetOrganizationsFixture,
} from "../scripts/organizations/fixture.mjs";
import { handleOrganizationsSpike, isKeyWrite } from "../scripts/organizations/spike-routes.mjs";
import { resetSpaces } from "../scripts/space-fixture.mjs";
import { decodeModels } from "./organization-port-loader.ts";
import type { Answer } from "./organization-test-helpers.ts";
import {
  AT_HOME,
  AUTH,
  contractSchema,
  control,
  http,
  json,
  respond,
} from "./organization-test-helpers.ts";

type ListWire = RpcOutput<"organizations/list">;
type RosterWire = RpcOutput<"organizations/members/list">;
type PageWire = RpcOutput<"audit/events">;
type EventRow = PageWire["events"][number];
type ConnectionWire = RpcOutput<"models/organizationConnections/create">;
type InviteResultWire = RpcOutput<"organizations/invitations/createMany">;
type AllowedDomainsWire = RpcOutput<"organizations/members/addAllowedDomain">;

interface WriteRow {
  path: string;
  input: Record<string, unknown>;
  space: string;
}

interface StateWire {
  organizations: ListWire["organizations"];
  rosters: Record<string, RosterWire>;
  writes: WriteRow[];
  modelConnections: ConnectionWire[];
}

function rpc(
  url: string,
  input: Record<string, unknown> = {},
  headers: Record<string, string> = AUTH,
): Answer {
  const result: Answer = { status: 0, body: "", handled: false };
  result.handled = handleOrganizationsRpc(
    { url, headers },
    respond(result),
    JSON.stringify({ json: input }),
    (): void => {},
  );
  return result;
}

function state(): StateWire {
  const result: Answer = { status: 0, body: "", handled: false };
  result.handled = handleOrganizationsControl({ url: "/__organizationState" }, respond(result), "");
  return json<StateWire>(result);
}

/** Calls an organization RPC and returns its answer, which the contract's output schema accepted. */
function served<T>(
  url: string,
  input?: Record<string, unknown>,
  headers: Record<string, string> = AUTH,
): T {
  const route = url.slice(5).replaceAll("/", ".");
  const answer = rpc(url, input, headers);
  expect(answer.handled, `${url} is answered by the fixture`).toBe(true);
  expect(answer.status, `${url} → ${answer.body}`).toBe(200);
  expect(
    contractSchema(appContract, route, "output")?.safeParse(json<{ json: unknown }>(answer).json)
      .success,
  ).toBe(true);
  return json<{ json: T }>(answer).json;
}

/** Calls an organization RPC that the server refuses, and returns the refusal's body. */
function refused(
  url: string,
  input: Record<string, unknown>,
  status = 400,
): Record<string, unknown> {
  const answer = rpc(url, input);
  expect(answer.status, `${url} → ${answer.body}`).toBe(status);
  return json<Record<string, unknown>>(answer);
}

function home(): RosterWire {
  return state().rosters["org-home"]!;
}

const HOME = { organizationId: "org-home" };
const KEY = {
  provider: "openai",
  modelId: "gpt-probe",
  label: "Team key",
  apiKey: "probe-key-123456",
};

beforeEach(() => {
  resetGroups([]);
  resetSpaces([]);
  resetModelsFixture({});
  resetOrganizationsFixture();
});

describe("Harmony organization fixture", () => {
  it("serves each read with output the contract accepts", () => {
    expect(served<ListWire>("/rpc/organizations/list").organizations.map((org) => org.id)).toEqual([
      "org-home",
      "org-second",
    ]);
    expect(served<RosterWire>("/rpc/organizations/members/list", HOME).members).toHaveLength(3);
    expect(served<unknown[]>("/rpc/organizations/integrations", undefined, AT_HOME)).toHaveLength(
      2,
    );
    expect(served<PageWire>("/rpc/audit/events", { limit: 2 }, AT_HOME).events).toHaveLength(2);
    expect(served<Record<string, unknown>>("/rpc/billing/status")).toMatchObject({
      access: true,
      state: "none",
    });
    expect(served<ConnectionWire[]>("/rpc/models/organizationConnections/list")).toEqual([]);
  });

  it("refuses a missing session and the input the server would refuse", () => {
    expect(rpc("/rpc/organizations/list", {}, {}).status).toBe(401);
    const validation = (url: string, input: Record<string, unknown>): void => {
      expect(refused(url, input)).toEqual({
        json: { code: "BAD_REQUEST", status: 400, message: "Input validation failed" },
      });
    };
    validation("/rpc/organizations/list", { unexpected: true });
    validation("/rpc/organizations/integrations", { organizationId: "org-home" });
    validation("/rpc/billing/status", { referralCode: 0 });
    validation("/rpc/organizations/create", { name: "   " });
    validation("/rpc/organizations/create", { name: "x".repeat(61) });
    validation("/rpc/organizations/setPolicy", { organizationId: "org-home", key: "allowGuests" });
    validation("/rpc/organizations/members/setRole", {
      ...HOME,
      userId: "user-admin",
      role: "owner",
    });
    validation("/rpc/organizations/members/setBudget", {
      ...HOME,
      userId: "user-fake",
      budgetCents: -1,
    });
    validation("/rpc/organizations/members/addAllowedDomain", { ...HOME, domain: "d".repeat(301) });
    // The contract's input takes any string: one mistyped address is refused on its own, as the
    // server refuses it, and a list too long for the input is refused by the input itself.
    expect(
      refused("/rpc/organizations/invitations/createMany", {
        ...HOME,
        emails: ["not-an-address"],
      }),
    ).toEqual({ json: { code: "INVALID_EMAIL", status: 400, message: "Enter a valid email" } });
    validation("/rpc/organizations/invitations/createMany", {
      ...HOME,
      emails: Array.from({ length: 51 }, (_, index) => `person${index}@example.com`),
    });
    validation("/rpc/audit/events", { limit: 0 });
    validation("/rpc/models/organizationConnections/create", { ...KEY, apiKey: "short" });
    // A sibling the model fixture owns is left for it to answer.
    expect(rpc("/rpc/models/organizationConnections/available").handled).toBe(false);
  });

  it("creates, renames, limits and deletes an organization", () => {
    const created = served<Record<string, string>>("/rpc/organizations/create", {
      name: "  Probe  ",
    });
    expect(created).toEqual({ id: "org-created-1", name: "Probe", defaultSpaceId: "space-org-1" });
    expect(
      served<ListWire>("/rpc/organizations/list").organizations.find(
        (org) => org.id === created.id,
      ),
    ).toMatchObject({ name: "Probe", role: "owner", canManage: true, memberCount: 1 });

    // The Space it opens on answers spaces/list under the Space fixture's own output schema.
    const spaces: Answer = { status: 0, body: "", handled: false };
    spaces.handled = handleOrganizationSpaces(
      {
        url: "/rpc/spaces/list",
        headers: { ...AUTH, "x-rakazo-space-id": created.defaultSpaceId },
      },
      respond(spaces),
      JSON.stringify({ json: { inbox: true } }),
    );
    expect(spaces.handled).toBe(true);
    const headers = { ...AUTH, "x-rakazo-space-id": created.defaultSpaceId };
    const rerouted: Answer = { status: 0, body: "", handled: false };
    expect(
      handleOrganizationsSpike(
        { url: "/rpc/notifications/subscribe", headers },
        respond(rerouted),
        "{}",
        () => {},
      ),
    ).toBe(false);
    expect(
      handleOrganizationsSpike(
        { url: "/rpc/organizations/list", headers },
        respond(rerouted),
        "{}",
        () => {},
      ),
    ).toBe(true);
    expect(json<{ json: ListWire }>(rerouted).json.activeOrganizationId).toBe(created.id);
    expect(
      handleOrganizationsSpike(
        { url: "/rpc/spaces/list", headers },
        respond(rerouted),
        '{"json":{"inbox":1}}',
        () => {},
      ),
    ).toBe(true);
    expect(rerouted.status).toBe(400);
    expect(
      contractSchema(appContract, "spaces.list", "output")?.safeParse(
        json<{ json: unknown }>(spaces).json,
      ).success,
    ).toBe(true);
    const navigation = json<{
      json: { current: Record<string, string>; spaces: Record<string, string>[] };
    }>(spaces).json;
    expect(navigation.current).toMatchObject({ id: "space-org-1", name: "Probe Space" });
    expect(navigation.spaces.at(-1)).toMatchObject({
      id: "space-org-1",
      inboxOrganizationId: created.id,
    });

    served("/rpc/organizations/rename", { organizationId: "org-home", name: "Acme Labs" });
    served("/rpc/organizations/setPolicy", { ...HOME, key: "allowGuests", allowed: false });
    expect(
      served<ListWire>("/rpc/organizations/list").organizations.find(
        (org) => org.id === "org-home",
      ),
    ).toMatchObject({ name: "Acme Labs", policy: { allowGuests: false } });

    // While others are in it the server refuses, with the reason; alone in it, the owner may delete.
    expect(refused("/rpc/organizations/remove", HOME, 400).json).toEqual({
      code: "BAD_REQUEST",
      status: 400,
      message: "An organization with other members cannot be deleted",
    });
    const deleted = served<Record<string, unknown>>("/rpc/organizations/remove", {
      organizationId: "org-second",
    });
    expect(deleted).toEqual({ ok: true, activeSpaceId: "space-fake" });
    served("/rpc/organizations/remove", { organizationId: created.id });
    expect(state().organizations.map((org) => org.id)).toEqual(["org-home"]);
    expect(refused("/rpc/organizations/remove", HOME, 400).json).toMatchObject({
      message: "Your only organization cannot be deleted",
    });
  });

  it("changes roles, budgets and allowed domains", () => {
    served("/rpc/organizations/members/setBudget", {
      ...HOME,
      userId: "user-admin",
      budgetCents: 1000,
    });
    served("/rpc/organizations/members/setBudget", {
      ...HOME,
      userId: "user-fake",
      budgetCents: null,
    });
    served("/rpc/organizations/members/setRole", { ...HOME, userId: "user-admin", role: "member" });
    refused(
      "/rpc/organizations/members/setRole",
      { ...HOME, userId: "user-fake", role: "admin" },
      400,
    );
    refused(
      "/rpc/organizations/members/setBudget",
      { ...HOME, userId: "user-guest", budgetCents: 500 },
      404,
    );
    refused(
      "/rpc/organizations/members/setRole",
      { ...HOME, userId: "user-guest", role: "admin" },
      404,
    );
    refused("/rpc/organizations/members/remove", { ...HOME, userId: "user-fake" }, 403);
    expect(
      refused("/rpc/organizations/members/addAllowedDomain", { ...HOME, domain: "*.example" }).json,
    ).toMatchObject({ code: "INVALID_ALLOWED_DOMAIN" });

    expect(
      served<AllowedDomainsWire>("/rpc/organizations/members/addAllowedDomain", {
        ...HOME,
        domain: "@Other.Example",
      }).allowedDomains,
    ).toEqual(["example.com", "silent.example", "other.example"]);
    served("/rpc/organizations/members/removeAllowedDomain", { ...HOME, domain: "other.example" });
    served("/rpc/organizations/members/remove", { ...HOME, userId: "user-guest" });

    const members = home().members;
    expect(members.map((member) => member.userId)).toEqual(["user-fake", "user-admin"]);
    expect(members[1]).toMatchObject({ role: "member", monthlyUsage: { budgetCents: 1000 } });
    expect(members[0]).toMatchObject({ monthlyUsage: { budgetCents: null } });
    expect(home().allowedDomains).toEqual(["example.com", "silent.example"]);
  });

  it("invites in bulk: refused addresses, links to share by hand, and renewing", () => {
    // The same address twice is invited once.
    const invited = served<InviteResultWire>("/rpc/organizations/invitations/createMany", {
      ...HOME,
      emails: [
        "june@example.com",
        "kai@silent.example",
        "outsider@elsewhere.example",
        "JUNE@example.com",
      ],
    });
    expect(invited).toEqual({
      failed: ["outsider@elsewhere.example"],
      manual: [{ email: "kai@silent.example", url: "https://fixture.example/join/invite-2" }],
    });
    expect(home().invitations.map((invitation) => invitation.email)).toEqual([
      "ishaan@example.com",
      "june@example.com",
      "kai@silent.example",
    ]);
    // Alone, the refused address is the whole answer.
    expect(
      refused(
        "/rpc/organizations/invitations/createMany",
        { ...HOME, emails: ["outsider@elsewhere.example"] },
        403,
      ).json,
    ).toMatchObject({ code: "EMAIL_DOMAIN_NOT_ALLOWED", status: 403 });

    // Inviting an address again renews its invitation: one is pending, with a new link.
    const before = home().invitations;
    expect(
      served<Record<string, unknown>>("/rpc/organizations/invitations/create", {
        ...HOME,
        email: "june@example.com",
      }),
    ).toEqual({ url: "https://fixture.example/join/invite-3", emailed: true });
    const renewed = home().invitations;
    expect(renewed.filter((invitation) => invitation.email === "june@example.com")).toHaveLength(1);
    expect(renewed.find((invitation) => invitation.email === "june@example.com")?.id).not.toBe(
      before.find((invitation) => invitation.email === "june@example.com")?.id,
    );

    served("/rpc/organizations/invitations/cancel", { ...HOME, invitationId: "invite-ishaan" });
    expect(home().invitations.map((invitation) => invitation.email)).not.toContain(
      "ishaan@example.com",
    );
    // An invitation that is already gone still answers ok, as on the server.
    expect(
      served<Record<string, unknown>>("/rpc/organizations/invitations/cancel", {
        ...HOME,
        invitationId: "invite-ishaan",
      }),
    ).toEqual({ ok: true });
    // Taking a domain off the list leaves the invitations already sent out; the last one off
    // lets anyone be invited.
    served("/rpc/organizations/members/removeAllowedDomain", { ...HOME, domain: "silent.example" });
    served("/rpc/organizations/members/removeAllowedDomain", { ...HOME, domain: "example.com" });
    expect(home().invitations).toHaveLength(2);
    expect(home().allowedDomains).toEqual([]);
    expect(
      served<InviteResultWire>("/rpc/organizations/invitations/createMany", {
        ...HOME,
        emails: ["outsider@elsewhere.example"],
      }),
    ).toEqual({ failed: [], manual: [] });
  });

  it("pages and filters the audit log as the server does", () => {
    const first = served<PageWire>("/rpc/audit/events", { limit: 2 }, AT_HOME);
    expect(first.events.map((event) => event.id)).toEqual(["audit-3", "audit-2"]);
    expect(first.nextCursor).toBe("audit-2");
    const second = served<PageWire>("/rpc/audit/events", { limit: 2, cursor: "audit-2" }, AT_HOME);
    expect(second.events.map((event) => event.id)).toEqual(["audit-1"]);
    expect(second.nextCursor).toBeNull();
    // An unknown cursor matches nothing.
    expect(served<PageWire>("/rpc/audit/events", { cursor: "audit-missing" }, AT_HOME)).toEqual({
      events: [],
      nextCursor: null,
    });
    // The log belongs to the organization of the selected Space.
    expect(
      served<PageWire>("/rpc/audit/events", {}, { ...AUTH, "x-rakazo-space-id": "space-second" })
        .events,
    ).toHaveLength(1);

    const ids = (input: Record<string, unknown>): string[] =>
      served<PageWire>("/rpc/audit/events", input, AT_HOME).events.map((event) => event.id);
    // Who acted matches exactly, ignoring case; action and outcome match exactly.
    expect(ids({ actorLabel: "aDa" })).toEqual(["audit-3"]);
    expect(ids({ actorLabel: "Ad" })).toEqual([]);
    expect(ids({ action: "tool.call" })).toEqual(["audit-2"]);
    expect(ids({ action: "tool" })).toEqual([]);
    expect(ids({ outcome: "failure" })).toEqual(["audit-1"]);
    // Days are inclusive: from the day's start, to just before the next midnight.
    expect(ids({ from: "2026-12-29T00:00:00.000Z", to: "2026-12-30T00:00:00.000Z" })).toEqual([
      "audit-2",
    ]);
    expect(ids({ from: "2026-12-29T08:15:00.000Z", to: "2026-12-29T08:15:00.000Z" })).toEqual([]);
  });

  it("walks the device's 50-row pages without carrying the cursor into a filtered export", () => {
    control({ pagedAudit: true });
    const path = "/rpc/audit/events";
    const first = served<PageWire>(path, { limit: 50 });
    const second = served<PageWire>(path, { limit: 50, cursor: first.nextCursor });
    expect(first.events).toHaveLength(50);
    expect(second.events).toHaveLength(3);
    expect(second.nextCursor).toBeNull();
    const ids = [...first.events, ...second.events].map((event) => event.id);
    expect(new Set(ids).size).toBe(ids.length);
    expect(
      http("/api/audit-events/export?action=space.created").body.trim().split("\n"),
    ).toHaveLength(50);
  });

  it("exports the filtered log as JSON Lines and records the export", () => {
    const exported = http("/api/audit-events/export?outcome=denied");
    expect(exported.status).toBe(200);
    const lines = exported.body
      .trim()
      .split("\n")
      .map((line) => JSON.parse(line) as EventRow);
    expect(lines).toMatchObject([{ id: "audit-2", action: "tool.call", outcome: "denied" }]);
    // Each line is an event the contract would send.
    expect(
      contractSchema(appContract, "audit.events", "output")?.safeParse({
        events: lines,
        nextCursor: null,
      }).success,
    ).toBe(true);
    // The server records an export, so the list shows it after the share sheet closes.
    expect(served<PageWire>("/rpc/audit/events", { limit: 1 }, AT_HOME).events[0]).toMatchObject({
      action: "audit_log.exported",
    });
    // Only a member of an organization in the selected Space downloads it, with a filter the list accepts.
    expect(http("/api/audit-events/export", {}).status).toBe(401);
    expect(http("/api/audit-events/export?outcome=unknown").status).toBe(400);
    expect(http("/api/audit-events/export?from=yesterday").status).toBe(400);
    // Nothing is paged: a cursor or limit in the link changes nothing.
    expect(
      http("/api/audit-events/export?limit=0&cursor=audit-1").body.trim().split("\n"),
    ).toHaveLength(5);
  });

  it("adds and removes a shared model key without keeping the key", () => {
    const picker = (spaceId: string) => {
      const answer: Answer = { status: 0, body: "", handled: false };
      handleModelsRpc(
        {
          url: "/rpc/models/organizationConnections/available",
          headers: { ...AUTH, "x-rakazo-space-id": spaceId },
        },
        respond(answer),
        "{}",
        {},
      );
      const value = json<{ json: Record<string, unknown> }>(answer).json;
      expect(
        contractSchema(
          appContract,
          "models.organizationConnections.available",
          "output",
        )?.safeParse(value).success,
      ).toBe(true);
      return decodeModels.decodeOrganizationModels(value)?.connections;
    };
    const created = served<ConnectionWire>("/rpc/models/organizationConnections/create", KEY);
    expect(isKeyWrite("/rpc/models/organizationConnections/create")).toBe(true);
    expect(picker("space-fake")).toEqual([created]);
    expect(picker("space-second")).toEqual([]);
    expect(created).toMatchObject({ id: "org-model-1", label: "Team key" });
    expect(served<ConnectionWire[]>("/rpc/models/organizationConnections/list")).toEqual([created]);
    served("/rpc/models/organizationConnections/remove", { id: created.id });
    expect(state().modelConnections).toEqual([]);
    expect(picker("space-fake")).toEqual([]);
    // The request log never holds the key in the clear, and neither does this file's state.
    const writes = JSON.stringify(state().writes);
    expect(writes).not.toContain(KEY.apiKey);
    expect(
      state().writes.find((write) => write.path === "/rpc/models/organizationConnections/create")
        ?.input,
    ).toMatchObject({ apiKey: "***" });
  });

  it("rejects malformed envelopes and invalid input to picker routes before they mutate state", () => {
    const response: Answer = { status: 0, body: "", handled: false };
    for (const body of ["{", "[]", "42", '{"wrong":1}', '{"json":null}', '{"json":{"name":123}}']) {
      handleOrganizationsRpc(
        { url: "/rpc/organizations/create", headers: AUTH },
        respond(response),
        body,
        () => {},
      );
      expect(response.status).toBe(400);
    }
    expect(state().writes).toHaveLength(0);
    // The read routes take no arguments, so they are the ones a malformed envelope slips past.
    const reads: [string, (body: string) => boolean][] = [
      [
        "/rpc/organizations/list",
        (body: string): boolean =>
          handleOrganizationsRpc(
            { url: "/rpc/organizations/list", headers: AUTH },
            respond(response),
            body,
            () => {},
          ),
      ],
      [
        "/rpc/audit/events",
        (body: string): boolean =>
          handleOrganizationsRpc(
            { url: "/rpc/audit/events", headers: AT_HOME },
            respond(response),
            body,
            () => {},
          ),
      ],
      [
        "/rpc/models/list",
        (body: string): boolean =>
          handleModelsRpc(
            { url: "/rpc/models/list", headers: AT_HOME },
            respond(response),
            body,
            {},
          ),
      ],
      [
        "/rpc/models/organizationConnections/available",
        (body: string): boolean =>
          handleModelsRpc(
            { url: "/rpc/models/organizationConnections/available", headers: AT_HOME },
            respond(response),
            body,
            {},
          ),
      ],
    ];
    for (const [url, call] of reads) {
      const logged = state().writes.length;
      for (const body of ["[]", "42", '{"wrong":1}']) {
        expect(call(body), `${url} ${body}`).toBe(true);
        expect(response.status, `${url} ${body}`).toBe(400);
        expect(json<Record<string, unknown>>(response).json).toMatchObject({
          code: "BAD_REQUEST",
          status: 400,
        });
      }
      // A malformed envelope never reaches a handler.
      expect(state().writes).toHaveLength(logged);
      // An empty envelope is still the no-argument read.
      call("{}");
      expect(response.status, `${url} {}`).toBe(200);
    }
    // Only the two organization reads answered; nothing was written.
    expect(state().writes.map((row) => row.path)).toEqual([
      "/rpc/organizations/list",
      "/rpc/audit/events",
    ]);
    for (const url of [
      "/rpc/models/list",
      "/rpc/models/organizationConnections/available",
      "/rpc/models/organizationConnections/select",
    ]) {
      handleModelsRpc({ url, headers: AT_HOME }, respond(response), '{"json":{"id":12}}', {});
      expect(response.status).toBe(400);
      expect(json<Record<string, unknown>>(response).json).toMatchObject({
        code: "BAD_REQUEST",
        status: 400,
      });
    }
  });

  it("selects and clears a shared model per Space without reusing an id", () => {
    const select = "/rpc/models/organizationConnections/select";
    const call = (url: string, input: Record<string, unknown>, spaceId: string): Answer => {
      const answer: Answer = { status: 0, body: "", handled: false };
      handleModelsRpc(
        { url, headers: { ...AUTH, "x-rakazo-space-id": spaceId } },
        respond(answer),
        JSON.stringify({ json: input }),
        {},
      );
      return answer;
    };
    const available = (
      spaceId: string,
    ): { selectedId: string | null; connections: { id: string }[] } =>
      json<{ json: { selectedId: string | null; connections: { id: string }[] } }>(
        call("/rpc/models/organizationConnections/available", {}, spaceId),
      ).json;
    const first = served<ConnectionWire>("/rpc/models/organizationConnections/create", KEY);
    const second = served<ConnectionWire>(
      "/rpc/models/organizationConnections/create",
      { ...KEY, label: "Second key" },
      { ...AUTH, "x-rakazo-space-id": "space-second" },
    );
    expect(call(select, { id: first.id }, "space-fake").status).toBe(200);
    expect(call(select, { id: second.id }, "space-second").status).toBe(200);
    expect(available("space-fake").selectedId).toBe(first.id);
    expect(available("space-second").selectedId).toBe(second.id);
    // A connection of another Space is unknown here; a changed selection is a conflict.
    expect(call(select, { id: second.id }, "space-fake").status).toBe(404);
    expect(call(select, { id: first.id, expectedId: second.id }, "space-fake").status).toBe(409);
    expect(available("space-fake").selectedId).toBe(first.id);
    // Null takes the selection off without touching the list, and only for this Space.
    expect(call(select, { id: null, expectedId: first.id }, "space-fake").status).toBe(200);
    expect(available("space-fake").selectedId).toBeNull();
    expect(available("space-fake").connections.map((row) => row.id)).toEqual([first.id]);
    expect(available("space-second").selectedId).toBe(second.id);
    // Removing the selected key leaves nothing selected.
    expect(call(select, { id: second.id }, "space-second").status).toBe(200);
    served(
      "/rpc/models/organizationConnections/remove",
      { id: second.id },
      { ...AUTH, "x-rakazo-space-id": "space-second" },
    );
    expect(available("space-second").selectedId).toBeNull();
    // A partial organization reset keeps the rows another suite created and never repeats an id.
    resetOrganizationsFixture();
    expect(available("space-fake").connections.map((row) => row.id)).toEqual([first.id]);
    const third = served<ConnectionWire>("/rpc/models/organizationConnections/create", {
      ...KEY,
      label: "Third key",
    });
    expect([first.id, second.id]).not.toContain(third.id);
    resetModelsFixture({});
    expect(available("space-fake").connections).toEqual([]);
  });

  it("publishes organization signals for changes and hides a paused Space's inventory", () => {
    const events: string[] = [];
    const response: Answer = { status: 0, body: "", handled: false };
    const publish = (name: string) => events.push(name);
    handleOrganizationsSpike(
      { url: "/__organizationControl", headers: AUTH },
      respond(response),
      JSON.stringify({ pausedSpaceId: "space-fake" }),
      publish,
    );
    expect(events).toEqual(["organizations"]);
    expect(rpc("/rpc/organizations/integrations", {}, AT_HOME).status).toBe(403);
    const list = served<ListWire>("/rpc/organizations/list");
    expect(list.organizations[0]?.pausedSpaceIds).toEqual(["space-fake"]);
  });

  it("passes a scripted refusal through and reports what another device changed", () => {
    control({
      failNext: { status: 500, code: "INTERNAL_SERVER_ERROR", message: "Scripted failure" },
    });
    expect(refused("/rpc/organizations/list", {}, 500).json).toMatchObject({
      code: "INTERNAL_SERVER_ERROR",
    });
    // One refusal only: the next read answers again.
    served<ListWire>("/rpc/organizations/list");

    control({
      storeCancelRequired: true,
      addMember: { ...HOME, userId: "user-new", name: "New", email: "new@example.com" },
    });
    expect(served<Record<string, unknown>>("/rpc/billing/status").storeCancelRequired).toBe(true);
    expect(home().members.map((member) => member.userId)).toContain("user-new");
    expect(
      served<ListWire>("/rpc/organizations/list").organizations.find((org) => org.id === "org-home")
        ?.memberCount,
    ).toBe(3);
  });
});
