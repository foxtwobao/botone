import { pageSharingLabel } from "@rakazo/i18n/page-review";
// Differential checks for the B14 page ports: review rules, list bridge, tap window, document
// builder and decoders against @rakazo/core and the real contract schemas.

import { PageSummarySchema, pageSourceErrorOf } from "@rakazo/contracts";
import {
  pageCommentActions as coreActions,
  pageSectionChoices as coreChoices,
  citationKey as coreCitationKey,
  pageCitationText as coreCitationText,
  pageReviewContent as coreContent,
  pageLink as corePageLink,
  pageReply as corePageReply,
  quotePageContent as coreQuote,
  pageCommentSubmission as coreSubmission,
  pageCommentTarget as coreTarget,
  createPageLists,
  createPageSourceFeed,
  pageViewerDocument,
  withSandboxedArtifactCsp,
} from "@rakazo/core";
import { flush } from "@rakazo/core/test-async";
import { describe, expect, it } from "vitest";
import {
  decoder,
  document,
  lists,
  mobilePages,
  review,
  rules,
  source,
} from "./pages-port-test-support";

type Json = Record<string, unknown>;

const summary: Json = {
  id: "page-1",
  title: "Weekly dashboard",
  botId: "bot-1",
  groupId: null,
  visibility: "private",
  currentVersion: 3,
  pinned: true,
  icon: null,
  iconColor: null,
  createdAt: "2026-12-01T08:00:00.000Z",
  updatedAt: "2026-12-30T08:00:00.000Z",
};

