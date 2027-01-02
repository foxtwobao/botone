import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { appContract } from "@rakazo/contracts/app-contract";
import {
  nextAwayModeForModeChange as coreAwayMode,
  approvalRuleChoices as coreChoices,
  approvalRuleEffectChoices as coreEffects,
  withSavedApprovalRule as coreMerge,
} from "@rakazo/core";
import { deferred } from "@rakazo/core/test-async";
import { afterAll, describe, expect, it } from "vitest";
import type {
  ApprovalRuleView,
  AutoReviewView,
} from "../entry/src/main/ets/contract/decode-approvals.ets";
import type * as controllerPort from "../entry/src/main/ets/features/approvals/approval-controller.ets";
import type {
  ApprovalLoad,
  ApprovalTransport,
} from "../entry/src/main/ets/features/approvals/approval-controller.ets";
import type * as rulesPort from "../entry/src/main/ets/features/approvals/approval-rules.ets";
import type * as mcpPort from "../entry/src/main/ets/features/approvals/mcp-approval-controller.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const source = path.join(appRoot, "entry/src/main/ets/features/approvals");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-approvals-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));
for (const name of [
  "approval-rules",
  "approval-controller",
  "mcp-approval-controller",
  "mcp-oauth-controller",
]) {
  writeFileSync(
    path.join(outDir, `${name}.ts`),
    readFileSync(path.join(source, `${name}.ets`), "utf8")
      .replace("../../contract/approval-catalog.generated", "./approval-catalog.generated.ts")
      .replace("import { t } from '../../i18n/i18n';", "const t = (id: string): string => id;")
      .replace("from './approval-rules'", "from './approval-rules.ts'"),
  );
}
writeFileSync(
  path.join(outDir, "approval-catalog.generated.ts"),
  readFileSync(
    path.join(appRoot, "entry/src/main/ets/contract/approval-catalog.generated.ets"),
    "utf8",
  ),
);
const rules = (await import(
  pathToFileURL(path.join(outDir, "approval-rules.ts")).href
)) as typeof rulesPort;
const { ApprovalController } = (await import(
  pathToFileURL(path.join(outDir, "approval-controller.ts")).href
)) as typeof controllerPort;
const { McpApprovalController, mcpAssignmentInput, mcpOAuthBeginInput } = (await import(
  pathToFileURL(path.join(outDir, "mcp-approval-controller.ts")).href
)) as typeof mcpPort;
const oauthPort = (await import(
  pathToFileURL(path.join(outDir, "mcp-oauth-controller.ts")).href
)) as typeof import("../entry/src/main/ets/features/approvals/mcp-oauth-controller.ets");

const stamp = "2026-12-27T00:00:00.000Z";
const rule = (
  id: string,
  effect: string,
  matchValue: string,
  matchKind = "tool",
): ApprovalRuleView => ({
  id,
  effect,
  matchKind,
  matchValue,
  createdAt: stamp,
});
const settings = (mode = "ask"): AutoReviewView => ({
  mode,
  enabled: true,
  checkerAvailable: true,
  skipApprovals: false,
});

