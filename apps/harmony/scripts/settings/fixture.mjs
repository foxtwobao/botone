// B10 settings fixtures: the account as Settings reads it — usage, allowances, billing, the
// spending limit, the payment wallet, trusted link sites, feedback and avatar generation. Every
// answer and every input is checked by the real contract schema. `/__settings` scripts the
// answers (a JSON object of the state below) and `/__settingsReset` restores the defaults.

import { seededBot } from "../bots/fixture.mjs";
import { schemaFor } from "../inbox/fixture-contract.mjs";

const settingsProcedures = [
  "me",
  "preferences.update",
  "feedback.submit",
  "billing.status",
  "billing.computerUsage",
  "billing.refresh",
  "billing.endTrial",
  "billing.switchToYearly",
  "billing.changeTier",
  "billing.renewTrial",
  "billing.selectFunding",
  "billing.purchaseCredits",
  "billing.setMonthlyCredits",
  "billing.checkout",
  "billing.portal",
  "usage.summary",
  "usage.limits",
  "spendingLimit.get",
  "spendingLimit.set",
  "spendingLimit.payments",
  "paymentWallet.status",
  "paymentWallet.connect",
  "paymentWallet.disconnect",
  "trustedLinkSites.list",
  "trustedLinkSites.trust",
  "trustedLinkSites.remove",
  "botAvatars.generation",
  "botAvatars.createDesigner",
];
for (const path of settingsProcedures) schemaFor(path, "output");

function inDays(count) {
  return new Date(Date.now() + count * 86_400_000).toISOString();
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
    balanceUsd: 12.5,
    referral: { url: "https://example.com/invite/fake", rewards: 1 },
    computerHoursLeft: 4.5,
    computerHoursResetAt: inDays(3),
  };
}

function defaults() {
  return {
    /** Merged over the server's own account literal; `chatPreferences` is read from here. */
    account: { labs: ["dashboard"] },
    usage: {
      inputTokens: 1200,
      outputTokens: 300,
      totalTokens: 1500,
      costUsd: 0.012,
      modelCalls: 6,
      runs: 3,
      models: [
        {
          provider: "fake-provider",
          model: "fake-model",
          inputTokens: 1000,
          outputTokens: 250,
          totalTokens: 1250,
          costUsd: 0.01,
          modelCalls: 5,
        },
      ],
    },
    limits: [
      {
        credentialId: "cred-fake",
        name: "Fake sign-in",
        label: "Fake provider",
        windows: [{ period: "week", usedPercent: 25, resetsAt: inDays(3) }],
      },
    ],
    billing: billingStatus(),
    spending: {
      limit: { amount: 20000, currency: "usd", period: "month" },
      spent: 2340,
      shown: true,
    },
    payments: [
      {
        id: "pay-fake",
        site: "example.com",
        amount: 1200,
        currency: "usd",
        botName: "Ada",
        createdAt: new Date(Date.now() - 2 * 3_600_000).toISOString(),
      },
    ],
    wallet: { status: "disconnected" },
    trusted: ["example.com"],
    generation: { available: true, canCreateDesigner: true },
    /** What the page sent, in order: what the smoke asserts on. */
    writes: [],
  };
}

let state = defaults();

export function resetSettingsFixture() {
  state = defaults();
}

/** The server's own account literal (spike-sse-server.mjs `ME`), for the `me` procedure itself. */
const BASE_ME = {
  userId: "user-fake",
  email: "ada@example.com",
  name: "Ada",
  spaceId: "space-fake",
  needsModel: false,
  botAvatarSet: "organic",
  defaultProvider: "fake-provider",
  defaultModel: "fake-model",
  templateSharingEnabled: true,
  labs: [],
};

/** The account as a real server sends it: the fields a decoded `me` always has. */
export function settingsAccount(base = BASE_ME) {
  return schemaFor("me", "output").parse({
    // What a real server always sends and the server's own literal predates.
    isDeploymentOwner: false,
    hostCredentialProvider: null,
    hostCredentialSource: null,
    computerHost: null,
    canChooseHostComputer: false,
    sandboxProvider: "",
    avatarStyle: "organic",
    billingEnabled: true,
    labsAvailable: ["dashboard", "mail"],
    locale: "en",
    ...base,
    ...state.account,
  });
}

function reply(response, status, value) {
  const payload = JSON.stringify({ json: value });
  response.writeHead(status, { "content-type": "application/json" });
  response.end(payload);
}