describe("page review rules port", () => {
  it("shows the page, the reported sections or the draft as core does", () => {
    const page = {
      owner: true,
      version: 3,
      currentVersion: 3,
      code: "<p>latest</p>",
      images: { logo: "image-1" },
    };
    const draft = { code: "<p>draft</p>", images: {} };
    for (const input of [
      { page: undefined, showingDraft: false },
      { page, showingDraft: false },
      { page, showingDraft: true, draft },
      { page: { ...page, owner: false }, showingDraft: true, draft },
      { page, showingDraft: true },
      { page, showingDraft: false, reported: { version: 3, sections: [{ section: "Revenue" }] } },
      { page, showingDraft: false, reported: { version: 2, sections: [{ section: "Old" }] } },
    ]) {
      const core = coreContent({ ...input, draft: "draft" in input ? input.draft : undefined });
      const ported = review.pageReviewContent({
        page: (input.page ?? null) as never,
        showingDraft: input.showingDraft,
        draft: ("draft" in input ? input.draft : null) as never,
        reported: ("reported" in input ? input.reported : null) as never,
      });
      expect({ shown: ported.shown ?? undefined, sections: ported.sections }).toEqual(core);
    }
  });

  it("offers resolve, revise and the draft as core does", () => {
    let checked = 0;
    for (const owner of [true, false]) {
      for (const mine of [true, false]) {
        for (const canRequestRevision of [true, false]) {
          for (const version of [3, 2]) {
            for (const currentVersion of [3]) {
              for (const resolvedAt of [null, "2026-12-30T10:00:00.000Z"]) {
                for (const revision of [
                  null,
                  { id: "rev-1", status: "pending", resultVersion: null },
                  { id: "rev-1", status: "ready", resultVersion: null },
                  { id: "rev-1", status: "published", resultVersion: 4 },
                  { id: "rev-1", status: "failed", resultVersion: null },
                  { id: "rev-1", status: "cancelled", resultVersion: null },
                ]) {
                  const page = { owner, version, currentVersion, canRequestRevision };
                  const comment = {
                    version,
                    mine,
                    resolvedAt,
                    revision,
                    section: "Revenue",
                    sectionOccurrence: 1,
                    body: "x",
                  };
                  const flat = {
                    version,
                    mine,
                    resolvedAt,
                    section: "Revenue",
                    sectionOccurrence: 1,
                    revisionStatus: revision?.status ?? null,
                    revisionId: revision?.id ?? null,
                  };
                  const ported = review.pageCommentActions(page, flat as never);
                  expect({ ...ported }).toEqual(coreActions(page as never, comment as never));
                  checked += 1;
                }
              }
            }
          }
        }
      }
    }
    expect(checked).toBe(192);
  });

  it("keeps a retried comment's id and trims as core does", () => {
    let next = 0;
    const newId = (): string => `id-${++next}`;
    for (const draft of [
      { version: 3, section: " Revenue ", body: "  check  ", sectionOccurrence: 1 },
      { version: 3, section: "Revenue", body: "", sectionOccurrence: undefined },
    ]) {
      const first = review.pageCommentSubmission(draft as never, null, newId);
      const { submissionId: _coreId, ...core } = coreSubmission(
        { ...draft, sectionOccurrence: draft.sectionOccurrence },
        undefined,
      );
      const { submissionId: _portId, ...ported } = first;
      expect(ported).toEqual(core);
      const again = review.pageCommentSubmission(draft as never, first, newId);
      expect(again).toBe(first);
      const changed = review.pageCommentSubmission(
        { ...draft, body: `${draft.body}!` } as never,
        first,
        newId,
      );
      expect(changed.submissionId).not.toBe(first.submissionId);
      expect(changed.body).toBe(`${draft.body}!`.trim());
    }
  });

  it("names sections and where a comment goes as core does", () => {
    for (const sections of [
      [],
      [{ section: "Revenue" }],
      [
        { section: "Revenue", sectionOccurrence: 0 },
        { section: "Revenue", sectionOccurrence: 2 },
        { section: "Costs" },
      ],
    ]) {
      expect(review.pageSectionChoices(sections as never).map((choice) => ({ ...choice }))).toEqual(
        coreChoices(sections as never),
      );
      for (const selection of [
        undefined,
        { anchor: { section: "Revenue", sectionOccurrence: 2 }, text: "100" },
      ]) {
        for (const anchor of [undefined, { section: "Costs" }]) {
          const core = coreTarget(selection as never, anchor as never);
          const ported = review.pageCommentTarget((selection ?? null) as never, anchor as never);
          expect({
            anchor: ported.anchor,
            prefix: ported.prefix,
            maxLength: ported.maxLength,
          }).toEqual(core);
        }
      }
      // The draft state a comment composer renders (chat-ui usePageComment).
      const choices = review.pageSectionChoices(sections as never);
      const selection = { anchor: { section: "Revenue" }, text: "100" };
      const picked = choices[0];
      const state = review.pageCommentDraftState({
        sectionValue: picked ? picked.value : "",
        sectionName: "Typed",
        body: " note ",
        sections: sections as never,
        selection,
      });
      const target = coreTarget(
        selection,
        choices.length ? coreChoices(sections as never)[0]!.anchor : { section: "Typed" },
      );
      expect(state.choices.map((choice) => ({ ...choice }))).toEqual(
        choices.map((c) => ({ ...c })),
      );
      expect(state.anchor).toEqual(target.anchor);
      expect(state.prefix).toBe(target.prefix);
      expect(state.maxLength).toBe(target.maxLength);
      expect(state.ready).toBe(true);
      expect(
        review.pageCommentDraftState({
          sectionValue: "",
          sectionName: " ",
          body: "note",
          sections: [],
          selection: null,
        }).ready,
      ).toBe(false);
    }
  });

  it("quotes citations and links pages as core does", () => {
    for (const text of ["Revenue\n100", "a\r\nb\rc", "x\u2028y\u2029z", ""]) {
      expect(review.quotePageContent(text)).toBe(coreQuote(text));
    }
    for (const page of [
      { id: "page-1", title: "Weekly dashboard" },
      { id: "p/2", title: "A [bracket] \\ title\nnext" },
    ]) {
      expect(review.pageLink(page)).toBe(corePageLink(page));
      expect(review.pageLink(page, "https://example.com/p/x")).toBe(
        corePageLink(page, "https://example.com/p/x"),
      );
    }
    const citations = [
      {
        page: { id: "page-1", title: "Weekly dashboard" },
        anchor: { section: "Revenue", sectionOccurrence: 1 },
        text: "100",
      },
      {
        page: { id: "page-2", title: "Other" },
        anchor: { section: "Costs" },
        text: "",
        comment: " see this ",
      },
      {
        page: { id: "page-2", title: "Other" },
        anchor: { section: "Costs" },
        text: "9",
        comment: "   ",
      },
    ];
    for (const pageId of [undefined, "page-1"]) {
      expect(review.pageCitationText(citations as never, pageId)).toBe(
        coreCitationText(citations as never, pageId),
      );
    }
    expect(citations.map((citation) => review.citationKey(citation as never))).toEqual(
      citations.map((citation) => coreCitationKey(citation as never)),
    );
  });
});

