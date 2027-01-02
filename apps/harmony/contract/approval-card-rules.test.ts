import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import {
  MessageBlock,
  OutgoingDraftValues,
  outgoingDraftPresentation,
  ALLOW_ANY_SITE_ANSWER as SHARED_ALLOW_ANY_SITE_ANSWER,
} from "@rakazo/contracts";
import { appContract } from "@rakazo/contracts/app-contract";
import {
  approvalMenuAnswers as coreApprovalMenuAnswers,
  emailApprovalContent as coreEmailContent,
  settledApprovalTitle as coreTitle,
} from "@rakazo/core";
import { afterAll, describe, expect, it } from "vitest";
import { z } from "zod";
import type * as approvalPort from "../entry/src/main/ets/thread/approval-view.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-approval-card-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));
writeFileSync(
  path.join(outDir, "approval-view.ts"),
  readFileSync(path.join(appRoot, "entry/src/main/ets/thread/approval-view.ets"), "utf8"),
);
const port = (await import(
  pathToFileURL(path.join(outDir, "approval-view.ts")).href
)) as typeof approvalPort;

function decoded(block: Record<string, object>) {
  const parsed = MessageBlock.safeParse(block);
  expect(parsed.success).toBe(true);
  const result = port.decodeApprovalAsk(block);
  expect(result).not.toBeNull();
  return result!;
}

const approvalActions = [
  { id: "allow", label: "Allow" },
  { id: "always", label: "Always" },
  { id: "deny", label: "Deny" },
];

