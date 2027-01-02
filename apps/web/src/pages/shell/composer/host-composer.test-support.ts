import type { Bot, Me, ThreadMessage, ThreadSnapshot } from "@rakazo/contracts";
import { act } from "react";
import { expect, it, onTestFinished, vi } from "vitest";
import { uploadArtifactFile } from "../../../lib/pages/artifact-open";
import type { useComposerActions } from "./use-composer-actions";

type Mock = ReturnType<typeof vi.fn>;
type Fixture = {
  current: () => ReturnType<typeof useComposerActions>;
  rpc: {
    threads: { send: Mock; sendWithRoutines: Mock; stop: Mock; retry: Mock };
    artifacts: { create: Mock };
  };
};

function chat(extras: { sideThreadId?: string; chainReplyId?: string } = {}) {
  return {
    me: { spaceId: "fixture-space" } as Me,
    bots: [{ id: "bot-1", threadId: "main" } as Bot],
    snapshot: {
      botId: "bot-1",
      threadId: extras.sideThreadId ?? "main",
      messages: [],
    } as unknown as ThreadSnapshot,
    extras,
  };
}

function device(selected = true) {
  const harness = {
    selection: vi.fn(async () => (selected ? { profileId: "device" } : null)),
    send: vi.fn(async () => ({ runId: "device-run", taskId: "device-task", seq: 1 })),
    answer: vi.fn(async () => true),
    stop: vi.fn(),
  };
  Object.assign(window, { rakazoDesktop: { ...window.rakazoDesktop, harness } });
  onTestFinished(() => {
    delete window.rakazoDesktop;
  });
  return harness;
}