describe("page list bridge port", () => {
  function answers() {
    const out: Json[] = [];
    return {
      out,
      answer: (message: object): void => {
        out.push(message as Json);
      },
    };
  }

  it("answers reads and armed writes exactly as core does", async () => {
    const calls: Json[] = [];
    const read = async (input: Json): Promise<Json> => {
      calls.push({ read: input });
      return { name: "Tasks", records: [] };
    };
    const write = async (input: Json): Promise<Json> => {
      calls.push({ write: input });
      if (input.change.kind === "delete") throw new Error("nope");
      return { record: { id: "record-2" } };
    };
    const coreCalls: Json[] = [];
    const core = createPageLists({
      read: async (input) => {
        coreCalls.push({ read: input });
        return { name: "Tasks", records: [] };
      },
      write: async (input) => {
        coreCalls.push({ write: input });
        if (input.change.kind === "delete") throw new Error("nope");
        return { record: { id: "record-2" } };
      },
    });
    const port = new lists.PageLists(
      read as never,
      write as never,
      (err: object): string => ((err as Error).message ?? "failed") || "failed",
    );
    const coreAnswers = answers(core);
    const portAnswers = answers(port);
    const messages: object[] = [
      { type: "rakazo-page:list", id: "r1", source: "tasks", read: {} },
      { type: "rakazo-page:list", id: "r2", source: "tasks", read: { cursor: "older" } },
      // A write before any tap is answered with a failure and never reaches the server.
      {
        type: "rakazo-page:list",
        id: "w0",
        source: "tasks",
        change: { kind: "update", recordId: "record-1", values: { title: "New" } },
      },
      {
        type: "rakazo-page:list",
        id: "w1",
        source: "tasks",
        change: { kind: "create", clientNonce: "nonce-123456", values: { title: "New" } },
      },
      {
        type: "rakazo-page:list",
        id: "w2",
        source: "tasks",
        change: { kind: "delete", recordId: "record-1" },
      },
      {
        type: "rakazo-page:list",
        id: "w3",
        source: "tasks",
        change: { kind: "restore", recordId: "record-1" },
      },
      { type: "rakazo-page:list", id: "bad", source: "", read: {} },
      { type: "rakazo-page:list", id: "bad", source: "tasks", read: { cursor: "" } },
      { type: "rakazo-page:list", id: "bad", source: "tasks", read: { extra: 1 } },
      {
        type: "rakazo-page:list",
        id: "bad",
        source: "tasks",
        change: { kind: "update", recordId: "r", values: {}, extra: true },
      },
      {
        type: "rakazo-page:list",
        id: "bad",
        source: "tasks",
        change: { kind: "create", clientNonce: "short", values: {} },
      },
      {
        type: "rakazo-page:list",
        id: "bad",
        source: "tasks",
        change: { kind: "update", recordId: "r", values: { "": 1 } },
      },
      {
        type: "rakazo-page:list",
        id: "bad",
        source: "tasks",
        change: { kind: "drop", recordId: "r" },
      },
      { type: "rakazo-page:list", id: "", source: "tasks", read: {} },
      { type: "rakazo-page:other", id: "x", source: "tasks", read: {} },
      "text",
      null,
    ];
    for (const message of messages) {
      for (const acted of [false, true]) {
        expect(port.receive(message as never, acted, portAnswers.answer)).toBe(
          core.receive(message, acted, coreAnswers.answer),
        );
      }
    }
    await flush();
    expect(portAnswers.out).toEqual(coreAnswers.out);
    expect(calls).toEqual(coreCalls);
    // Every answer the bridge sent is the contract's list-answer shape.
    for (const answer of portAnswers.out) {
      expect(answer.type).toBe("rakazo-page:list-answer");
      expect(typeof answer.ok).toBe("boolean");
    }
    // An earlier tapped read arms writes, so both of the failing delete's answers are its error.
    expect(portAnswers.out.filter((answer) => answer.ok === false)).toEqual([
      { type: "rakazo-page:list-answer", id: "w2", ok: false, error: "nope" },
      { type: "rakazo-page:list-answer", id: "w2", ok: false, error: "nope" },
    ]);
  });
});

