import type { ThinkingLevel } from "@rakazo/contracts";
import { isModelAccountConnectLink } from "@rakazo/contracts";
import {
  parseAccountModelLimits as coreParseLimits,
  accountModelThinkingLevel as coreThinkingLevel,
  resolveAccountNavigation,
} from "@rakazo/core";
import { describe, expect, it } from "vitest";
import type { ModelCredentialView } from "../entry/src/main/ets/contract/decode-models.ets";
import type { ModelAccountConfigView } from "../entry/src/main/ets/features/models/account/model-account-protocol.ets";
import { protocol, rules } from "./model-account-port-loader";

const ordinary: ModelAccountConfigView = { enabled: false };
const accountOnly: ModelAccountConfigView = { enabled: true, modelAccountOnly: true };
const connected = {
  enabled: true,
  connected: true,
  credentialId: "external-fake-account",
  linked: true,
  apiProtocol: "chat-completions",
};

const credential: ModelCredentialView = {
  id: "external-fake-account",
  provider: "openai-compatible",
  label: "Model account",
  hasKey: true,
  modelId: "managed-a",
  enabledModelIds: ["managed-a", "managed-b"],
  modelLabels: { "managed-a": "Managed Alpha", "managed-b": "Managed Beta" },
  reasoning: true,
  contextWindow: 100_000,
  maxTokens: 8_000,
};

describe("model-account route policy", () => {
  it("covers loading, failure, redirect and children without dropping the old route Space", () => {
    expect(rules.modelAccountRouteGuard(false, false, null, "")).toEqual({ kind: "children" });
    expect(rules.modelAccountRouteGuard(true, false, null, "")).toEqual({ kind: "loading" });
    expect(rules.modelAccountRouteGuard(true, true, null, "")).toEqual({ kind: "failed" });
    expect(rules.modelAccountRouteGuard(true, false, accountOnly, "space-fake")).toEqual({
      kind: "redirect",
      spaceId: "space-fake",
    });
    expect(rules.modelAccountRouteGuard(true, false, ordinary, "space-fake")).toEqual({
      kind: "children",
    });
    // Cached policy remains usable when revalidation fails.
    expect(rules.modelAccountRouteGuard(true, true, ordinary, "")).toEqual({ kind: "children" });
    expect(
      rules.modelAccountGuardSpaceId(undefined, { scope: "space", spaceId: "request-space" }),
    ).toBe("request-space");
    expect(
      rules.modelAccountGuardSpaceId("explicit", { scope: "space", spaceId: "request-space" }),
    ).toBe("explicit");
    expect(
      rules.modelAccountGuardSpaceId(undefined, { scope: "account", spaceId: "ignored" }),
    ).toBe("");
  });

  it("provides B17 all four signed-in route combinations plus ordinary-deployment fallback", () => {
    expect(rules.signedInRoute(false, false, true)).toEqual({ path: "inbox" });
    expect(rules.signedInRoute(true, false, true)).toEqual({ path: "signupSurvey" });
    expect(rules.signedInRoute(false, false, false)).toEqual({ path: "inbox" });
    expect(rules.signedInRoute(true, false, false)).toEqual({ path: "signupSurvey" });
    expect(rules.signedInRoute(false, true, true)).toEqual({ path: "models" });
    expect(rules.signedInRoute(true, true, true)).toEqual({ path: "signupSurvey", next: "models" });
    expect(rules.signedInRoute(false, true, false)).toEqual({ path: "inbox" });
    expect(rules.signedInRoute(true, true, false)).toEqual({ path: "signupSurvey" });
  });

  it("matches only the native authorization callback and reads its shared error code", () => {
    expect(rules.modelAuthorizationRoute(2)).toBe("pop");
    expect(rules.modelAuthorizationRoute(1)).toBe("models");
    expect(rules.isModelAuthorizationCallback("rakazo://model-authorization")).toBe(true);
    expect(
      rules.isModelAuthorizationCallback("rakazo://model-authorization?error=result_unknown"),
    ).toBe(true);
    expect(rules.isModelAuthorizationCallback("https://example.com/model-authorization")).toBe(
      false,
    );
    expect(rules.isModelAuthorizationCallback("rakazo://model-authorization.evil")).toBe(false);
    expect(rules.modelAuthorizationError("rakazo://model-authorization?error=result_unknown")).toBe(
      "result_unknown",
    );
    expect(rules.modelAuthorizationError("rakazo://model-authorization?error=not-a-code")).toBe("");
  });
});