export function testHostComposer(mount: (input: ReturnType<typeof chat>) => Fixture) {
  it.each([true, false])(
    "routes a retry using the current device selection (%s)",
    async (selected) => {
      const harness = device(selected);
      const input = chat();
      input.me.userId = "user-1";
      input.snapshot.run = {
        id: "failed",
        status: "failed",
        trigger: "user",
        userId: input.me.userId,
        error: "terminated",
        retryable: true,
      } as ThreadSnapshot["run"];
      const { current, rpc } = mount(input);
      expect(current().retryRun).toBeDefined();
      await act(async () => current().retryRun?.());
      expect(harness.selection).toHaveBeenCalledWith({ spaceId: "fixture-space", botId: "bot-1" });
      if (selected) {
        expect(current().sendError).toContain("this device");
        expect(rpc.threads.retry).not.toHaveBeenCalled();
        expect(harness.send).not.toHaveBeenCalled();
      } else {
        expect(rpc.threads.retry).toHaveBeenCalledWith({ botId: "bot-1", runId: "failed" });
      }
    },
  );

  it.each([undefined, "side"])(
    "keeps device sends and stops in the displayed chat (%s)",
    async (sideThreadId) => {
      const { send, stop } = device();
      const { current, rpc } = mount(chat({ sideThreadId }));
      const target = {
        spaceId: "fixture-space",
        botId: "bot-1",
        expectedThreadId: sideThreadId ?? "main",
      };
      await act(async () =>
        expect(await current().sendMessage("hello", [], "device-nonce")).toBe(true),
      );
      expect(send).toHaveBeenCalledExactlyOnceWith({
        ...target,
        sideThreadId,
        text: "hello",
        clientNonce: "device-nonce",
      });
      expect(rpc.threads.send).not.toHaveBeenCalled();
      await act(async () => current().stopRun());
      expect(stop).toHaveBeenCalledExactlyOnceWith(target);
      expect(rpc.threads.stop).toHaveBeenCalledExactlyOnceWith({
        botId: "bot-1",
        sideThreadId,
        expectedThreadId: target.expectedThreadId,
      });
    },
  );

  it("keeps a reply-chain draft until it can be sent with its parent", async () => {
    const { selection, send } = device();
    const { current, rpc } = mount(chat({ chainReplyId: "parent" }));
    const submit = () => current().sendMessage("Follow-up", [], "reply-nonce");
    await act(async () => expect(await submit()).toBe(false));
    expect(current().sendError).toBeTruthy();
    expect(send).not.toHaveBeenCalled();
    expect(rpc.threads.send).not.toHaveBeenCalled();

    selection.mockResolvedValueOnce(null);
    await act(async () => expect(await submit()).toBe(true));
    expect(rpc.threads.send).toHaveBeenCalledExactlyOnceWith(
      expect.objectContaining({ text: "Follow-up", replyToMessageId: "parent" }),
    );
  });

  it("keeps quote-only replies armed when the device cannot send them", async () => {
    const { send } = device();
    const { current, rpc } = mount(chat());
    const parent = { id: "parent", threadId: "main" } as ThreadMessage;
    act(() => current().addQuote(parent, "excerpt"));
    await act(async () => expect(await current().sendMessage("", [], "quote-nonce")).toBe(false));
    expect(current().replyQuotes).toEqual([{ message: parent, text: "excerpt" }]);
    expect(send).not.toHaveBeenCalled();
    expect(rpc.threads.send).not.toHaveBeenCalled();
  });

  it.each(["@digest", "@digest with notes"])(
    "requires the built-in agent before starting a routine (%s)",
    async (draft) => {
      const { selection, send } = device();
      const { current, rpc } = mount(chat());
      const routine = { kind: "routine" as const, id: "digest-id", name: "digest" };
      const submit = () => current().sendMessage(draft, [routine], "routine-nonce");
      await act(async () => expect(await submit()).toBe(false));
      expect(current().sendError).toBeTruthy();
      expect(send).not.toHaveBeenCalled();
      expect(rpc.threads.sendWithRoutines).not.toHaveBeenCalled();
      expect(rpc.threads.send).not.toHaveBeenCalled();

      selection.mockResolvedValueOnce(null);
      rpc.threads.sendWithRoutines.mockResolvedValueOnce({ routineRunIds: ["run"] });
      await act(async () => expect(await submit()).toBe(true));
      expect(selection).toHaveBeenCalledTimes(2);
      expect(rpc.threads.sendWithRoutines).toHaveBeenCalledExactlyOnceWith(
        expect.objectContaining({ routineIds: [routine.id], clientNonce: "routine-nonce" }),
      );
    },
  );

  it.each(["selection", "send"] as const)(
    "never falls back to the built-in agent after device %s fails",
    async (failure) => {
      const harness = device();
      harness[failure].mockRejectedValue(new Error("Device unavailable"));
      const { current, rpc } = mount(chat());
      await act(async () =>
        expect(await current().sendMessage("hello", [], "device-nonce")).toBe(false),
      );
      expect(harness[failure]).toHaveBeenCalledOnce();
      expect(current().sendError).toBeTruthy();
      expect(rpc.threads.send).not.toHaveBeenCalled();
      expect(rpc.threads.sendWithRoutines).not.toHaveBeenCalled();
    },
  );

  it("never sends a device approval through the ordinary answer route", async () => {
    const { answer } = device();
    const { current, rpc } = mount(chat({ sideThreadId: "side" }));
    const server = vi.fn();
    Object.assign(rpc.threads, { answer: server });
    const message = {
      id: "question",
      runId: "run",
      blocks: [{ kind: "ask", text: "Proceed?", nativeRequestId: "request" }],
    } as ThreadMessage;
    const input = { runId: message.runId, messageId: message.id, answer: "allow" };
    await current().answerMessage(message, input.answer);
    expect(answer).toHaveBeenCalledExactlyOnceWith(input);
    expect(server).not.toHaveBeenCalled();
    answer.mockRejectedValueOnce(new Error("Disconnected"));
    await expect(current().answerMessage(message, input.answer)).rejects.toThrow("Disconnected");
    expect(server).not.toHaveBeenCalled();
    answer.mockResolvedValueOnce(false);
    await expect(current().answerMessage(message, input.answer)).rejects.toThrow();
    expect(server).not.toHaveBeenCalled();
    await current().answerMessage(
      { ...message, blocks: [{ kind: "ask", text: "Continue?" }] },
      input.answer,
    );
    expect(server).toHaveBeenCalledExactlyOnceWith({
      ...input,
      botId: "bot-1",
      sideThreadId: "side",
    });
  });

  it("keeps unsupported attachments local when a device agent is selected", async () => {
    const { send } = device();
    const { current, rpc } = mount(chat());
    const file = new File(["fixture"], "fixture.txt", { type: "text/plain" });
    act(() => void current().onAttachmentPick([file]));
    await act(async () =>
      expect(await current().sendMessage("hello", [], "device-nonce")).toBe(false),
    );
    expect(current().activePendingAttachments).toHaveLength(1);
    expect(uploadArtifactFile).not.toHaveBeenCalled();
    expect(rpc.artifacts.create).not.toHaveBeenCalled();
    expect(send).not.toHaveBeenCalled();
    expect(rpc.threads.send).not.toHaveBeenCalled();
  });
}

export function testHostPointAsk(mount: () => Promise<Fixture>) {
  it.each([true, false])(
    "uploads picks to the server only without a selected local agent (selected: %s)",
    async (selected) => {
      const { current, rpc } = await mount();
      const { selection, send } = device(selected);
      vi.mocked(uploadArtifactFile).mockResolvedValue({ id: "artifact-crop" });
      rpc.threads.send.mockResolvedValue({ runId: "run-1", taskId: "task-1" });

      await act(async () => {
        expect(await current().sendMessage("Which is closer?", [], "nonce-1")).toBe(!selected);
      });
      expect(selection).toHaveBeenCalledWith({ botId: "bot-1", spaceId: "space-1" });
      expect(send).not.toHaveBeenCalled();
      if (selected) {
        expect(uploadArtifactFile).not.toHaveBeenCalled();
        expect(rpc.threads.send).not.toHaveBeenCalled();
        expect(current().sendError).toBeTruthy();
      } else {
        expect(uploadArtifactFile).toHaveBeenCalledOnce();
        expect(rpc.threads.send).toHaveBeenCalledExactlyOnceWith(
          expect.objectContaining({ botId: "bot-1", artifactIds: ["artifact-crop"] }),
        );
      }
    },
  );
}