describe("Harmony rich approval decoding", () => {
  it("distinguishes settled, expired and dismissed approvals", () => {
    const settled = decoded({
      kind: "ask",
      text: "Allow shell?",
      approvalEffectId: "effect-1",
      status: "answered",
      answer: "allow",
      actions: approvalActions,
    });
    expect(settled.settled).toBe(true);
    expect(settled.isApproval).toBe(true);
    expect(port.approvalAnswerKind(settled, approvalActions)).toBe("Allowed once");
    expect(port.isApprovalAccepted(settled, approvalActions)).toBe(true);

    const expired = decoded({
      kind: "ask",
      text: "Allow shell?",
      approvalEffectId: "effect-1",
      status: "answered",
      answer: "allow",
      expired: true,
      actions: approvalActions,
    });
    expect(port.approvalAnswerKind(expired, approvalActions)).toBe("Expired");
    expect(port.isApprovalAccepted(expired, approvalActions)).toBe(false);

    const dismissed = decoded({
      kind: "ask",
      text: "Allow shell?",
      approvalEffectId: "effect-1",
      status: "answered",
      answer: "deny",
      dismissed: true,
      actions: approvalActions,
    });
    expect(port.approvalAnswerKind(dismissed, approvalActions)).toBe("Dismissed");
  });

  it("decodes email recipients, routine changes and receipt lines only when present", () => {
    const email = decoded({
      kind: "ask",
      text: "Send this email?",
      approvalEffectId: "effect-1",
      status: "pending",
      detail: "Quarterly update\n\nHello Ada",
      emailEnvelope: { to: ["ada@example.com"], cc: ["sam@example.com"] },
      emailRecipients: ["ada@example.com"],
      actions: approvalActions,
    });
    expect(email.email).toEqual({ to: ["ada@example.com"], cc: ["sam@example.com"] });
    expect(email.emailRecipients).toEqual(["ada@example.com"]);
    expect(email.routine).toBeNull();
    expect(email.receipt).toBeNull();
    expect(port.emailApprovalContent("Quarterly update\n\nHello Ada", false)).toEqual(
      coreEmailContent("Quarterly update\n\nHello Ada", false),
    );

    const routine = decoded({
      kind: "ask",
      text: "Update routine?",
      approvalEffectId: "effect-1",
      status: "pending",
      routineUpdate: {
        reason: " clearer schedule ",
        changes: [
          { field: "schedule", before: "Every day", after: "Weekdays" },
          { field: "prompt", before: "Old instructions", after: "New instructions" },
        ],
      },
      actions: approvalActions,
    });
    expect(routine.routine?.changes).toHaveLength(2);
    expect(routine.settled).toBe(false);

    const receipt = decoded({
      kind: "ask",
      text: "Buy these items?",
      approvalEffectId: "effect-1",
      status: "pending",
      receipt: {
        button: "Pay $12",
        items: [
          { name: "Total due", amount: "$12" },
          { name: "Totally Oats", amount: "$8" },
        ],
        amount: "$12",
        amountSource: "button",
        total: "$12",
        more: { count: 2, atLeast: true },
      },
      actions: approvalActions,
    });
    expect(port.visibleReceiptItems(receipt.receipt!.items, ["Total", "On the button"])).toEqual([
      { name: "Totally Oats", amount: "$8" },
    ]);
  });

  it("builds an outgoing answer accepted by the shared discriminated union", () => {
    const draft = decoded({
      kind: "ask",
      text: "Review this draft",
      status: "pending",
      outgoingDraft: {
        source: "Email",
        values: { kind: "email", to: "ada@example.com", subject: "Hello", body: "Original" },
        keys: { to: "to", subject: "subject", body: "body" },
      },
      actions: approvalActions,
    }).outgoingDraft!;
    const edited = { ...draft.values, subject: "Updated", body: "Reviewed body" };
    expect(port.outgoingDraftValid(edited)).toBe(true);
    const answer = JSON.parse(port.outgoingDraftAnswer(edited)) as { outgoingDraft: unknown };
    expect(OutgoingDraftValues.safeParse(answer.outgoingDraft).success).toBe(true);
    expect(answer.outgoingDraft).toEqual({
      kind: "email",
      to: "ada@example.com",
      subject: "Updated",
      body: "Reviewed body",
    });
    expect(port.outgoingDraftValid({ ...edited, to: "not an email" })).toBe(false);

    const approval = port.decodeApprovalAsk({
      kind: "ask",
      text: "Review",
      status: "pending",
      outgoingDraft: {
        source: "Email",
        values: draft.values,
        keys: { to: "to", subject: "subject", body: "body" },
      },
      actions: approvalActions,
    })!;
    expect(port.outgoingDraftStatus(approval, true, "")).toBe("pending");
    expect(
      outgoingDraftPresentation({ status: "pending" }, draft.values, edited, true).status,
    ).toBe("pending");
    expect(
      port.outgoingDraftStatus({ ...approval, answered: true, answer: "deny" }, false, ""),
    ).toBe("discarded");
  });

  it("constructs undo inputs for the real bot procedures", () => {
    const instruction = decoded({
      kind: "ask",
      text: "Instructions updated",
      status: "answered",
      instructionUpdate: {
        botId: "bot-1",
        before: "Before",
        after: "After",
        reason: "Better",
        undoVersionId: "version-1",
      },
      actions: approvalActions,
    }).instruction!;
    const restore = port.undoInstructionInput(instruction);
    expect(
      appContract.bots.restoreInstructions["~orpc"].inputSchema!.safeParse(restore).success,
    ).toBe(true);

    const settings = decoded({
      kind: "ask",
      text: "Settings updated",
      status: "answered",
      settingsUpdate: {
        botId: "bot-1",
        before: { autoSpeak: false },
        after: { autoSpeak: true },
      },
      actions: approvalActions,
    }).settings!;
    const update = port.undoSettingsInput(settings);
    expect(appContract.bots.update["~orpc"].inputSchema!.safeParse(update).success).toBe(true);
  });

  it("selects Markdown and code details by the same fields as core", () => {
    const command = decoded({
      kind: "ask",
      text: "Allow shell?",
      approvalEffectId: "effect-1",
      status: "pending",
      detail: "**rm -rf build**",
      detailMarkdown: true,
      actions: approvalActions,
    });
    expect(command.detailMarkdown).toBe(false);
    expect(command.detailCode).toBe(true);
    const nativeQuestion = decoded({
      kind: "ask",
      text: "Continue?",
      nativeKind: "permission",
      status: "pending",
      detail: "**Choose carefully**",
      detailMarkdown: true,
      actions: [
        { id: "allow", label: "Allow" },
        { id: "deny", label: "Deny" },
      ],
    });
    expect(nativeQuestion.detailMarkdown).toBe(true);
    expect(nativeQuestion.detailCode).toBe(false);
    const plain = decoded({
      kind: "ask",
      text: "Allow shell?",
      approvalEffectId: "effect-1",
      status: "pending",
      detail: "Readable note",
      detailFormat: "text",
      actions: approvalActions,
    });
    expect(plain.detailCode).toBe(false);
  });

  it("matches core's settled title unescaping", () => {
    const title = "Allow `shell` \\*now\\*?";
    expect(port.settledApprovalTitle(title)).toBe(coreTitle(title));
  });

  it("matches z.email on draft recipient boundaries", () => {
    const addresses = [
      "ada@example.com",
      "first.last+tag@example.co.uk",
      "a_b@example.travel",
      "a@b.co",
      "a..b@example.com",
      "a@example.c",
      "a@example.123",
      ".a@example.com",
      "a.@example.com",
      "a@example..com",
      "a@example.c_m",
      "plainaddress",
      "ada@example.com\n",
      "ada@example.com, sam@example.com",
    ];
    for (const to of addresses) {
      const values = { kind: "email", to, subject: "Subject", body: "", replyTo: "" };
      expect(port.outgoingDraftValid(values), to).toBe(z.email().max(254).safeParse(to).success);
    }
  });

  it("adds the shared every-site answer only when upstream exposes it", () => {
    const fetch = decoded({
      kind: "ask",
      text: "Allow fetch?",
      approvalEffectId: "effect-1",
      status: "pending",
      anySite: true,
      actions: approvalActions,
    });
    const without = decoded({
      kind: "ask",
      text: "Allow fetch?",
      approvalEffectId: "effect-1",
      status: "pending",
      actions: approvalActions,
    });
    expect(port.approvalMenuAnswers(fetch, approvalActions)).toEqual(
      coreApprovalMenuAnswers({ anySite: true, actions: approvalActions }),
    );
    expect(port.approvalMenuAnswers(without, approvalActions)).toEqual([]);
    const answer = port.approvalMenuAnswers(fetch, approvalActions)[0];
    expect(answer).toBe(SHARED_ALLOW_ANY_SITE_ANSWER);
    const input = { botId: "bot-1", runId: "run-1", messageId: "message-1", answer };
    expect(appContract.threads.answer["~orpc"].inputSchema!.safeParse(input).success).toBe(true);
  });

  it("closes native expired approvals and bridges outgoing answers before SSE", () => {
    const native = decoded({
      kind: "ask",
      text: "Allow shell?",
      nativeKind: "permission",
      nativeRequestId: "request-1",
      nativeDelivery: "expired",
      status: "answered",
      actions: [
        { id: "allow", label: "Allow" },
        { id: "deny", label: "Deny" },
      ],
    });
    expect(native).toMatchObject({ expired: true, settled: false, answered: false });
    expect(
      port.richApprovalCanAnswer({
        active: true,
        answerable: true,
        answered: false,
        expired: false,
        dismissed: false,
        nativeDelivery: "pending",
        instruction: false,
        hasAnswers: true,
      }),
    ).toBe(false);
    expect(
      port.richApprovalCanAnswer({
        active: true,
        answerable: false,
        answered: native.answered,
        expired: native.expired,
        dismissed: native.dismissed,
        nativeDelivery: native.nativeDelivery,
        instruction: false,
        hasAnswers: true,
      }),
    ).toBe(false);

    const draft = decoded({
      kind: "ask",
      text: "Review",
      status: "pending",
      outgoingDraft: {
        source: "Email",
        values: { kind: "email", to: "ada@example.com", subject: "Hello", body: "Body" },
        keys: { to: "to", subject: "subject", body: "body" },
      },
      actions: approvalActions,
    });
    expect(port.outgoingDraftStatus(draft, false, "")).toBe("inactive");
    expect(port.outgoingDraftStatus(draft, true, "")).toBe("pending");
    expect(port.outgoingDraftStatus(draft, true, "deny")).toBe("discarded");
    expect(port.outgoingDraftStatus(draft, true, JSON.stringify({ outgoingDraft: {} }))).toBe(
      "approved",
    );
    expect(port.outgoingDraftStatus(draft, true, "")).toBe("pending");
  });
});