describe("page list bridge write gate", () => {
  it("sends no write before a tap on the page, as core does", async () => {
    const writes: Json[] = [];
    const read = async (): Promise<Json> => ({ name: "Tasks", records: [] });
    const write = async (input: Json): Promise<Json> => {
      writes.push(input);
      return { record: null };
    };
    const port = new lists.PageLists(read as never, write as never, (): string => "failed");
    const core = createPageLists({ read, write });
    const portAnswers: Json[] = [];
    const coreAnswers: Json[] = [];
    const change = {
      type: "rakazo-page:list",
      id: "w1",
      source: "tasks",
      change: { kind: "delete", recordId: "record-1" },
    };
    expect(port.receive(change as never, false, (m) => portAnswers.push(m as Json))).toBe(true);
    expect(core.receive(change, false, (m) => coreAnswers.push(m as Json))).toBe(true);
    expect(port.receive(change as never, true, (m) => portAnswers.push(m as Json))).toBe(true);
    expect(core.receive(change, true, (m) => coreAnswers.push(m as Json))).toBe(true);
    await flush();
    // Core and the port each sent the one write the tap allowed.
    expect(writes).toEqual([
      { sourceId: "tasks", change: change.change },
      { sourceId: "tasks", change: change.change },
    ]);
    expect(portAnswers).toEqual(coreAnswers);
    expect(portAnswers.map((a) => a.ok)).toEqual([false, true]);
  });
});

describe("page tap window and document builder", () => {
  it("arms one action for a second after a tap that did not move", () => {
    const tap = new rules.PageTapTracker();
    expect(tap.consume(1_000)).toBe(false);
    tap.down(10, 10);
    expect(tap.tapped()).toBe(false);
    tap.move(10, 40);
    tap.up(10, 10, 900);
    expect(tap.allowed(900)).toBe(false);
    tap.down(10, 10);
    tap.up(14, 18, 1_000);
    expect(tap.consume(1_500)).toBe(true);
    expect(tap.consume(1_501)).toBe(false);
    tap.down(10, 10);
    tap.up(40, 10, 2_000);
    expect(tap.consume(2_000)).toBe(false);
    tap.down(10, 10);
    tap.up(10, 10, 2_400);
    expect(tap.consume(3_400)).toBe(true);
    tap.down(10, 10);
    tap.up(10, 10, 5_000);
    expect(tap.consume(6_001)).toBe(false);
    expect(tap.tapped()).toBe(true);
    tap.reset();
    expect(tap.tapped()).toBe(false);
  });

  it("builds the document core builds for the same page", () => {
    const page = {
      ...summary,
      spaceWide: false,
      chatPinned: false,
      version: 3,
      code: '<p onclick="x()">Hi</p>',
      images: { logo: "image-1" },
      abilities: ["ask"],
      ownerName: "Ada",
      ownerImage: null,
      shareUrl: null,
      sharing: null,
      readerState: { tab: "</script><script>alert(1)</script>" },
    };
    expect(PageSummarySchema.safeParse(summary).success).toBe(true);
    for (const theme of ["light", "dark"]) {
      for (const flags of [
        { reply: false, ask: false, runRoutine: false, live: false, lists: false, review: false },
        { reply: true, ask: true, runRoutine: true, live: true, lists: true, review: true },
      ]) {
        const shared = {
          runtime: "window.RakazoPage={mount(){}};",
          theme,
          errorTitle: "This page couldn't be shown.",
          lang: "en",
          ...flags,
        };
        const core = withSandboxedArtifactCsp(
          pageViewerDocument({
            ...shared,
            code: page.code,
            images: page.images,
            state: page.readerState,
            commentLabel: flags.review ? "Comment" : undefined,
            touch: true,
          }),
        );
        const ported = document.buildPageViewerDocument({
          ...shared,
          code: page.code,
          images: page.images,
          readerState: page.readerState,
          commentLabel: flags.review ? "Comment" : undefined,
        });
        expect(ported).toBe(core);
        // The untrusted state and source stay data: nothing closes the boot script early.
        expect(ported).not.toContain("</script><script>alert(1)</script>");
        expect(ported).toContain("\\u003c/script>");
        expect(ported).toContain(
          "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:; media-src data: blob:; font-src data:; form-action 'none'; base-uri 'none'",
        );
      }
    }
  });
});

