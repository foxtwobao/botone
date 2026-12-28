import { readFileSync } from "node:fs";
import { modelMark, normalizeRunError } from "@rakazo/core";
import { describe, expect, it } from "vitest";
import type { ThreadRoute } from "../entry/src/main/ets/features/chat/thread-route.ets";
import type { AccountAuthorizationPromptDeps } from "../entry/src/main/ets/features/models/account/account-authorization-recovery.ets";
import type {
  ModelAccountConfigView,
  ModelAccountStatusView,
} from "../entry/src/main/ets/features/models/account/model-account-protocol.ets";
import { marks, recovery } from "./model-account-port-loader";

function promptHarness() {
  let signedIn = true;
  let config: ModelAccountConfigView = { enabled: true, modelAccountOnly: true };
  let status: ModelAccountStatusView = { enabled: true, connected: false };
  let route = "inbox";
  let session = "https://app.example.test:1";
  let configReads = 0;
  let statusReads = 0;
  let opens = 0;
  const deps: AccountAuthorizationPromptDeps = {
    signedIn: async () => signedIn,
    readConfig: async () => {
      configReads += 1;
      return config;
    },
    readStatus: async () => {
      statusReads += 1;
      return status;
    },
    currentRoute: () => route,
    sessionKey: () => session,
    open: () => {
      opens += 1;
    },
  };
  return {
    prompt: new recovery.AccountAuthorizationPrompt(deps),
    setSignedIn: (value: boolean) => {
      signedIn = value;
    },
    setConfig: (value: ModelAccountConfigView) => {
      config = value;
    },
    setStatus: (value: ModelAccountStatusView) => {
      status = value;
    },
    setRoute: (value: string) => {
      route = value;
    },
    setSession: (value: string) => {
      session = value;
    },
    counts: () => ({ configReads, statusReads, opens }),
  };
}

describe("Harmony global account authorization recovery", () => {
  it("does not read config while signed out or status outside account-only mode", async () => {
    const host = promptHarness();
    host.setSignedIn(false);
    expect(await host.prompt.refresh()).toBe(false);
    expect(host.counts()).toEqual({ configReads: 0, statusReads: 0, opens: 0 });
    host.setSignedIn(true);
    host.setConfig({ enabled: true });
    expect(await host.prompt.refresh()).toBe(false);
    expect(host.counts()).toEqual({ configReads: 1, statusReads: 0, opens: 0 });
    host.setConfig({ enabled: false, modelAccountOnly: true });
    expect(await host.prompt.refresh()).toBe(false);
    expect(host.counts()).toEqual({ configReads: 2, statusReads: 0, opens: 0 });
  });

  it("pushes once per server/session/reason and resets after a healthy status", async () => {
    const host = promptHarness();
    expect(await host.prompt.refresh()).toBe(true);
    expect(await host.prompt.refresh()).toBe(false);
    expect(host.prompt.routeChanged()).toBe(false);
    expect(host.counts()).toEqual({ configReads: 2, statusReads: 2, opens: 1 });
    host.setStatus({ enabled: true, connected: true });
    await host.prompt.refresh();
    host.setStatus({ enabled: true, connected: false });
    host.setRoute("modelAccount");
    expect(await host.prompt.refresh()).toBe(false);
    host.setRoute("thread");
    expect(host.prompt.routeChanged()).toBe(false);
    expect(host.counts().opens).toBe(1);
    host.setStatus({ enabled: true, connected: true });
    await host.prompt.refresh();
    host.setStatus({ enabled: true, connected: true, recovery: "authorization_pending" });
    expect(await host.prompt.refresh()).toBe(true);
    expect(host.counts().opens).toBe(2);
    host.setSession("https://app.example.test:2");
    expect(host.prompt.routeChanged()).toBe(false);
    expect(await host.prompt.refresh()).toBe(true);
    expect(host.counts().opens).toBe(3);
  });

  it("shares a healthy account-page status into dedupe without another request", async () => {
    const host = promptHarness();
    expect(await host.prompt.refresh()).toBe(true);
    const reads = host.counts();
    expect(host.prompt.acceptStatus({ enabled: true, connected: true })).toBe(false);
    expect(host.prompt.acceptStatus({ enabled: true, connected: false })).toBe(true);
    expect(host.counts()).toEqual({ ...reads, opens: 2 });
  });

  it("skips every excluded route and the share/sign-in roots, then re-evaluates without a read", async () => {
    const host = promptHarness();
    for (const route of [
      "signIn",
      "sso",
      "signupSurvey",
      "share",
      "models",
      "modelConnection",
      "modelPicker",
      "modelAuthorization",
    ]) {
      host.setRoute(route);
      expect(await host.prompt.refresh(), route).toBe(false);
    }
    expect(host.counts().opens).toBe(0);
    const reads = host.counts().statusReads;
    host.setRoute("inbox");
    expect(host.prompt.routeChanged()).toBe(true);
    expect(host.counts()).toEqual({ configReads: 8, statusReads: reads, opens: 1 });
  });
});

class BackStack {
  pops = 0;
  clears = 0;
  constructor(private depth: number) {}
  size(): number {
    return this.depth;
  }
  pop(): void {
    this.depth -= 1;
    this.pops += 1;
  }
  clear(): void {
    this.depth = 0;
    this.clears += 1;
  }
}

