// Differential check for the B14 page bridge: the ArkTS port against @rakazo/core's parsers,
// plus the trust boundary the preview adds (only the host-owned document may talk to the bridge).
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

  it("drops a top-level __proto__ key that core's client filter keeps", () => {
    // zod's record check skips an own "__proto__" key, so core sends it and the server strips it.
    // The port applies the contract's key pattern itself: keeping it could set an object's prototype.
    const state = JSON.parse(
      '{"type":"rakazo-page:state","values":{"__proto__":{"polluted":true},"tab":"home"}}',
    );
    expect(Object.keys(coreStateRequest(state) ?? {})).toEqual(["__proto__", "tab"]);
    expect(bridge.pageStateRequest(state)).toEqual({ tab: "home" });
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
