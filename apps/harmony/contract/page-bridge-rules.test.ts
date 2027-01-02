// Differential check for the B14 page bridge: the ArkTS port against @rakazo/core's parsers,
// plus the trust boundary the preview adds (only the host-owned document may talk to the bridge).
import { readFileSync } from "node:fs";
import { stripTypeScriptTypes } from "node:module";
import { runInNewContext } from "node:vm";
import {
  pageAskAnswer as coreAskAnswer,
  pageAskRequest as coreAskRequest,
  pageCopyRequest as coreCopyRequest,
  pageLinkRequest as coreLinkRequest,
  pageReplyText as coreReplyText,
  pageReviewSections as coreReviewSections,
  pageRoutineActionRequest as coreRoutine,
  pageSelectionRequest as coreSelection,
  pageSourceAnswer as coreSourceAnswer,
  pageSourceRequest as coreSourceRequest,
  pageStateRequest as coreStateRequest,
} from "@rakazo/core";
import { describe, expect, it } from "vitest";
import { bridge, lists } from "./pages-port-test-support";

const DOC = "botone-artifact://preview/7.html";

describe("page bridge rules port", () => {
  it("matches core ask and routine parsers", () => {
    for (const data of [
      { type: "rakazo-page:ask", id: "a1", text: "  revenue?  " },
      { type: "rakazo-page:ask", id: "", text: "x" },
      { type: "rakazo-page:ask", id: "a2", text: "   " },
      { type: "rakazo-page:ask", id: "a2", text: "x".repeat(2001) },
      { type: "rakazo-page:ask", id: 7, text: "x" },
      { type: "rakazo-page:other", id: "a2", text: "x" },
      "nope",
      null,
      [],
    ]) {
      expect(bridge.pageAskRequest(data as object)).toEqual(coreAskRequest(data));
    }
    expect(bridge.pageAskAnswer("a1", "ok")).toEqual(coreAskAnswer("a1", "ok"));
    expect(bridge.pageAskAnswer("a1", null)).toEqual(coreAskAnswer("a1", null));
    for (const id of ["routine-daily", "a".repeat(129), "", "bad id", 5]) {
      const data = { type: "rakazo-page:run-routine", id };
      expect(bridge.pageRoutineActionRequest(data)).toBe(coreRoutine(data));
    }
  });

  it("matches core source, copy, link and reply parsers", () => {
    for (const id of ["src-1", "", "x".repeat(65)]) {
      const data = { type: "rakazo-page:source-fetch", id };
      expect(bridge.pageSourceRequest(data)).toEqual(coreSourceRequest(data));
    }
    expect(bridge.pageSourceRequest({ type: "rakazo-page:source" })).toBeNull();
    for (const data of [
      { type: "rakazo-page:copy", id: "c1", text: "hello" },
      { type: "rakazo-page:copy", id: "c1", text: "" },
      { type: "rakazo-page:copy", id: "c1", text: "x".repeat(20001) },
      { type: "rakazo-page:copy", id: "c1", text: 5 },
      { type: "rakazo-page:copy", id: "", text: "x" },
      { type: "rakazo-page:copy", id: "x".repeat(65), text: "x" },
    ]) {
      expect(bridge.pageCopyRequest(data as object)).toEqual(coreCopyRequest(data as object));
    }
    // The port is at least as strict as core: no blank or control character anywhere, an
    // http(s) address needs a host, and mailto needs a recipient.
    for (const url of ["https://example.com/safe", "http://example.com", "mailto:a@example.com"]) {
      expect(bridge.pageLinkRequest({ type: "rakazo-page:open-link", url })).toBe(url);
      expect(coreLinkRequest({ type: "rakazo-page:open-link", url })).not.toBeNull();
    }
    for (const url of [
      "javascript:alert(1)",
      "data:text/html,<script>alert(1)</script>",
      "file:///etc/passwd",
      "vbscript:msgbox(1)",
      "intent://x#Intent;end",
      "not a url",
      "https://",
      "mailto:",
      " https://example.com",
      "https://ex ample.com",
      "https://example.com/\n",
      `https://example.com/${"x".repeat(4096)}`,
    ]) {
      expect(bridge.pageLinkRequest({ type: "rakazo-page:open-link", url })).toBeNull();
    }
    for (const text of ["  a\n b ", "x".repeat(301), "", 5, undefined]) {
      expect(bridge.pageReplyText(text)).toEqual(coreReplyText(text));
    }
  });

  it("matches core source answers", () => {
    for (const result of [
      null,
      { error: "not_connected" },
      { error: "unknown" },
      { error: 5 },
      { value: { total: 1 }, asOf: "2026-01-01T00:00:00.000Z" },
      { value: "x", asOf: "yesterday" },
      { value: null },
    ]) {
      expect(bridge.pageSourceAnswer("s", result as never)).toEqual(
        coreSourceAnswer("s", result as never),
      );
    }
    expect(bridge.pageSourceAnswer("s", { value: "x".repeat(300_000) })).toEqual(
      coreSourceAnswer("s", { value: "x".repeat(300_000) }),
    );
  });

  it("matches core state parser on both sides of its byte limit", () => {
    for (const values of [
      { tab: "home" },
      { n: 1, ok: true, none: null },
      { "": 1 },
      {},
      { nested: { a: 1 } },
      { big: "x".repeat(70_000) },
    ]) {
      const data = { type: "rakazo-page:state", values };
      expect(bridge.pageStateRequest(JSON.parse(JSON.stringify(data)))).toEqual(
        coreStateRequest(JSON.parse(JSON.stringify(data))),
      );
    }
    // A surrogate pair is four bytes where JSON writes a lone one as an ASCII escape: one byte decides each case.
    for (const prefix of ["\ud800é", "\ud800", "😀", "a"]) {
      const stateOf = (bytes: number) => {
        const head = Buffer.byteLength(JSON.stringify({ lone: prefix }));
        const data = {
          type: "rakazo-page:state",
          values: { lone: `${prefix}${"a".repeat(bytes - head)}` },
        };
        return JSON.parse(JSON.stringify(data));
      };
      expect(Buffer.byteLength(JSON.stringify(stateOf(65_536).values))).toBe(65_536);
      expect(coreStateRequest(stateOf(65_536))).not.toBeNull();
      expect(bridge.pageStateRequest(stateOf(65_536))).toEqual(coreStateRequest(stateOf(65_536)));
      expect(bridge.pageStateRequest(stateOf(65_537))).toEqual(
        coreStateRequest(stateOf(65_537)) ?? null,
      );
    }
  });

  it("keeps the valid entries of a mixed batch exactly as core does", () => {
    // The sender clears what it sent, so an entry dropped here is never resent.
    const cases: Array<[Record<string, unknown>, Record<string, unknown> | null]> = [
      [{ note: "kept", huge: "x".repeat(70_000), deep: [[[[[[[1]]]]]]] }, { note: "kept" }],
      [{ note: "kept", deep: [[[[[[[1]]]]]]] }, { note: "kept" }],
      [{ a: "x".repeat(40_000), b: "y".repeat(40_000) }, null],
      [
        { note: "kept", "bad key": 1, n: 2 },
        { note: "kept", n: 2 },
      ],
    ];
    for (const [values, expected] of cases) {
      const data = JSON.parse(JSON.stringify({ type: "rakazo-page:state", values }));
      expect(coreStateRequest(data)).toEqual(expected);
      expect(bridge.pageStateRequest(data)).toEqual(expected);
    }
  });

  it("refuses reserved state keys at every object and array depth", () => {
    // These JSON fields stay own properties, unlike __proto__ in an object literal.
    for (const key of ["__proto__", "constructor", "prototype"]) {
      const field = `"${key}":{"polluted":true}`;
      for (const values of [
        `{${field},"tab":"home"}`,
        `{"nested":{${field}},"tab":"home"}`,
        `{"nested":[{"child":{${field}}}],"tab":"home"}`,
      ]) {
        const raw = `{"type":"rakazo-page:state","values":${values}}`;
        expect(bridge.pageStateRequest(JSON.parse(raw))).toBeNull();
        expect(bridge.trustedPageBridgePayload(raw, DOC, DOC)).toBeNull();
      }
    }
    const values = {
      constructorCount: 1,
      nested: [{ prototypeName: "chart", __proto__suffix: true, none: null }],
    };
    expect(bridge.pageStateRequest({ type: "rakazo-page:state", values })).toEqual(values);
    expect(({} as Record<string, unknown>).polluted).toBeUndefined();
  });

  it("matches core selection parser", () => {
    for (const data of [
      { type: "rakazo-page:comment", section: "Revenue", text: "100" },
      { type: "rakazo-page:comment", section: " Revenue ", text: " 100 ", sectionOccurrence: 2 },
      { type: "rakazo-page:comment", section: "Revenue", text: "100", sectionOccurrence: 0 },
      { type: "rakazo-page:comment", section: "Revenue", text: "100", sectionOccurrence: 80 },
      { type: "rakazo-page:comment", section: "Revenue", text: "100", sectionOccurrence: -1 },
      { type: "rakazo-page:comment", section: "Revenue", text: "100", sectionOccurrence: 1.5 },
      { type: "rakazo-page:comment", text: "100" },
      { type: "rakazo-page:comment", section: "Revenue", text: "   " },
      { type: "rakazo-page:comment", section: "Revenue", text: "x".repeat(1001) },
      { type: "rakazo-page:comment", section: "x".repeat(201), text: "100" },
    ]) {
      expect(bridge.pageSelectionRequest(data as object)).toEqual(
        coreSelection(data as object) ?? null,
      );
    }
  });

  it("matches core review sections", () => {
    for (const data of [
      { type: "rakazo-page:sections", sections: ["Revenue", " Revenue ", "", "Costs"] },
      {
        type: "rakazo-page:sections",
        sections: [],
        anchors: [
          { section: "Revenue", sectionOccurrence: 0 },
          { section: "Revenue" },
          { section: "Revenue", sectionOccurrence: 1 },
          { section: "Revenue", sectionOccurrence: 1 },
          { section: "Costs", sectionOccurrence: 99 },
          { section: 5 },
        ],
      },
      { type: "rakazo-page:other", sections: ["x"] },
      { type: "rakazo-page:sections" },
    ]) {
      expect(bridge.pageReviewSections(data as object)).toEqual(
        coreReviewSections(data as object) ?? null,
      );
    }
  });

  it("drops bridge traffic that did not come from the preview document", () => {
    const inner = JSON.stringify({ type: "rakazo-page:state", values: { tab: "home" } });
    expect(bridge.trustedPageBridgePayload(inner, DOC, DOC)).toEqual(JSON.parse(inner));
    const envelope = JSON.stringify({ pageUrl: DOC, data: inner });
    for (const frame of [
      "https://evil.test",
      "about:blank",
      "",
      "botone-artifact://preview/6.html",
    ]) {
      expect(bridge.trustedPageBridgePayload(inner, frame, DOC)).toBeNull();
      expect(bridge.trustedPageBridgePayload(envelope, frame, DOC)).toBeNull();
    }
    expect(bridge.trustedPageBridgePayload(envelope, DOC, DOC)).toBeNull();
    expect(
      bridge.trustedPageBridgePayload(inner, "https://evil.test", "https://evil.test"),
    ).toBeNull();
    expect(bridge.trustedPageBridgePayload("not json", DOC, DOC)).toBeNull();
  });

  it("admits Page Kit messages but refuses extra fields before dispatch", () => {
    const read = { type: "rakazo-page:list", id: "l1", source: "tasks", read: { cursor: "next" } };
    const change = { kind: "delete", recordId: "record-1" };
    for (const payload of [
      { type: "rakazo-page:ask", id: "a1", text: "Totals?" },
      { type: "rakazo-page:comment", section: "Revenue", text: "100", sectionOccurrence: 0 },
      { type: "rakazo-page:copy", id: "c1", text: "100" },
      read,
      { type: "rakazo-page:list", id: "l2", source: "tasks", change },
      { type: "rakazo-page:open-link", url: "https://example.com/" },
      { type: "rakazo-page:reply", text: "Discuss" },
      { type: "rakazo-page:run-routine", id: "daily" },
      { type: "rakazo-page:sections", sections: ["Sales"] },
      {
        type: "rakazo-page:sections",
        sections: ["Sales"],
        anchors: [{ section: "Sales", sectionOccurrence: 0 }],
      },
      { type: "rakazo-page:source-fetch", id: "metrics" },
      { type: "rakazo-page:state", values: { tab: "home" } },
    ]) {
      expect(bridge.trustedPageBridgePayload(JSON.stringify(payload), DOC, DOC)).toEqual(payload);
      const extra = { ...payload, extra: true };
      expect(bridge.trustedPageBridgePayload(JSON.stringify(extra), DOC, DOC)).toBeNull();
    }
    expect(lists.pageListRequest({ ...read, change })).toBeNull();
    expect(lists.pageListRequest({ ...read, extra: true })).toBeNull();
    expect(
      bridge.pageAskRequest({ type: "rakazo-page:ask", id: "a1", text: "x", extra: true }),
    ).toBeNull();
    // A newer runtime may add a field to an anchor; upstream reads the known ones and keeps going.
    const anchors = {
      type: "rakazo-page:sections",
      sections: ["Sales"],
      anchors: [{ section: "Sales", sectionOccurrence: 0, newer: true }],
    };
    expect(bridge.trustedPageBridgePayload(JSON.stringify(anchors), DOC, DOC)).toEqual(anchors);
    expect(bridge.pageReviewSections(anchors)).toEqual([
      { section: "Sales", sectionOccurrence: 0 },
    ]);
  });

  it("executes the actual window bridge and rejects wrong frame or origin", () => {
    const source = readFileSync(
      new URL(
        "../entry/src/main/ets/features/web/sandboxed-html/PageSandboxedHtmlPreview.ets",
        import.meta.url,
      ),
      "utf8",
    );
    const script = source.match(
      /const FORWARD_WINDOW_MESSAGES = `<script>([\s\S]*?)<\/script>`;/,
    )?.[1];
    if (!script) throw new Error("The window bridge moved");
    type Event = { source: unknown; origin: string; data: unknown };
    const sent: string[] = [];
    const replies: unknown[] = [];
    const listeners: Array<(event: Event) => void> = [];
    const window = {
      origin: "null",
      top: {} as unknown,
      addEventListener: (_type: string, callback: (event: Event) => void) => {
        listeners.push(callback);
      },
      __rakazoPage: { postMessage: (raw: string) => sent.push(raw) },
      postMessage: (message: unknown) => replies.push(message),
    };
    runInNewContext(script, { window });
    expect(listeners).toHaveLength(0);
    window.top = window;
    runInNewContext(script, { window });
    expect(listeners).toHaveLength(1);
    const emit = listeners[0]!;
    const data = { type: "rakazo-page:state", values: { tab: "home" } };
    emit({ source: {}, origin: window.origin, data });
    emit({ source: window, origin: "https://evil.test", data });
    emit({ source: null, origin: window.origin, data });
    expect(sent).toEqual([]);
    emit({ source: window, origin: window.origin, data });
    expect(sent).toEqual([JSON.stringify(data)]);
  });

  it("does not deliver a deferred native reply to a replacement or closed document", () => {
    const source = readFileSync(
      new URL(
        "../entry/src/main/ets/features/web/sandboxed-html/PageSandboxedHtmlPreview.ets",
        import.meta.url,
      ),
      "utf8",
    );
    const body = source.match(/class PagePreviewBridge \{[\s\S]*?\n\}/)?.[0];
    if (!body) throw new Error("The native preview bridge moved");
    type Answer = (message: unknown) => void;
    const proxy = runInNewContext(stripTypeScriptTypes(`${body}\nnew PagePreviewBridge();`), {
      trustedPageBridgePayload: bridge.trustedPageBridgePayload,
    }) as {
      documentUrl: string;
      controller: {
        getLastJavascriptProxyCallingFrameUrl: () => string;
        postMessage: (data: string) => void;
      } | null;
      listener: ((data: unknown, reply: Answer) => void) | null;
      postMessage: (raw: string) => void;
    };
    const delivered: string[] = [];
    const pending: Answer[] = [];
    proxy.documentUrl = DOC;
    proxy.controller = {
      getLastJavascriptProxyCallingFrameUrl: () => proxy.documentUrl,
      runJavaScript: (script: string) => {
        delivered.push(script);
        return Promise.resolve();
      },
    };
    proxy.listener = (_data, reply) => pending.push(reply);
    const payload = JSON.stringify({ type: "rakazo-page:ask", id: "a1", text: "question" });
    proxy.postMessage(payload);
    proxy.documentUrl = bridge.previewDocumentUrl(8);
    pending[0]?.(bridge.pageAskAnswer("a1", "old"));
    expect(delivered).toEqual([]);
    proxy.postMessage(payload);
    const current = bridge.pageAskAnswer("a1", "current");
    pending[1]?.(current);
    expect(delivered).toHaveLength(1);
    const parseArg = delivered[0]!.match(/JSON\.parse\((.+)\), '\*'\)$/)?.[1];
    if (!parseArg) throw new Error(delivered[0]);
    expect(JSON.parse(JSON.parse(parseArg))).toEqual(current);
    proxy.postMessage(payload);
    expect(pending).toHaveLength(3);
    proxy.listener = null;
    proxy.controller = null;
    pending[2]?.(bridge.pageAskAnswer("a1", "closed"));
    expect(delivered).toHaveLength(1);
  });

  it("gives no parser a hold on markup or unknown message types", () => {
    for (const raw of [
      "<script>alert(1)</script>",
      JSON.stringify({ type: "<img onerror=alert(1)>" }),
      JSON.stringify({ type: "rakazo-page:script", id: "x", text: "y", url: "https://evil.test" }),
    ]) {
      expect(bridge.trustedPageBridgePayload(raw, DOC, DOC)).toBeNull();
      const message = bridge.pageMessage(raw);
      expect(bridge.pageAskRequest(message)).toBeNull();
      expect(bridge.pageSourceRequest(message)).toBeNull();
      expect(bridge.pageStateRequest(message)).toBeNull();
      expect(bridge.pageSelectionRequest(message)).toBeNull();
      expect(bridge.pageRoutineActionRequest(message)).toBeNull();
      expect(bridge.pageLinkRequest(message)).toBeNull();
      expect(bridge.pageCopyRequest(message)).toBeNull();
      expect(lists.pageListRequest(message)).toBeNull();
    }
  });
});