describe("Harmony approval rule ports", () => {
  it("groups counts in effect order and dims only effects the mode makes inapplicable", () => {
    const groups = rules.approvalRuleGroups([
      rule("1", "deny", "send_email"),
      rule("2", "always_allow", "shell"),
      rule("3", "require_approval", "write_file"),
      rule("4", "deny", "example.com", "site"),
    ]);
    expect(groups.map((group) => [group.effect, group.rules.length])).toEqual([
      ["always_allow", 1],
      ["require_approval", 1],
      ["deny", 2],
    ]);
    expect(rules.approvalRuleApplies("never", "deny")).toBe(true);
    expect(rules.approvalRuleApplies("never", "always_allow")).toBe(false);
    expect(rules.approvalRuleApplies("never", "always_allow", "ask")).toBe(true);
    expect(rules.approvalRuleApplies("ask", "always_allow")).toBe(true);
    expect(rules.approvalRuleApplies(null, "require_approval")).toBe(true);
  });

  it("keeps the same unattended approval mode as core across direct mode changes", () => {
    const modes = ["ask", "auto", "never"] as const;
    for (const current of modes) {
      for (const awayMode of [...modes, undefined]) {
        for (const next of modes) {
          const before = { ...settings(current), awayMode };
          expect(rules.nextAwayModeForModeChange(before, next)).toBe(
            coreAwayMode(current, awayMode, next, before.checkerAvailable),
          );
        }
      }
    }
  });

  it("keeps explicit-approval tools out of Always allow and old categories removable only", () => {
    expect(rules.approvalRuleEffectChoices(rule("1", "deny", "suggest_approval_rule"))).toEqual([
      "require_approval",
      "deny",
    ]);
    expect(rules.approvalRuleEffectChoices(rule("2", "deny", "legacy", "category"))).toEqual([]);
    expect(rules.approvalRuleEffectChoices(rule("3", "deny", "shell"))).toEqual([
      "always_allow",
      "require_approval",
      "deny",
    ]);
  });

  it("matches the shared built-in picker and searches labels or structured values", () => {
    const existing = [rule("1", "deny", "shell"), rule("2", "deny", "git push", "command")];
    const actual = rules.approvalRuleChoices(existing);
    expect(actual).toEqual(coreChoices(existing));
    for (const choice of actual.filter((choice) => choice.matchKind === "command")) {
      const command = rule("3", "deny", choice.matchValue, "command");
      expect(rules.approvalRuleEffectChoices(command)).toEqual(coreEffects(command));
      expect(rules.approvalRuleTitle(command)).toBe(`Shell · ${choice.matchValue}`);
    }
    expect(actual.some((choice) => choice.matchValue === "shell")).toBe(false);
    expect(
      rules.searchApprovalRuleChoices(actual, "write file").map((choice) => choice.matchValue),
    ).toEqual(["write_file"]);
    expect(
      rules
        .searchApprovalRuleChoices(actual, "write_")
        .some((choice) => choice.matchValue === "write_file"),
    ).toBe(true);
    expect(rules.searchApprovalRuleChoices(actual, "no-such-tool")).toEqual([]);
  });

  it("creates an Always ask payload accepted by the real RPC schema", () => {
    const schema = appContract.approvalRules.set["~orpc"].inputSchema!;
    const choice = rules
      .approvalRuleChoices([])
      .find((entry) => entry.matchValue === "write_file")!;
    const payload = rules.newApprovalRuleInput("space", choice);
    expect(schema.safeParse(payload).success).toBe(true);
    expect(payload).toEqual({
      scope: "space",
      effect: "require_approval",
      matchKind: "tool",
      matchValue: "write_file",
    });
    expect(schema.safeParse({ ...payload, matchKind: "category" }).success).toBe(false);
    expect(schema.safeParse({ ...payload, effect: "sometimes" }).success).toBe(false);
  });

  it("merges a saved rule like core without keeping a case-variant duplicate", () => {
    const current = [rule("1", "deny", "SHELL"), rule("2", "deny", "send_email")];
    const saved = rule("3", "always_allow", "shell");
    expect(rules.withSavedApprovalRule(current, saved)).toEqual(coreMerge(current, saved));
    expect(rules.approvalRuleTitle(rule("4", "deny", "*", "site"))).toBe("Every site");
  });
});