const answer = {
  me: () => settingsAccount(),
  "preferences/update": (input) => {
    state.writes.push({ procedure: "preferences/update", input });
    state.account = { ...state.account, ...input };
    return settingsAccount();
  },
  "feedback/submit": (input) => {
    state.writes.push({ procedure: "feedback/submit", input });
    return { id: "feedback-fake" };
  },
  "billing/status": () => state.billing,
  "billing/refresh": () => state.billing,
  "billing/computerUsage": () => ({
    computers: [{ id: "computer-fake", scope: "dedicated", botName: "Ada", hours: 1.5 }],
    otherHours: 0.5,
  }),
  "billing/endTrial": () => state.billing,
  "billing/switchToYearly": () => state.billing,
  "billing/changeTier": () => state.billing,
  "billing/renewTrial": () => state.billing,
  "billing/selectFunding": (input) => {
    state.writes.push({ procedure: "billing/selectFunding", input });
    return { ok: true, url: "https://example.com/checkout" };
  },
  "billing/purchaseCredits": (input) => {
    state.writes.push({ procedure: "billing/purchaseCredits", input });
    return { url: "https://example.com/checkout" };
  },
  "billing/setMonthlyCredits": (input) => {
    state.writes.push({ procedure: "billing/setMonthlyCredits", input });
    return { ok: true };
  },
  "billing/checkout": (input) => {
    state.writes.push({ procedure: "billing/checkout", input });
    return { url: "https://example.com/checkout" };
  },
  "billing/portal": (input) => {
    state.writes.push({ procedure: "billing/portal", input });
    return { url: "https://example.com/billing" };
  },
  "usage/summary": () => state.usage,
  "usage/limits": (input) => {
    state.writes.push({ procedure: "usage/limits", input });
    return state.limits;
  },
  "spendingLimit/get": () => state.spending,
  "spendingLimit/set": (input) => {
    state.writes.push({ procedure: "spendingLimit/set", input });
    state.spending = { ...state.spending, limit: input.limit };
    return state.spending;
  },
  "spendingLimit/payments": () => state.payments,
  "paymentWallet/status": () => state.wallet,
  "paymentWallet/connect": () => {
    state.wallet = {
      status: "connecting",
      userCode: "FAKE-1234",
      verificationUrl: "https://example.com/device",
      expiresAt: inDays(1),
    };
    return state.wallet;
  },
  "paymentWallet/disconnect": () => {
    state.wallet = { status: "disconnected" };
    return state.wallet;
  },
  "trustedLinkSites/list": () => state.trusted,
  "trustedLinkSites/trust": (input) => {
    state.writes.push({ procedure: "trustedLinkSites/trust", input });
    const site = new URL(input.url).hostname;
    if (!state.trusted.includes(site)) state.trusted = [...state.trusted, site];
    return { site };
  },
  "trustedLinkSites/remove": (input) => {
    state.writes.push({ procedure: "trustedLinkSites/remove", input });
    state.trusted = state.trusted.filter((site) => site !== input.site);
    return { ok: true };
  },
  "botAvatars/generation": () => state.generation,
  "botAvatars/createDesigner": (input) => {
    state.writes.push({ procedure: "botAvatars/createDesigner", input });
    return seededBot("bot-designer", "Avatar designer", { threadId: "thread-designer" });
  },
};

const CONTRACT_PATH = {
  me: "me",
  "preferences/update": "preferences.update",
  "feedback/submit": "feedback.submit",
  "trustedLinkSites/list": "trustedLinkSites.list",
  "trustedLinkSites/trust": "trustedLinkSites.trust",
  "trustedLinkSites/remove": "trustedLinkSites.remove",
  "botAvatars/generation": "botAvatars.generation",
  "botAvatars/createDesigner": "botAvatars.createDesigner",
};

/** The contract path a wire procedure belongs to. */
function settingsContractPath(procedure) {
  return CONTRACT_PATH[procedure] ?? procedure.replaceAll("/", ".");
}

/** The input schema of a procedure, or null for one that takes anything (the helper throws). */
function inputSchema(path) {
  try {
    return schemaFor(path, "input");
  } catch (_error) {
    return null;
  }
}

const SAMPLE_INPUTS = {
  "preferences/update": {
    chatPreferences: { shortReplies: true },
    locale: "en",
    labToggle: { feature: "dashboard", enabled: false },
  },
  "feedback/submit": { kind: "bug", description: "A fake report." },
  "usage/limits": { includeUnavailable: true },
  "spendingLimit/set": { limit: null },
  "trustedLinkSites/trust": { url: "https://docs.example.com/page" },
  "trustedLinkSites/remove": { site: "example.com" },
  "botAvatars/createDesigner": { requestId: "00000000-0000-4000-8000-000000000001" },
};

/** Every procedure's default answer and its sample input, checked by the real schemas. */
export function settingsDefaults() {
  return Object.fromEntries(
    Object.keys(answer).map((procedure) => {
      const path = settingsContractPath(procedure);
      const schema = inputSchema(path);
      const input =
        schema && SAMPLE_INPUTS[procedure] ? schema.parse(SAMPLE_INPUTS[procedure]) : {};
      return [
        procedure,
        {
          input: SAMPLE_INPUTS[procedure] ?? {},
          output: schemaFor(path, "output").parse(answer[procedure](input)),
        },
      ];
    }),
  );
}

export function handleSettings(request, response, body) {
  if (request.url === "/__settingsReset") {
    resetSettingsFixture();
    reply(response, 200, { ok: true });
    return true;
  }
  if (request.url === "/__settings") {
    if (body) {
      const script = JSON.parse(body);
      state = { ...state, ...script };
    }
    reply(response, 200, {
      ok: true,
      writes: state.writes,
      usage: state.usage,
      spending: state.spending,
      payments: state.payments,
      trusted: state.trusted,
      wallet: state.wallet,
      account: state.account,
    });
    return true;
  }
  if (!request.url?.startsWith("/rpc/")) return false;
  const procedure = request.url.slice("/rpc/".length);
  const handler = Object.hasOwn(answer, procedure) ? answer[procedure] : null;
  if (!handler) return false;
  let input = {};
  if (body) {
    const parsed = JSON.parse(body);
    input = parsed.json ?? {};
  }
  const path = settingsContractPath(procedure);
  const schema = inputSchema(path);
  reply(
    response,
    200,
    schemaFor(path, "output").parse(handler(schema ? schema.parse(input) : input)),
  );
  return true;
}
