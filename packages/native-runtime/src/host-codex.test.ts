import type { NativeExecutionEvent } from "@rakazo/adapter-kit";
import { describe, expect, it } from "vitest";
import { createHostCodexDriver } from "./codex.js";
import { FakeHarnessProcess, startRequest, tick } from "./protocol.test-support.js";

describe("host sandbox policy", () => {
  const sandbox = { type: "dangerFullAccess" };
  function fixture(overrides: Record<string, unknown> = {}) {
    const process = new FakeHarnessProcess();
    process.reply = (frame) => {
      if (frame.method === "initialize") process.receive({ id: frame.id, result: {} });
      if (frame.method === "thread/start" || frame.method === "thread/resume")
        process.receive({
          id: frame.id,
          result: {
            thread: { id: "thread" },
            cwd: process.workspace,
            approvalPolicy: "never",
            approvalsReviewer: "user",
            sandbox,
            ...overrides,
          },
        });
      if (frame.method === "turn/start")
        process.receive({ id: frame.id, result: { turn: { id: "turn" } } });
      if (frame.method === "turn/interrupt") process.receive({ id: frame.id, result: {} });
    };
    return process;
  }

  it.each([false, true])("uses the local account permissions when resuming=%s", async (resume) => {
    const process = fixture();
    const driver = createHostCodexDriver(process, "test", () => {});
    await driver.start(
      startRequest(resume ? { session: { id: "thread", engineVersion: "test" } } : {}),
    );
    const thread = process.sent.find((frame) =>
      ["thread/start", "thread/resume"].includes(String(frame.method)),
    );
    expect(thread?.params).toMatchObject({
      approvalPolicy: "never",
      approvalsReviewer: "user",
      sandbox: "danger-full-access",
    });
    expect(process.sent.find((frame) => frame.method === "turn/start")?.params).toMatchObject({
      approvalPolicy: "never",
      approvalsReviewer: "user",
      sandboxPolicy: sandbox,
    });
    await driver.cancel();
  });

  it("routes only platform tools through the device grant without granting remote computer tools", async () => {
    const process = fixture();
    process.platformTool = async (_id, name) => name;
    const driver = createHostCodexDriver(process, "test", () => {});
    await driver.start(startRequest());
    expect(process.sent.find((frame) => frame.method === "thread/start")?.params).toMatchObject({
      sandbox: "danger-full-access",
      dynamicTools: [{ name: "find_tool" }, { name: "use_tool" }],
    });
    for (const tool of ["find_tool", "computer_execute"]) {
      process.receive({
        id: tool,
        method: "item/tool/call",
        params: { threadId: "thread", turnId: "turn", callId: tool, tool, arguments: {} },
      });
      await tick();
    }
    expect(process.sent.find((frame) => frame.id === "find_tool")?.result).toMatchObject({
      success: true,
      contentItems: [{ text: "find_tool" }],
    });
    expect(process.sent.find((frame) => frame.id === "computer_execute")?.error).toBeDefined();
    await driver.cancel();
  });

  it.each([
    { sandbox: { type: "workspaceWrite" } },
    { approvalPolicy: "on-request" },
    { approvalsReviewer: "auto_review" },
    { cwd: "/another-workspace" },
  ])("does not send a prompt when effective restrictions differ: %j", async (override) => {
    const process = fixture(override);
    const driver = createHostCodexDriver(process, "test", () => {});
    await expect(driver.start(startRequest())).rejects.toThrow("host_sandbox_not_confirmed");
    expect(process.sent.some((frame) => frame.method === "turn/start")).toBe(false);
    await driver.cancel();
  });

  it("requires a decision for an escalation and delivers a refusal to the engine", async () => {
    const process = fixture();
    const events: NativeExecutionEvent[] = [];
    const driver = createHostCodexDriver(process, "test", (event) => events.push(event));
    await driver.start(startRequest());
    process.receive({
      id: "escalation",
      method: "item/commandExecution/requestApproval",
      params: { threadId: "thread", turnId: "turn", command: "write outside workspace" },
    });
    await tick();
    const interaction = events.find((event) => event.type === "interaction");
    if (interaction?.type !== "interaction") throw new Error("Expected permission request");
    expect(process.sent.some((frame) => frame.id === "escalation")).toBe(false);
    await driver.respond(interaction.request.id, "deny");
    expect(process.sent.at(-1)).toMatchObject({
      id: "escalation",
      result: { decision: "decline" },
    });
    await driver.cancel();
  });
});