describe("Harmony approval controller", () => {
  function transport(loaded: ApprovalLoad) {
    return {
      load: async () => loaded,
      setMode: async (_scope: string, _space: string, mode: string) => settings(mode),
      setRule: async (
        _scope: string,
        _space: string,
        effect: string,
        matchKind: string,
        matchValue: string,
      ) => rule("saved", effect, matchValue, matchKind),
      removeRule: async () => {},
    } satisfies ApprovalTransport;
  }

  it("does not let an older write response cover a newer optimistic edit", async () => {
    const first = deferred<ApprovalRuleView>();
    const second = deferred<ApprovalRuleView>();
    const secondStarted = deferred<void>();
    let writes = 0;
    const base = transport({
      settings: settings(),
      rules: [rule("shell", "require_approval", "shell")],
      followingAccount: false,
    });
    base.setRule = (_scope, _space, _effect) => {
      writes += 1;
      if (writes === 1) return first.promise;
      secondStarted.resolve();
      return second.promise;
    };
    const controller = new ApprovalController(base);
    await controller.load();
    const original = controller.snapshot().rules![0];
    const slow = controller.changeRule(original, "always_allow");
    const fast = controller.changeRule(original, "deny");
    expect(controller.snapshot().rules![0].effect).toBe("deny");
    first.resolve(rule("shell", "always_allow", "shell"));
    await secondStarted.promise;
    expect(controller.snapshot().rules![0].effect).toBe("deny");
    second.resolve(rule("shell", "deny", "shell"));
    expect(await slow).toBe(true);
    expect(await fast).toBe(true);
    expect(controller.snapshot().rules).toEqual([rule("shell", "deny", "shell")]);
    expect(controller.snapshot().saving).toBe(false);
  });

  it("rolls a failed mode save back and keeps the list usable", async () => {
    const base = transport({
      settings: settings(),
      rules: [rule("1", "deny", "shell")],
      followingAccount: false,
    });
    base.setMode = async () => {
      throw new Error("fixture refused mode");
    };
    const controller = new ApprovalController(base);
    await controller.load();
    expect(await controller.setMode("never")).toBe(false);
    expect(controller.snapshot().settings?.mode).toBe("ask");
    expect(controller.snapshot().rules).toHaveLength(1);
    expect(controller.snapshot().error).toBe("fixture refused mode");
  });

  it("fences a late account load after configuring a Space", async () => {
    const account = deferred<ApprovalLoad>();
    const base = transport({ settings: settings(), rules: [], followingAccount: false });
    base.load = (scope) =>
      scope === "account"
        ? account.promise
        : Promise.resolve({
            settings: settings("auto"),
            rules: [rule("space", "deny", "example.com", "site")],
            followingAccount: false,
          });
    const controller = new ApprovalController(base);
    const loading = controller.load();
    controller.configure("space", "space-fake");
    await controller.load();
    account.resolve({ settings: settings("never"), rules: [], followingAccount: false });
    await loading;
    expect(controller.snapshot().settings?.mode).toBe("auto");
    expect(controller.snapshot().rules?.[0].id).toBe("space");
  });
});

describe("Harmony MCP assignment decisions", () => {
  it("builds schema-valid decision and OAuth payloads", () => {
    const approve = appContract.mcp.assignments.approve["~orpc"].inputSchema!;
    const dismiss = appContract.mcp.assignments.dismiss["~orpc"].inputSchema!;
    const input = mcpAssignmentInput("bot-1", "server-1", "thread-1", "message-1");
    expect(approve.safeParse(input).success).toBe(true);
    expect(dismiss.safeParse(input).success).toBe(true);
    expect(approve.safeParse({ serverId: "server-1" }).success).toBe(false);
    const begin = appContract.mcp.oauth.begin["~orpc"].inputSchema!;
    expect(
      begin.safeParse(
        mcpOAuthBeginInput("bot-1", "server-1", "thread-1", "message-1", "https://example.com/mcp"),
      ).success,
    ).toBe(true);
  });

  it("prevents duplicate submits, preserves a failure for retry, and prefers server terminal state", async () => {
    const pending = deferred<void>();
    let calls = 0;
    const controller = new McpApprovalController(async () => {
      calls += 1;
      if (calls === 1) return pending.promise;
      throw new Error("fixture refused MCP");
    });
    const input = mcpAssignmentInput("bot-1", "server-1", "", "");
    const first = controller.submit("approve", input);
    expect(await controller.submit("dismiss", input)).toBe(false);
    expect(calls).toBe(1);
    pending.resolve();
    expect(await first).toBe(true);
    expect(controller.status("pending")).toBe("connected");
    expect(controller.status("dismissed")).toBe("dismissed");

    const retry = new McpApprovalController(async () => {
      throw new Error("try again");
    });
    expect(await retry.submit("approve", input)).toBe(false);
    expect(retry.status("pending")).toBe("pending");
    expect(retry.snapshot().error).toBe("try again");
    expect(retry.snapshot().pending).toBe(false);
  });

  it("fences a late assignment response after the card is cancelled", async () => {
    const response = deferred<void>();
    const controller = new McpApprovalController(() => response.promise);
    const saving = controller.submit("approve", mcpAssignmentInput("bot-1", "server-1", "", ""));
    controller.cancel();
    response.resolve();
    expect(await saving).toBe(false);
    expect(controller.status("pending")).toBe("pending");
    expect(controller.snapshot().pending).toBe(false);
  });

  it("restores Connect when a server terminal card becomes pending again", async () => {
    const controller = new McpApprovalController(async () => {});
    await controller.submit("approve", mcpAssignmentInput("bot-1", "server-1", "", ""));
    expect(controller.status("pending")).toBe("connected");
    controller.sync("pending");
    expect(controller.status("pending")).toBe("pending");
    expect(controller.snapshot().pending).toBe(false);
  });
});