describe("model-account presentation and recovery", () => {
  it("keeps pending, unknown, revocation and SSO actions distinct", () => {
    const pending = { ...connected, connected: false, recovery: "authorization_pending" };
    const unknown = { ...connected, recovery: "authorization_unknown" };
    const revocation = { ...connected, recovery: "revocation_unknown" };
    expect(rules.modelAccountNeedsSetup(pending, "")).toBe(true);
    expect(rules.modelAccountConnectAction(pending)).toBe("connect");
    expect(rules.modelAccountConnectAction(unknown)).toBe("refresh");
    expect(rules.modelAccountCanConnect(revocation, "")).toBe(false);
    expect(rules.modelAccountIdentityUnavailable({ ...connected, linked: false }, "")).toBe(true);
    expect(rules.modelAccountMessage(pending, "", "")).toBe("Authorization incomplete.");
    expect(rules.modelAccountMessage(revocation, "", "")).toBe(
      "Disconnection pending confirmation.",
    );
    expect(rules.modelAccountMessage(connected, "result_unknown", "")).toBe(
      "Could not confirm authorization. Try again.",
    );
  });

  it("marks a rejected connected binding for reauthorization and rolls back a failed protocol edit", () => {
    const rejected = rules.modelAccountSetupStatus(connected, true);
    expect(rejected?.recovery).toBe("authorization_required");
    const optimistic = rules.modelAccountProtocolStatus(connected, "responses");
    expect(optimistic.apiProtocol).toBe("responses");
    expect(rules.modelAccountProtocolStatus(optimistic, "chat-completions")).toEqual(connected);
  });
});

describe("model-account URL and navigation rules", () => {
  it("matches the real connect-link schema, including loopback and same-host development HTTP", () => {
    const cases = [
      "https://models.example.com/authorize",
      "https://user:secret@models.example.com/authorize",
      "http://127.0.0.1:8787/authorize",
      "http://localhost:8787/authorize",
      "http://10.0.2.2:8787/authorize",
      "javascript:alert(1)",
      "not a url",
    ];
    for (const target of cases) {
      let expected = false;
      try {
        expected = isModelAccountConnectLink(target, "10.0.2.2");
      } catch {
        expected = false;
      }
      expect(protocol.isModelAccountConnectLink(target, "10.0.2.2"), target).toBe(expected);
    }
    expect(protocol.safeModelAccountExternalUrl("javascript:alert(1)")).toBe(false);
    expect(protocol.safeModelAccountExternalUrl("rakazo://model-authorization")).toBe(false);
    expect(protocol.safeModelAccountExternalUrl("https://example.com/recharge")).toBe(true);
  });

  it("uses only server navigation defaults in the native no-cookie context", () => {
    const config: ModelAccountConfigView = {
      enabled: true,
      navigation: {
        cookieName: "channel",
        defaults: { homeUrl: "https://example.com/home", rechargeUrl: "https://example.com/pay" },
        channels: [],
        productHosts: [],
      },
    };
    expect(protocol.resolveModelAccountNavigation(config)).toEqual(
      resolveAccountNavigation(config),
    );
    expect(protocol.resolveModelAccountNavigation(ordinary)).toBeNull();
  });
});

describe("account model limits", () => {
  it("matches core validation for numbers, output room and optional thinking", () => {
    const cases = [
      ["", "", undefined],
      ["65536", "4096", "high"],
      ["100", "100", undefined],
      ["0", "10", undefined],
      ["1.5", "10", undefined],
      ["262144", "4096", null],
      ["262144", "4096", "not-a-level"],
    ] as const;
    for (const [context, output, level] of cases) {
      const expected = coreParseLimits(context, output, level as ThinkingLevel | null | undefined);
      expect(
        rules.parseAccountModelLimits(context, output, level),
        `${context}/${output}/${level}`,
      ).toEqual(expected);
    }
  });

  it("matches the legacy reasoning-to-level conversion and edits only a changed draft level", () => {
    for (const reasoning of [undefined, null, false, true] as const) {
      expect(rules.accountModelThinkingLevel({ reasoning }, credential, "managed-a")).toEqual(
        coreThinkingLevel({ reasoning }, credential, "managed-a"),
      );
    }
    const draft = rules.accountLimitDraft(credential, "managed-a");
    expect(draft?.context).toBe("100000");
    expect(draft?.output).toBe("8000");
    expect(draft?.thinkingLevel).toBeNull();
    expect(rules.accountLimitsForDraft(draft!)).toEqual({
      contextWindow: 100_000,
      maxTokens: 8_000,
    });
    const changed = { ...draft!, thinkingLevel: "high" };
    expect(rules.accountLimitsForDraft(changed)?.thinkingLevel).toBe("high");
    expect(rules.canResetAccountLimits(credential, "managed-a")).toBe(false);
    const overridden: ModelCredentialView = {
      ...credential,
      modelSettings: { "managed-a": { contextWindow: 65_536 } },
    };
    expect(rules.canResetAccountLimits(overridden, "managed-a")).toBe(true);
  });
});
