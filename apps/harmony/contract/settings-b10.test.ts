// B10: the settings ports against what they were ported from — core, contracts, chat-ui and the
// mobile client — and the fixture's answers against the Harmony decoders, so the device reads
// what the real schemas validate.
import { readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { tableTextDirection as upstreamTableTextDirection } from "@rakazo/chat-ui/text-direction";
import {
  CHANGELOG_URL,
  distinctModelLabels,
  FEEDBACK_ISSUE_URL,
  isCancelledTrial,
  modelCreditsUsd,
  offeredCreditAmounts,
  parseLabs,
  planWindowRemainingPercent,
  SELF_HOST_URL,
  SUPPORT_EMAIL,
  usdToCredits,
  withLab,
} from "@rakazo/contracts";
import {
  APP_LOCALE_LABELS,
  formatMinorAmount,
  matchUiLocale,
  normalizeRemoteImagesPreference,
  parseLimitInput,
  shellQuote,
} from "@rakazo/core";
import { hostSite } from "@rakazo/core/egress";
import * as coreLabels from "@rakazo/core/usage-model-labels";
import { IN_APP_PAYMENTS } from "@rakazo/mobile/lib/billing/store-payments.js";
// Resolved to chat-ui's markdown source by a vitest alias: the exports map does not expose it.
import {
  isProseFence,
  markdownLinkNeedsPrompt,
  markdownLinkSite,
  remoteImageRenders,
} from "chat-ui-markdown-port";
import { describe, expect, it } from "vitest";
import type { MdNode as MarkdownNode } from "../entry/src/main/ets/thread/markdown-types.ets";
import {
  adminCopy,
  decode,
  decodeSettings,
  devicePreferences,
  highlight,
  labs,
  linkSites,
  linkTrust,
  markdownImages,
  markdownRuns,
  markdownTypes,
  settingsDefaults,
  supportLinks,
  textDirection,
  uiLocale,
  usageLabels,
  usageRules,
} from "./b10-port-loader";

const appRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");

describe("B10 settings fixture and decoders", () => {
  const defaults = settingsDefaults();

  it("answers every procedure with a schema-valid value the Harmony decoder accepts", () => {
    expect(decodeSettings.decodeUsageSummary(defaults["usage/summary"].output)?.runs).toBe(3);
    expect(
      decodeSettings.decodePlanLimits(defaults["usage/limits"].output)?.[0]?.credentialId,
    ).toBe("cred-fake");
    const status = decodeSettings.decodeBillingStatus(defaults["billing/status"].output);
    expect(status?.referral?.rewards).toBe(1);
    expect(status?.computerHoursLeft).toBe(4.5);
    expect(
      decodeSettings.decodeComputerUsage(defaults["billing/computerUsage"].output)?.otherHours,
    ).toBe(0.5);
    expect(
      decodeSettings.decodeSpendingStatus(defaults["spendingLimit/get"].output)?.limit?.amount,
    ).toBe(20000);
    expect(
      decodeSettings.decodeSpendingPayments(defaults["spendingLimit/payments"].output)?.[0]?.site,
    ).toBe("example.com");
    expect(
      decodeSettings.decodePaymentWallet(defaults["paymentWallet/status"].output)?.status,
    ).toBe("disconnected");
    expect(
      decodeSettings.decodeAvatarGeneration(defaults["botAvatars/generation"].output)
        ?.canCreateDesigner,
    ).toBe(true);
    expect(decodeSettings.decodeTrustedLinkSites(defaults["trustedLinkSites/list"].output)).toEqual(
      ["example.com"],
    );
    const me = decode.decodeMe(defaults.me.output);
    expect(me?.labsAvailable).toEqual(["dashboard", "mail"]);
    expect(me?.billingEnabled).toBe(true);
  });

  it("refuses an answer a consumed field lost", () => {
    const { runs, ...withoutRuns } = defaults["usage/summary"].output;
    expect(runs).toBe(3);
    expect(decodeSettings.decodeUsageSummary(withoutRuns as Record<string, unknown>)).toBeNull();
  });
});

describe("B10 link trust", () => {
  it("names a link's site as the core does, from the shipped suffix list", () => {
    const rules = JSON.parse(
      readFileSync(path.join(appRoot, "entry/src/main/resources/rawfile/link-sites.json"), "utf8"),
    ) as { rules: string[]; exceptions: string[] };
    linkSites.loadLinkSites(rules.rules, rules.exceptions);
    const hosts = [
      "example.com",
      "www.example.com",
      "a.b.example.co.uk",
      "example.co.uk",
      "localhost",
      "127.0.0.1",
      "github.io",
      "user.github.io",
      "a.b.c.d.github.io",
      "xn--55qx5d.cn",
      "wiki.museum",
      "shop.tokyo.jp",
      "EXAMPLE.COM.",
      "10.0.0.1",
      "my-internal.host",
      "foo.bar.gmail.com",
      "pages.dev",
      "x.y.pages.dev",
    ];
    for (const host of hosts) {
      expect(linkSites.hostSite(host)).toBe(hostSite(host) ?? undefined);
    }
  });

  it("asks before an untrusted site, as the chat-ui rule does", () => {
    const origin = "https://app.example.com";
    const links = [
      "https://docs.example.com/page?q=1",
      "https://example.com",
      "https://evil.example.net",
      "https://app.example.com/page",
      "/relative/path",
      "mailto:someone@example.com",
      "javascript:alert(1)",
      "//other.example.org/x",
      "https://user@example.com@evil.example.net/",
    ];
    for (const trusted of [[], ["example.com"], "all"] as (string[] | "all")[]) {
      for (const link of links) {
        expect(linkTrust.markdownLinkNeedsPrompt(link, origin, trusted)).toBe(
          markdownLinkNeedsPrompt(link, origin, trusted),
        );
      }
    }
    expect(linkTrust.markdownLinkSite("https://a.b.example.co.uk/x")).toBe(
      markdownLinkSite("https://a.b.example.co.uk/x"),
    );
  });
});

describe("B10 account copy and links", () => {
  it("ships the upstream support links and the store flag", () => {
    expect(supportLinks.CHANGELOG_URL).toBe(CHANGELOG_URL);
    expect(supportLinks.FEEDBACK_ISSUE_URL).toBe(FEEDBACK_ISSUE_URL);
    expect(supportLinks.SUPPORT_EMAIL).toBe(SUPPORT_EMAIL);
    expect(supportLinks.SELF_HOST_URL).toBe(SELF_HOST_URL);
    expect(supportLinks.IN_APP_PAYMENTS).toBe(IN_APP_PAYMENTS);
    expect(supportLinks.webCheckout()).toBe(false);
  });

  it("quotes a value for a shell as the core does, and builds the admin command", () => {
    for (const value of ["ada@example.com", "o'brien@example.com", "a b", ""]) {
      expect(adminCopy.shellQuote(value)).toBe(shellQuote(value));
    }
    const command = adminCopy.serverAdminCopy({ role: "member" }, "o'brien@example.com").command;
    expect(command).toBe(`node dist/cli/admin.js server-admin grant 'o'"'"'brien@example.com'`);
    expect(
      adminCopy.serverAdminCopy({ role: "member", standalone: true }, "a@example.com").command,
    ).toBe(
      `sh /run/rakazo-secrets/start node dist/cli/admin.js server-admin grant 'a@example.com'`,
    );
    expect(adminCopy.serverAdminCopy({ role: "admin" }, "a@example.com").command).toBe("");
    expect(adminCopy.serverAdminCopy({ role: "verify" }, "a@example.com").title).toBe(
      "Verify your email to activate server admin access.",
    );
  });

  it("keeps labs to the features this release knows, as the contract does", () => {
    for (const stored of [
      undefined,
      null,
      [],
      ["dashboard"],
      ["mail", "gone"],
      ["calendar", "dashboard"],
    ]) {
      expect(labs.parseLabs(stored as string[] | undefined | null)).toEqual(parseLabs(stored));
      expect(labs.withLab(stored as string[] | undefined | null, "mail", true)).toEqual(
        withLab(stored, "mail", true),
      );
    }
  });
});

describe("B10 usage names and billing rules", () => {
  const catalog = [
    { provider: "fake-provider", id: "fake-model", label: "Fake Model", providerName: "Fake" },
    { provider: "openai", id: "gpt-x", label: "GPT X", providerName: "OpenAI" },
    { provider: "other", id: "gpt-x", label: "GPT X", providerName: null },
  ];
  const credentials = [
    {
      id: "c1",
      provider: "openai-compatible",
      label: "One",
      hasKey: true,
      modelId: "m1",
      baseUrl: null,
      enabledModelIds: ["m1", "m2"],
      modelLabels: { m1: "Alpha", m2: "Beta" },
      displayOnlyModelId: "m2",
    },
    {
      id: "c2",
      provider: "openai-compatible",
      label: "Two",
      hasKey: true,
      modelId: "m3",
      baseUrl: null,
      enabledModelIds: [],
      originalModelNames: { m3: "Alpha" },
    },
  ];
  const models = [
    { provider: "fake-provider", model: "fake-model" },
    { provider: "openai", model: "gpt-x" },
    { provider: "other", model: "gpt-x" },
    { provider: "openai-compatible", model: "m1" },
    { provider: "openai-compatible", model: "m3" },
    { provider: "openai-compatible", model: "unknown" },
  ];

  it("names usage rows as the core does", () => {
    const custom = usageLabels.customUsageNames(credentials as never);
    const upstreamCustom = coreLabels.customUsageNames(credentials as never);
    expect([...custom.entries()]).toEqual([...upstreamCustom.entries()]);
    const ours = usageLabels.usageModelLabels(
      models as never,
      catalog as never,
      "Unlisted model",
      custom,
      "All models",
    );
    const theirs = coreLabels.usageModelLabels(
      models as never,
      catalog as never,
      "Unlisted model",
      custom,
      "All models",
    );
    expect(
      ours.options.map((option) => [option.key, option.label, option.providerLabel ?? null]),
    ).toEqual(
      theirs.options.map((option) => [option.key, option.label, option.providerLabel ?? null]),
    );
    expect([...ours.byKey.keys()]).toEqual([...theirs.byKey.keys()]);
    const ids = ["a", "b ", "c"];
    expect(usageLabels.distinctModelLabels(ids, { a: "Same", " b ": "Same", c: "Other" })).toEqual(
      distinctModelLabels(ids, { a: "Same", " b ": "Same", c: "Other" }),
    );
  });

  it("reads plans and limits as the contracts and core do", () => {
    const status = decodeSettings.decodeBillingStatus(settingsDefaults()["billing/status"].output);
    expect(status).not.toBeNull();
    for (const used of [0, 12.4, 50, 99.6, 100, 140]) {
      expect(
        usageRules.planWindowRemainingPercent({
          period: "week",
          usedPercent: used,
          resetsAt: null,
        }),
      ).toBe(
        planWindowRemainingPercent({ period: "week", usedPercent: used, resetsAt: null } as never),
      );
    }
    expect(usageRules.usdToCredits(12.5)).toBe(usdToCredits(12.5));
    expect(usageRules.modelCreditsUsd(status)).toBe(modelCreditsUsd(status as never));
    expect(usageRules.offeredCreditAmounts(status)).toEqual(offeredCreditAmounts(status as never));
    expect(usageRules.isCancelledTrial(status)).toBe(isCancelledTrial(status as never));
    for (const text of [
      "200",
      "1,000",
      "12,50",
      ".99",
      "5.",
      "1.234",
      "1 234,56",
      "0",
      "-5",
      "abc",
      "1,00.5",
    ]) {
      expect(usageRules.parseLimitInput(text)).toBe(parseLimitInput(text));
    }
    expect(usageRules.formatMinorAmount(20000, "usd", "en-US")).toBe(
      formatMinorAmount(20000, "usd", "en-US"),
    );
  });
});

describe("B10 app languages", () => {
  it("matches a device language to a shipped catalog as the core does", () => {
    const shipped = Object.keys(APP_LOCALE_LABELS);
    expect(uiLocale.APP_LOCALES).toEqual(shipped);
    for (const code of shipped)
      expect(uiLocale.appLocaleLabel(code)).toBe(
        APP_LOCALE_LABELS[code as keyof typeof APP_LOCALE_LABELS],
      );
    const tags = [
      "en-US",
      "de-DE",
      "pt",
      "pt-BR",
      "es-419",
      "zh_Hans_CN",
      "zh-Hant-TW",
      "zh-HK",
      "zh",
      "iw",
      "in-ID",
      "ar",
      "he",
      "fr-CA",
      "xx",
      "",
      null,
      undefined,
    ];
    for (const tag of tags) {
      expect(uiLocale.matchUiLocale(tag, uiLocale.APP_LOCALES)).toBe(matchUiLocale(tag, shipped));
      expect(uiLocale.normalizeUiLocale(tag)).toBe(matchUiLocale(tag, shipped));
    }
    expect(uiLocale.resolveUiLocale(null, "de-DE")).toBe("de");
    expect(uiLocale.resolveUiLocale("ja", "de-DE")).toBe("ja");
    expect(uiLocale.resolveUiLocale(null, null)).toBe("en");
    expect([
      uiLocale.isRtlLocale("ar"),
      uiLocale.isRtlLocale("he"),
      uiLocale.isRtlLocale("en"),
    ]).toEqual([true, true, false]);
  });
});

describe("B10 markdown", () => {
  it("colors code without losing or changing a character", () => {
    const samples: string[] = [
      // biome-ignore lint/suspicious/noTemplateCurlyInString: the sample exercises template-literal tokens
      'const answer = 42; // done\n/* block\n comment */\nconsole.log("hi \\"there\\"", `tpl ${x}`);',
      'def add(a, b):\n    # a comment\n    return "it\'s" + 0x1F\n',
      "SELECT name FROM users WHERE id = 42 -- pick\n",
      'no language here\n<tag attr="x">',
    ];
    for (const [code, language] of [
      [samples[0], "ts"],
      [samples[1]!, "Python 3"],
      [samples[2]!, "sql"],
      [samples[3]!, ""],
    ] as const) {
      const tokens = highlight.highlightCode(code, language);
      expect(tokens.map((token) => token.text).join("")).toBe(code);
      expect(
        tokens.every((token) =>
          ["", "comment", "string", "number", "keyword", "function"].includes(token.kind),
        ),
      ).toBe(true);
    }
    const js = highlight.highlightCode(samples[0]!, "ts");
    expect(js.find((token) => token.kind === "comment")?.text).toBe("// done");
    expect(js.find((token) => token.kind === "keyword")?.text).toBe("const");
    expect(js.find((token) => token.kind === "number")?.text).toBe("42");
    expect(js.find((token) => token.kind === "string")?.text).toBe('"hi \\"there\\""');
    expect(js.find((token) => token.kind === "function")?.text).toBe("log");
    expect(highlight.highlightCode("x".repeat(17000), "ts")).toHaveLength(1);
    expect(highlight.highlightCode("a # b", "text")).toEqual([{ text: "a # b", kind: "" }]);
    expect(highlight.highlightCode('x = "s" # c', "yaml").map((token) => token.kind)).toEqual([
      "",
      "string",
      "",
      "comment",
    ]);
    expect(highlight.codeLanguageLabel("Python 3")).toBe("Python");
    expect(highlight.codeLanguageLabel("")).toBe("");
    expect(highlight.codeTokenColor("keyword", true)).toBe("#c678dd");
  });

  it("tells a plain-text fence from a diagram as chat-ui does", () => {
    for (const [language, code] of [
      ["text", "Just words\nthat wrap."],
      ["txt", "+---+\n| a |\n+---+\n| b |\n+---+"],
      ["text", "a | b"],
      ["python", "print(1)"],
      ["plaintext", "│ box │\n ────"],
    ] as const) {
      expect(highlight.isProseFence(language, code)).toBe(isProseFence(language, code));
    }
  });

  it("reads a table's direction from its first letter, as chat-ui does", () => {
    const cases: [string[], string[][]][] = [
      [["Name", "Age"], [["Ada", "36"]]],
      [["الاسم", "Age"], []],
      [["123", "?"], [["עדי", "x"]]],
      [[" ", "-"], [["", "1"]]],
      [["", "—"], [["Bob", "2"]]],
    ];
    for (const [headers, rows] of cases) {
      expect(textDirection.tableTextDirection(headers, rows)).toBe(
        upstreamTableTextDirection(headers, rows),
      );
    }
  });

  it("loads a web image only when agreed to, and splits a paragraph around its images", () => {
    for (const load of [true, false]) {
      for (const rejected of [true, false]) {
        expect(markdownImages.remoteImageRenders("https://example.com/a.png", load, rejected)).toBe(
          !rejected && load,
        );
        expect(markdownImages.remoteImageRenders("https://example.com/a.png", load, rejected)).toBe(
          remoteImageRenders("https://example.com/a.png", load, rejected),
        );
      }
    }
    markdownImages.markRemoteImageLoaded("https://example.com/a.png");
    expect(markdownImages.remoteImageRenders("https://example.com/a.png", false, false)).toBe(true);
    markdownImages.forgetRemoteImages();
    expect(markdownImages.remoteImageRenders("https://example.com/a.png", false, false)).toBe(
      false,
    );
    const node = (type: string, text = "", href = ""): MarkdownNode => {
      const made = new markdownTypes.MdNode();
      made.type = type;
      made.text = text;
      made.href = href;
      return made;
    };
    const paragraph = node("p");
    paragraph.children = [
      node("text", "See "),
      node("img", "", "https://example.com/a.png"),
      node("text", " here"),
    ];
    const segments = markdownRuns.paragraphSegments(paragraph);
    expect(
      segments.map((segment) => segment.image?.href ?? markdownRuns.inlineWords(segment.text!)),
    ).toEqual(["See ", "https://example.com/a.png", " here"]);
    expect(markdownRuns.paragraphSegments(node("p"))).toEqual([]);
    const alt = node("img");
    alt.children = [node("text", "A photo")];
    expect(markdownRuns.inlineWords(alt)).toBe("A photo");
  });
});

describe("B10 device preferences", () => {
  it("reads the stored switches as the core does, with damaged values back at the defaults", () => {
    for (const raw of [null, "", "on", "off", " OFF ", "x"]) {
      expect(devicePreferences.normalizeRemoteImagesPreference(raw)).toBe(
        normalizeRemoteImagesPreference(raw),
      );
    }
    expect(devicePreferences.parseNotificationSettings("")).toEqual(
      devicePreferences.defaultNotificationSettings(),
    );
    expect(devicePreferences.parseNotificationSettings("{not json")).toEqual(
      devicePreferences.defaultNotificationSettings(),
    );
    expect(
      devicePreferences.parseNotificationSettings('{"messages":false,"liveConnection":true,"x":1}'),
    ).toEqual({
      liveConnection: true,
      messages: false,
      scheduledTasks: true,
      needsAttention: true,
    });
  });
});