const rawOauthServer = (manageable = true, revision = 1) => ({
  id: "server-1",
  slug: "example",
  name: "Example",
  description: "Fixture",
  transport: "streamable_http",
  endpoint: "https://example.com/mcp",
  headerKeys: ["Authorization"],
  enabled: true,
  verbatimResults: false,
  oauthClientId: null,
  oauthAuthorizationServer: "https://example.com/oauth",
  oauthRedirectUri: "https://app.example.com/oauth/callback",
  revision,
  manageable,
});

describe("Harmony MCP OAuth setup and browser lifecycle", () => {
  const beginInput = () =>
    mcpOAuthBeginInput("bot-1", "server-1", "thread-1", "message-1", "https://example.com/mcp");

  it("builds a schema-valid client update and keeps unmanageable servers read-only", () => {
    const server = oauthPort.decodeMcpServer(rawOauthServer())!;
    const update = oauthPort.mcpOAuthClientUpdateInput(server, {
      clientId: " client-1 ",
      clientSecret: "secret",
      scope: "read write",
      authorizationParams: "prompt=consent",
    });
    expect(appContract.mcp.servers.update["~orpc"].inputSchema!.safeParse(update).success).toBe(
      true,
    );
    expect(update).toMatchObject({
      id: "server-1",
      expectedRevision: 1,
      config: {
        endpoint: "https://example.com/mcp",
        headers: { Authorization: "" },
        oauthClient: {
          clientId: "client-1",
          clientSecret: "secret",
          scope: "read write",
          authorizationParams: "prompt=consent",
        },
      },
    });
    const error = { code: "MCP_OAUTH_CLIENT_REQUIRED" };
    expect(oauthPort.mcpApprovalSetup(error, server.id, server.endpoint, [server]).server).toEqual(
      server,
    );
    const readOnly = oauthPort.decodeMcpServer(rawOauthServer(false))!;
    expect(oauthPort.mcpApprovalSetup(error, server.id, server.endpoint, [readOnly])).toEqual({
      server: null,
      readOnly: true,
    });
  });

  it("completes a valid callback, maps denial, and rejects a bad state without completing", async () => {
    const calls: Array<{ procedure: string; input: Record<string, Object> }> = [];
    let approvals = 0;
    const controller = new oauthPort.McpOAuthController(
      async (procedure, input) => {
        calls.push({ procedure, input });
        if (procedure === "mcp/oauth/begin") {
          return {
            status: "authorization_required",
            sessionId: "session-1",
            authorizationUrl: "https://example.com/authorize",
          };
        }
        return { ok: true };
      },
      async () => {
        approvals += 1;
        return true;
      },
      async () => ({ server: null, readOnly: false }),
    );
    expect(await controller.begin(beginInput())).toBe(true);
    expect(controller.snapshot().open).toBe(true);
    expect(await controller.callback("code-1", "session-1", "", "")).toBe(true);
    expect(approvals).toBe(1);
    expect(calls.map((call) => call.procedure)).toEqual(["mcp/oauth/begin", "mcp/oauth/complete"]);

    await controller.begin(beginInput());
    expect(await controller.callback("", "session-1", "access_denied", "")).toBe(false);
    expect(controller.snapshot().error).toBe(oauthPort.MCP_OAUTH_DENIED);
    expect(calls.filter((call) => call.procedure === "mcp/oauth/complete")).toHaveLength(1);

    await controller.begin(beginInput());
    const before = calls.length;
    expect(await controller.callback("code-1", "wrong-state", "", "")).toBe(false);
    expect(controller.snapshot().error).toBe(oauthPort.MCP_OAUTH_INVALID);
    expect(calls).toHaveLength(before);
    expect(approvals).toBe(1);
  });

  it("cancels an in-flight begin and ignores its late callback", async () => {
    const started = deferred<{ status: string; sessionId: string; authorizationUrl: string }>();
    let completions = 0;
    let approvals = 0;
    const controller = new oauthPort.McpOAuthController(
      async (procedure) => {
        if (procedure === "mcp/oauth/begin") return started.promise;
        completions += 1;
        return { ok: true };
      },
      async () => {
        approvals += 1;
        return true;
      },
      async () => ({ server: null, readOnly: false }),
    );
    const beginning = controller.begin(beginInput());
    controller.cancel();
    started.resolve({
      status: "authorization_required",
      sessionId: "session-1",
      authorizationUrl: "https://example.com/authorize",
    });
    expect(await beginning).toBe(false);
    expect(controller.snapshot().open).toBe(false);
    expect(await controller.callback("late-code", "session-1", "", "")).toBe(false);
    expect(completions).toBe(0);
    expect(approvals).toBe(0);
  });

  it("opens client setup for the required error and retries OAuth after saving", async () => {
    const server = oauthPort.decodeMcpServer(rawOauthServer())!;
    const update = oauthPort.mcpOAuthClientUpdateInput(server, {
      clientId: "client-1",
      clientSecret: "",
      scope: "read",
      authorizationParams: "",
    });
    const procedures: string[] = [];
    const controller = new oauthPort.McpOAuthController(
      async (procedure) => {
        procedures.push(procedure);
        if (procedure === "mcp/servers/update") return rawOauthServer(true, 2);
        if (
          procedure === "mcp/oauth/begin" &&
          procedures.filter((item) => item === procedure).length === 1
        ) {
          throw Object.assign(new Error("Register an OAuth client"), {
            code: "MCP_OAUTH_CLIENT_REQUIRED",
          });
        }
        return {
          status: "authorization_required",
          sessionId: "session-2",
          authorizationUrl: "https://example.com/authorize",
        };
      },
      async () => true,
      async (error) => oauthPort.mcpApprovalSetup(error, server.id, server.endpoint, [server]),
    );
    expect(await controller.begin(beginInput())).toBe(false);
    expect(controller.snapshot().setup).toEqual(server);
    expect(await controller.saveAndBegin(update, beginInput())).toBe(true);
    expect(controller.snapshot().open).toBe(true);
    expect(controller.snapshot().setup?.revision).toBe(2);
    expect(procedures).toEqual(["mcp/oauth/begin", "mcp/servers/update", "mcp/oauth/begin"]);
  });

  it("keeps authorization_not_requested approving in the B03 approval flow", async () => {
    let approvals = 0;
    const controller = new oauthPort.McpOAuthController(
      async () => ({ status: "authorization_not_requested" }),
      async () => {
        approvals += 1;
        return true;
      },
      async () => ({ server: null, readOnly: false }),
    );
    expect(await controller.begin(beginInput())).toBe(true);
    expect(approvals).toBe(1);
    expect(controller.snapshot().error).toBe("");
  });

  it("rejects authorization_not_requested after app_connect client setup without completing the card", async () => {
    const server = oauthPort.decodeMcpServer(rawOauthServer())!;
    const update = oauthPort.mcpOAuthClientUpdateInput(server, {
      clientId: "client-1",
      clientSecret: "",
      scope: "read",
      authorizationParams: "",
    });
    let status = "authorization_not_requested";
    let approvals = 0;
    const controller = new oauthPort.McpOAuthController(
      async (procedure) =>
        procedure === "mcp/servers/update" ? rawOauthServer(true, 2) : { status },
      async () => {
        approvals += 1;
        return true;
      },
      async () => ({ server: null, readOnly: false }),
    );
    expect(await controller.saveAndBegin(update, beginInput(), "error")).toBe(false);
    expect(controller.snapshot().error).toBe(oauthPort.MCP_OAUTH_NOT_REQUESTED);
    expect(controller.snapshot().setup?.revision).toBe(2);
    expect(approvals).toBe(0);

    status = "already_connected";
    expect(await controller.saveAndBegin(update, beginInput(), "error")).toBe(true);
    expect(approvals).toBe(1);
  });
});
