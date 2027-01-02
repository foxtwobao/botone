import { describe, expect, it } from "vitest";
import { createHostCodexDriver } from "./codex.js";
import { FakeHarnessProcess, startRequest, tick } from "./protocol.test-support.js";
import type { NativeExecutionEvent } from "./types.js";

describe("native protocol conformance", () => {
  it("routes an early completion to the returned turn, observes tools, and never runs them", async () => {
    const process = new FakeHarnessProcess();
    const events: NativeExecutionEvent[] = [];
    process.reply = (frame) => {
      if (frame.method === "turn/interrupt") process.receive({ id: frame.id, result: {} });
      if (frame.method === "initialize") process.receive({ id: frame.id, result: {} });
      if (frame.method === "thread/start")
        process.receive({
          id: frame.id,
          result: {
            thread: { id: "native-thread" },
            cwd: process.workspace,
            approvalPolicy: "never",
            approvalsReviewer: "user",
            sandbox: { type: "dangerFullAccess" },
          },
        });
      if (frame.method === "turn/start") {
        process.receive({ id: frame.id, result: { turn: { id: "native-turn" } } });
        process.receive({
          method: "item/started",
          params: {
            threadId: "native-thread",
            turnId: "native-turn",
            item: { id: "tool-1", type: "commandExecution", command: "touch result.txt" },
          },
        });
        process.receive({
          method: "item/agentMessage/delta",
          params: { threadId: "other-thread", delta: "private" },
        });
        process.receive({
          method: "item/agentMessage/delta",
          params: { threadId: "native-thread", turnId: "native-turn", delta: "Done" },
        });
        process.receive({
          method: "thread/tokenUsage/updated",
          params: {
            threadId: "native-thread",
            turnId: "native-turn",
            tokenUsage: { total: { inputTokens: 120, outputTokens: 14 } },
          },
        });
        process.receive({
          method: "turn/completed",
          params: { threadId: "native-thread", turn: { id: "native-turn", status: "completed" } },
        });
      }
    };
    await createHostCodexDriver(process, "test", (event) => events.push(event)).start(
      startRequest(),
    );
    expect(events.map((event) => event.type)).toEqual([
      "session",
      "operation",
      "text",
      "usage",
      "completed",
    ]);
    expect(events).toContainEqual({ type: "text", text: "Done" });
    expect(events).toContainEqual({
      type: "usage",
      scope: "session",
      inputTokens: 120,
      outputTokens: 14,
      costUsd: null,
    });
    expect(process.sent.map((frame) => frame.method)).toEqual([
      "initialize",
      "initialized",
      "thread/start",
      "turn/start",
    ]);
  });

  it("requires the original approval and sends a once-only decision exactly once", async () => {
    const process = new FakeHarnessProcess();
    const events: NativeExecutionEvent[] = [];
    process.reply = (frame) => {
      if (frame.method === "turn/interrupt") process.receive({ id: frame.id, result: {} });
      if (frame.method === "initialize") process.receive({ id: frame.id, result: {} });
      if (frame.method === "thread/start")
        process.receive({
          id: frame.id,
          result: {
            thread: { id: "thread" },
            cwd: process.workspace,
            approvalPolicy: "never",
            approvalsReviewer: "user",
            sandbox: { type: "dangerFullAccess" },
          },
        });
      if (frame.method === "turn/start")
        process.receive({ id: frame.id, result: { turn: { id: "turn" } } });
    };
    const driver = createHostCodexDriver(process, "test", (event) => events.push(event));
    await driver.start(startRequest());
    process.receive({
      id: "approval-7",
      method: "item/commandExecution/requestApproval",
      params: { threadId: "thread", command: "write output" },
    });
    const ask = events.find((event) => event.type === "interaction");
    if (ask?.type !== "interaction") throw new Error("Expected approval");
    expect(await driver.respond("another-request", "allow")).toBe(false);
    expect(await driver.respond(ask.request.id, "allow")).toBe(true);
    expect(await driver.respond(ask.request.id, "allow")).toBe(true);
    expect(await driver.respond(ask.request.id, "deny")).toBe(false);
    expect(process.sent.filter((frame) => frame.id === "approval-7")).toEqual([
      { jsonrpc: "2.0", id: "approval-7", result: { decision: "accept" } },
    ]);
    process.receive({
      id: "credential-form",
      method: "mcpServer/elicitation/request",
      params: {
        threadId: "thread",
        turnId: "turn",
        mode: "form",
        requestedSchema: { type: "object", properties: { token: { type: "string" } } },
      },
    });
    await tick();
    expect(process.sent.at(-1)).toMatchObject({
      id: "credential-form",
      result: { action: "decline" },
    });
    const questions = [{ id: "policy", question: "Which policy?", options: [{ label: "Allow" }] }];
    process.receive({
      id: "question",
      method: "item/tool/requestUserInput",
      params: { threadId: "thread", questions },
    });
    const question = events.at(-1);
    if (question?.type !== "interaction") throw new Error("Expected question");
    expect(question.request.kind).toBe("question");
    expect(await driver.respond(question.request.id, "A custom answer")).toBe(true);
    expect(process.sent.at(-1)?.result).toEqual({
      answers: { policy: { answers: ["A custom answer"] } },
    });
    process.receive({
      id: "multiple-questions",
      method: "item/tool/requestUserInput",
      params: {
        threadId: "thread",
        questions: [...questions, { id: "other", question: "Other?" }],
      },
    });
    await tick();
    expect(process.sent.at(-1)?.error).toMatchObject({ code: -32601 });
    await driver.cancel();
  });
});