describe("page decoders", () => {
  it("read the contract's own shapes and refuse what they would not produce", () => {
    const list = decoder.decodePageList({ items: [summary], nextCursor: null });
    expect(list?.items[0]?.title).toBe("Weekly dashboard");
    expect(decoder.decodePageSummary({ ...summary, visibility: "public" })?.visibility).toBe(
      "public",
    );
    for (const bad of [
      { ...summary, id: "" },
      { ...summary, botId: 5 },
      { ...summary, pinned: "yes" },
      { ...summary, icon: 5 },
    ]) {
      expect(decoder.decodePageSummary(bad as never)).toBeNull();
    }
    expect(decoder.decodePageList({ items: "x", nextCursor: null })).toBeNull();
    expect(decoder.decodePageList({ items: [], nextCursor: 5 })).toBeNull();
    const detail = decoder.decodePageDetail({
      ...summary,
      version: 3,
      code: "<p>x</p>",
      images: { logo: "image-1" },
      owner: { name: "Ada", image: null },
      shareUrl: null,
      sharing: { spaceAccess: null, hasSpaceMembers: true, lists: ["Tasks"], editable: true },
    });
    expect(detail?.sharing?.lists).toEqual(["Tasks"]);
    expect(decoder.decodePageDetail({ ...summary, version: 3, code: "x" })).toBeNull();
    const reviewPage = decoder.decodePageReview({
      id: "page-1",
      title: "T",
      code: "c",
      images: {},
      currentVersion: 3,
      version: 2,
      owner: true,
      canRequestRevision: false,
    });
    expect(reviewPage?.version).toBe(2);
    const comment = decoder.decodePageComment({
      id: "c1",
      version: 3,
      section: "Revenue",
      sectionOccurrence: 2,
      body: "b",
      author: null,
      mine: true,
      createdAt: "2026-12-28T12:00:00.000Z",
      resolvedAt: null,
      revision: { id: "rev-1", status: "ready", resultVersion: null },
    });
    expect(comment).toMatchObject({
      sectionOccurrence: 2,
      author: null,
      revisionId: "rev-1",
      revisionStatus: "ready",
    });
    expect(decoder.decodePageGrant({ id: "g1", email: "a@example.com" })?.access).toBe("view");
    const pin = decoder.decodeSidebarPin({
      id: "pin-1",
      pageId: "page-1",
      collectionId: null,
      position: 0,
      createdAt: "2026-12-29T08:00:00.000Z",
      page: {
        id: "page-1",
        title: "Weekly dashboard",
        icon: null,
        iconColor: null,
        botId: null,
        groupId: null,
      },
      collection: null,
    });
    expect(pin).toMatchObject({ pinId: "pin-1", pageId: "page-1", pageTitle: "Weekly dashboard" });
  });
});