describe("Harmony authorization return", () => {
  it.each([true, false])("matches the upstream transition with back stack=%s", (canGoBack) => {
    const stack = new BackStack(canGoBack ? 2 : 0);
    const controller = new recovery.AccountAuthorizationReturn({
      canGoBack: () => stack.size() > 0,
      back: () => stack.pop(),
      home: () => stack.clear(),
    });
    expect(controller.apply({ enabled: true, connected: true })).toBe("none");
    expect(stack.pops + stack.clears).toBe(0);
    expect(
      controller.apply({ enabled: true, connected: true, recovery: "authorization_required" }),
    ).toBe("none");
    expect(
      controller.apply({ enabled: true, connected: false, recovery: "authorization_pending" }),
    ).toBe("none");
    expect(stack.pops + stack.clears).toBe(0);
    expect(controller.apply({ enabled: true, connected: true })).toBe(canGoBack ? "back" : "home");
    expect(stack.pops).toBe(canGoBack ? 1 : 0);
    expect(stack.clears).toBe(canGoBack ? 0 : 1);
    expect(controller.apply({ enabled: true, connected: true })).toBe("none");
    expect(stack.pops + stack.clears).toBe(1);
  });
});

class RouteStack {
  names: string[] = [];
  routes: ThreadRoute[] = [];
  pushPathByName(name: string, param: ThreadRoute): void {
    this.names.push(name);
    this.routes.push(param);
  }
}

const authErrors = [
  "401: Invalid API key",
  '401: {"message":"Missing Authentication header","code":401}',
  '403: {"message":"Unauthorized API key"}',
  '{"error":{"type":"authentication_error","message":"Invalid key"}}',
  "Your authentication token has expired. Please try refreshing it.",
  "Provided authentication token is expired.",
  "Encountered invalidated oauth token for user, failing request",
  "AccessDeniedException: Invalid API Key format: Must start with pre-defined prefix",
  "400 checking third-party user token: Personal Access Tokens are not supported for this endpoint",
  '400 {"type":"error","error":{"type":"invalid_request_error","message":"This API key is not scoped to a workspace."}}',
  'Headers.append: "[Redacted]" is an invalid header value.',
  JSON.stringify({
    modelFallbackVersion: 1,
    primaryError: "401: Invalid API key",
    backups: [{ provider: "fake", modelId: "other", status: "skipped", reason: "unused" }],
  }),
];

const otherErrors = [
  "429: Too many requests",
  "403: OpenRouter weekly key limit exceeded",
  "402: Monthly spending limit exceeded",
  "404: Model unavailable",
  "Request timed out",
  "The model returned an unusable response. Try again.",
  '403: {"type":"FreeTierError","message":"This free tier can only be used from within its own app."}',
  '400: {"message":"Prompt is too long","code":400}',
];

describe("Harmony managed failed-run recovery", () => {
  it.each([...authErrors, ...otherErrors])("matches the shared auth classifier: %s", (details) => {
    expect(recovery.isAuthRunError(details)).toBe(normalizeRunError(details).kind === "auth");
  });

  it("preserves ordinary errors and rewrites only managed auth failures", () => {
    const ordinary = recovery.runErrorPresentation(authErrors[0], false);
    expect(ordinary).toEqual({
      message: authErrors[0],
      action: "",
      modelAccountError: "",
      managed: false,
    });
    expect(recovery.runErrorPresentation(otherErrors[0], true)).toEqual({
      message: otherErrors[0],
      action: "",
      modelAccountError: "",
      managed: false,
    });
    expect(recovery.runErrorPresentation(authErrors[0], true)).toEqual({
      message: "Authorize the model account to continue.",
      action: "Authorize again",
      modelAccountError: "authorization_required",
      managed: true,
    });
    const stack = new RouteStack();
    const push = (name: string, route: ThreadRoute) => stack.pushPathByName(name, route);
    recovery.pushModelAccount(push);
    recovery.pushModelAccount(push, "authorization_required");
    expect(stack.names).toEqual(["modelAccount", "modelAccount"]);
    expect(stack.routes[0].modelAccountError).toBeUndefined();
    expect(stack.routes[1]).toMatchObject({ modelAccountError: "authorization_required" });
    expect(stack.routes[1].spaceId).toBeUndefined();
    expect(stack.routes[1].botId).toBe("");
  });
});

describe("Harmony popular provider marks", () => {
  it.each(["openai-codex", "anthropic", "openai", "openrouter", "google", "unknown"])(
    "matches core modelMark for %s",
    (provider) => {
      const expected = modelMark({ provider });
      const actual = marks.providerModelMark(provider);
      expect(actual?.viewBox).toBe(expected?.viewBox);
      expect(actual?.path).toBe(expected?.path);
      expect(actual?.color).toBe(expected?.color);
      expect(actual?.evenOdd === true).toBe(expected?.evenOdd === true);
      const name = provider === "openai-codex" ? "openai" : provider;
      const svg = readFileSync(
        new URL(
          `../entry/src/main/resources/rawfile/model-marks/${expected ? name : "generic"}.svg`,
          import.meta.url,
        ),
        "utf8",
      );
      if (expected) {
        expect(svg).toContain(`viewBox="${expected.viewBox}"`);
        expect(svg).toContain(`d="${expected.path}"`);
        expect(svg.includes('fill-rule="evenodd"')).toBe(expected.evenOdd === true);
      } else {
        expect(svg).toContain("<svg");
      }
    },
  );
});
