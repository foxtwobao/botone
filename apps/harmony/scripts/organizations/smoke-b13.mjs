// Called from smoke.mjs with Settings open on the first fixture Space. Returns there without
// resetting chat, computer or model state. Never choose a share target on an acceptance device.
import { readFileSync } from "node:fs";

const catalogs = ["en", "zh-CN", "zh-TW"].map((locale) =>
  JSON.parse(
    readFileSync(
      new URL(`../../entry/src/main/resources/rawfile/i18n/${locale}.json`, import.meta.url),
      "utf8",
    ),
  ),
);
const labels = (id) => catalogs.map((catalog) => catalog[id] ?? id);

export function createB13SmokeSteps({
  center,
  dumpNodes,
  fixture,
  sh,
  shot,
  sleep,
  step,
  tap,
  tapExact,
  typeAt,
  waitFor,
}) {
  const state = () => JSON.parse(fixture("/__organizationState"));
  const control = (input) => fixture("/__organizationControl", input);
  const home = (snapshot) => snapshot.rosters["org-home"];
  const wait = (id) => waitFor(`B13 ${id}`, labels(id));
  const press = (id) => tapExact(...labels(id));
  const back = () => {
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(600);
  };
  const enter = () => {
    sh('hdc shell "uitest uiInput keyEvent 2054"');
    sleep(600);
  };
  const verify = (label, predicate) => {
    const deadline = Date.now() + 12000;
    do {
      const current = state();
      if (predicate(current)) return current;
      sleep(250);
    } while (Date.now() < deadline);
    throw new Error(`B13: fixture did not confirm ${label}`);
  };
  const visible = (node) => node.bounds[1] > 235 && node.bounds[3] < 2010;
  const scrollTo = (id, attempts = 12) => {
    const values = labels(id);
    for (let i = 0; i < attempts; i++) {
      const match = dumpNodes().find((node) => values.includes(node.text) && visible(node));
      if (match) return match;
      sh("hdc shell uitest uiInput swipe 540 1500 540 650 350");
      sleep(450);
    }
    throw new Error(`B13: could not scroll to ${id}`);
  };
  const reveal = (id, attempts) => tap(...center(scrollTo(id, attempts).bounds));
  const inputs = () =>
    dumpNodes()
      .filter((node) => node.input)
      .sort((a, b) => a.bounds[1] - b.bounds[1]);
  const field = (index) => {
    const hit = inputs().at(index);
    if (!hit || !visible(hit)) throw new Error(`B13: missing input ${index}`);
    return center(hit.bounds);
  };
  const beside = (id, predicate) => {
    const y = center(scrollTo(id).bounds)[1];
    const hit = dumpNodes().find(
      (node) => predicate(node) && Math.abs(center(node.bounds)[1] - y) < 90,
    );
    if (!hit) throw new Error(`B13: missing action beside ${id}`);
    tap(...center(hit.bounds));
  };
  const actions = (id) => beside(id, (node) => node.text === "⋯");
  const settings = () => {
    const archived = wait("Archived");
    tap(archived.bounds[2] + 80, center(archived.bounds)[1]);
    wait("Settings");
  };
  const open = (name) => {
    press(name);
    press("Organization settings");
    wait("Activity log");
  };
  const returnToOrganization = () => {
    back();
    wait("Activity log");
  };

  return {
    runBasicOrganizationFlow() {
      step("organization settings and policy", () => {
        control({ reset: true });
        open("Fake Organization");
        beside("Allow new guests", (node) => node.toggle);
        verify("guest policy disabled", (s) => !s.organizations[0].policy.allowGuests);
        shot("organization-policies");
      });
      step("organization invitations, roles and guest search", () => {
        press("Members");
        wait("Filter members");
        typeAt(...field(0), "june@example.com,kai@silent.example,other@outside.example");
        enter();
        wait("Could not invite the remaining addresses");
        wait("Share unsent links from Invited");
        press("OK");
        verify("two new invitations", (s) => home(s).invitations.length === 3);
        actions("grace@example.com");
        press("Make member");
        verify("changed role", (s) =>
          home(s).members.some((m) => m.email === "grace@example.com" && m.role === "member"),
        );
        actions("ishaan@example.com");
        press("Cancel invitation");
        verify(
          "canceled invitation",
          (s) => !home(s).invitations.some((row) => row.id === "invite-ishaan"),
        );
        returnToOrganization();
        press("Members");
        wait("Filter members");
        press("Filter members");
        press("Guest");
        typeAt(...field(1), "henry@other.example");
        enter();
        wait("henry@other.example");
        if (dumpNodes().some((row) => row.text === "grace@example.com"))
          throw new Error("B13: guest filter did not narrow the roster");
        shot("organization-guests");
        returnToOrganization();
      });
      step("organization monthly budget and allowed domains", () => {
        press("Members");
        wait("Filter members");
        typeAt(...field(1), "grace@example.com");
        enter();
        reveal("Edit budget");
        scrollTo("Remove budget");
        const budget = inputs().find(
          (node) =>
            visible(node) &&
            !node.text.includes("Grace") &&
            node.bounds[1] > center(wait("Usage this month (UTC)").bounds)[1],
        );
        if (!budget) throw new Error("B13: no budget editor");
        typeAt(...center(budget.bounds), "12.50");
        enter();
        reveal("Save budget");
        verify("budget in cents", (s) =>
          home(s).members.some(
            (m) => m.email === "grace@example.com" && m.monthlyUsage?.budgetCents === 1250,
          ),
        );
        scrollTo("Add domain");
        typeAt(...field(-1), "new.example");
        enter();
        verify("allowed domain", (s) => home(s).allowedDomains.includes("new.example"));
        actions("new.example");
        press("Remove");
        verify("removed domain", (s) => !home(s).allowedDomains.includes("new.example"));
        shot("organization-usage");
        returnToOrganization();
      });
      step("organization shared model and read-only inventory", () => {
        press("Models");
        press("Add model");
        press("Provider");
        press("Fake Maker");
        typeAt(...field(0), "fake-model");
        enter();
        typeAt(...field(1), "Shared probe");
        enter();
        typeAt(...field(2), "fixture-only");
        enter();
        press("Add");
        verify("created a shared model", (s) => s.modelConnections[0]?.label === "Shared probe");
        wait("Shared probe");
        shot("organization-models");
        actions("Shared probe");
        press("Remove");
        wait("Shared probe");
        press("Remove");
        verify("removed a shared model", (s) => !s.modelConnections.length);
        returnToOrganization();
        press("Integrations");
        wait("Gmail");
        wait("MCP servers");
        shot("organization-integrations");
        returnToOrganization();
      });
      step("audit filter, cursor paging and filter reset", () => {
        control({ pagedAudit: true });
        press("Activity log");
        wait("organization.rename");
        press("Filters");
        wait("Outcome");
        typeAt(...field(0), "Alpha");
        enter();
        press("Outcome");
        press("Denied");
        reveal("Apply");
        verify("audit filter", (s) =>
          s.writes.some(
            ({ path, input }) =>
              path === "/rpc/audit/events" &&
              input.actorLabel === "Alpha" &&
              input.outcome === "denied",
          ),
        );
        wait("tool.call");
        wait("Export");
        press("Export");
        sleep(800);
        shot("organization-audit-filtered");
        press("Edit filters");
        reveal("Clear");
        wait("organization.rename");
        reveal("Older events", 48);
        verify("cursor", (s) =>
          s.writes.some(
            ({ path, input }) =>
              path === "/rpc/audit/events" &&
              input.cursor &&
              !input.actorLabel &&
              input.limit === 50,
          ),
        );
        wait("Newer events");
        shot("organization-audit-older");
        press("Newer events");
        wait("organization.rename");
        returnToOrganization();
        back();
      });
      step("switch, create, rename and delete with store reminder and Space fallback", () => {
        press("Fake Organization");
        press("Second Org");
        wait("Second Space");
        settings();
        press("Second Org");
        press("New organization");
        wait("Create organization");
        typeAt(...field(0), "Probe");
        enter();
        wait("Probe Space");
        settings();
        open("Probe");
        const name = inputs()[0];
        if (!name) throw new Error("B13: no organization name");
        typeAt(name.bounds[2] - 24, center(name.bounds)[1], " Labs");
        enter();
        verify("rename", (s) => s.organizations.some((org) => org.name === "Probe Labs"));
        control({ storeCancelRequired: true });
        reveal("Delete organization");
        scrollTo("Your App Store subscription keeps billing until you cancel it in the App Store.");
        shot("organization-delete");
        typeAt(...field(-1), "Probe Labs");
        enter();
        reveal("Delete");
        verify(
          "deleted and returned to first organization",
          (s) => s.organizations.length === 2 && s.activeOrganizationId === "org-home",
        );
        wait("Ada’s Space");
        control({ reset: true });
        settings();
        wait("Fake Organization");
      });
    },
  };
}
