// @vitest-environment ctrl-dom
import { i18n } from "@lingui/core";
import { deferred } from "@rakazo/core/test-async";
import { act } from "react";
import { expect, it, vi } from "vitest";
import { createQueryRoot } from "../../../lib/query/query-root.test-support";
import { useSideChats } from "./use-side-chats";

it.each(["device", "server", "disconnected"])(
  "keeps the first question in its original Space and side chat (%s)",
  async (target) => {
    i18n.loadAndActivate({ locale: "en", messages: {} });
    const pending = deferred<{ id: string }>();
    const selection = vi.fn(async () => (target === "server" ? null : { profileId: "device" }));
    const send = vi.fn();
    if (target === "disconnected") send.mockRejectedValue(new Error("Disconnected"));
    Object.assign(window, { rakazoDesktop: { harness: { selection, send } } });
    const server = vi.fn();
    const rpc = {
      threads: { startSideChat: () => pending.promise, sideChats: async () => [], send: server },
    } as unknown as Parameters<typeof useSideChats>[0];
    const root = createQueryRoot(document.createElement("div"));
    let start: ReturnType<typeof useSideChats>["start"];
    function Chat({ id }: { id: string }) {
      const view = {
        activeSnapshot: { botId: id, threadId: id },
        transcript: { messages: [{ id: "anchor" }] },
      } as unknown as Parameters<typeof useSideChats>[2];
      start = useSideChats(rpc, "user", view, vi.fn(), `space-${id}`).start;
      return null;
    }
    try {
      act(() => root.render(<Chat id="a" />));
      const started = start!("question", "nonce");
      act(() => root.render(<Chat id="b" />));
      await act(async () => {
        pending.resolve({ id: "side" });
        expect(await started).toBe(target !== "disconnected");
      });
      const question = {
        botId: "a",
        sideThreadId: "side",
        expectedThreadId: "side",
        text: "question",
        clientNonce: "nonce",
      };
      expect(selection).toHaveBeenCalledExactlyOnceWith({ botId: "a", spaceId: "space-a" });
      if (target === "server") {
        expect(server).toHaveBeenCalledExactlyOnceWith(question);
        expect(send).not.toHaveBeenCalled();
      } else {
        expect(send).toHaveBeenCalledExactlyOnceWith({ ...question, spaceId: "space-a" });
        expect(server).not.toHaveBeenCalled();
      }
    } finally {
      delete window.rakazoDesktop;
      act(() => root.unmount());
      root.queryClient.clear();
    }
  },
);