describe("page sharing labels", () => {
  it("names the three sharing states and nothing for a private page", () => {
    for (const visibility of ["people", "link", "private"] as const)
      for (const space of [true, false]) {
        expect(rules.pageSharingLabel(visibility, space)).toBe(
          pageSharingLabel(visibility, space) ?? "",
        );
      }
    expect(
      rules
        .sortPagesPinnedFirst([
          { ...summary, id: "b", pinned: false, updatedAt: "2026-12-30T08:00:00.000Z" },
          { ...summary, id: "c", pinned: true, updatedAt: "2026-12-01T08:00:00.000Z" },
          { ...summary, id: "a", pinned: false, updatedAt: "2026-12-31T08:00:00.000Z" },
        ])
        .map((page) => page.id),
    ).toEqual(["c", "a", "b"]);
  });
});

describe("server-driven source refresh", () => {
  it("matches core across early ticks, failures, concurrent manual refresh, and foreground changes", () => {
    let now = 1_000;
    const feed = new source.PageSourceFeed();
    const core = createPageSourceFeed(() => now);
    const check = (elapsed: number) => {
      now += elapsed;
      for (const hidden of [false, true]) {
        for (const seconds of [15, 60, 7_200]) {
          expect(feed.acts(seconds, hidden, now)).toBe(core.acts(seconds, hidden));
        }
      }
    };
    for (const error of [
      undefined,
      "failed",
      "rate_limited",
      "forbidden",
      "not_connected",
      undefined,
    ]) {
      const current = core.begin(true);
      const seq = feed.begin(true, now);
      check(8_000_000);
      expect(feed.finish(seq, error)).toBe(current());
      core.end(error);
      check(0);
      const tick = feed.begin(false, now);
      const currentTick = core.begin(false);
      const manual = feed.begin(true, now);
      core.begin(true);
      expect(feed.finish(tick, "forbidden")).toBe(currentTick());
      core.cancel();
      feed.finish(manual, error);
      core.end(error);
      for (const delta of [13_499, 1, 13_500, 27_000, 54_000, 7_000_000]) check(delta);
    }
    for (const code of [
      "PAGE_SOURCE_NOT_CONNECTED",
      "PAGE_SOURCE_FORBIDDEN",
      "PAGE_SOURCE_RATE_LIMITED",
      "PAGE_SOURCE_TOO_LARGE",
      "unexpected",
    ]) {
      expect(source.pageSourceErrorOf(code)).toBe(pageSourceErrorOf(code));
    }
  });
});

it("matches page replies for a missing card, the newest durable card, and a user-chosen reply", () => {
  const page = { id: "page-1", title: "Totals [new]" };
  const blocks = [{ kind: "page" as const, pageId: page.id, title: page.title, version: 1 }];
  const messages = ["earlier", "latest", "pending:1"].map((id) => ({ id, blocks }));
  for (const snapshot of [[], messages]) {
    for (const chosen of [undefined, "manual"]) {
      expect(review.pageReply("Please check", snapshot as never, page, chosen)).toEqual(
        corePageReply("Please check", snapshot, page, chosen),
      );
    }
  }
});

it("matches mobile for tap distance, expiration and chat precedence", () => {
  const start = { x: 2, y: 1 };
  for (const delta of [0, 9, 10, 11, 90]) {
    const mobile = mobilePages.pageTapStart({ pageX: 2, pageY: 1 }, { pageX: 2 + delta, pageY: 1 });
    expect(rules.pageTapStart(start, { x: 2 + delta, y: 1 }) === null).toBe(mobile === null);
  }
  for (const now of [499, 500, 1499, 1500, 1501, 2000]) {
    expect(rules.pageActionAllowed(500, now)).toBe(mobilePages.pageActionAllowed(500, now));
  }
  for (const botId of [null, "bot-1"])
    for (const groupId of [null, "group-1"]) {
      const target = mobilePages.pageChat({ botId, groupId });
      expect(rules.pageChatTarget({ ...summary, botId, groupId } as never)?.threadKey).toEqual(
        target?.threadKey,
      );
    }
});
