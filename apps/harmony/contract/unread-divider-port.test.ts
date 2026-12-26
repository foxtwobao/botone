// Differential check for the unread divider port. unread-divider.ets decides where the "New" line
// sits exactly as core's unreadDividerMessageId does: the cases core's own test pins, then a sweep
// over every read position, loaded-page shape and author, so drift goes red here and not only on a
// device. The port is the .ets source loaded as erasable TS, the trick the other harmony port
// tests use.
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import * as core from "@rakazo/core";
import { afterAll, describe, expect, it } from "vitest";
import type * as unreadDividerPort from "../entry/src/main/ets/thread/unread-divider.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
// A directory of this run's own: two runs (another worktree, another worker) must not read each
// other's copy of the port.
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-unread-divider-port-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));
writeFileSync(
  path.join(outDir, "unread-divider.ts"),
  readFileSync(path.join(appRoot, "entry/src/main/ets/thread/unread-divider.ets"), "utf8")
    .replace(/from '\.\/([a-z-]+)'/g, "from './$1.ts'")
    .replace(/Record<string, Object>/g, "Record<string, object>"),
);
const port = (await import(
  pathToFileURL(path.join(outDir, "unread-divider.ts")).href
)) as typeof unreadDividerPort;

type Candidate = {
  id: string;
  role: string;
  seq?: number;
  author?: unknown;
  blocks?: Record<string, unknown>[];
};
type Messages = Parameters<typeof core.unreadDividerMessageId>[0];

/** The port's answer, which must be core's. */
function divider(
  messages: Candidate[],
  readUpToSeq: number | null,
  olderCursor: number | null,
  meId?: string,
) {
  const expected = core.unreadDividerMessageId(
    messages as Messages,
    readUpToSeq,
    olderCursor,
    meId,
  );
  const actual = port.unreadDividerMessageId(
    messages as Parameters<typeof port.unreadDividerMessageId>[0],
    readUpToSeq,
    olderCursor,
    meId,
  );
  expect(actual).toBe(expected);
  return expected;
}

const thread: Candidate[] = [
  { id: "m0", role: "bot", seq: 0 },
  { id: "m1", role: "user", seq: 1 },
  { id: "m2", role: "user", seq: 2 },
  { id: "m3", role: "bot", seq: 3 },
  { id: "m4", role: "bot", seq: 4 },
];
const receipt = {
  kind: "bot_message_received",
  fromBotId: "bot-reviewer",
  fromBotName: "Reviewer",
  text: "The review is finished.",
};
const sent = {
  id: "sent",
  role: "bot",
  seq: 0,
  blocks: [
    {
      kind: "bot_message_sent",
      toBotId: receipt.fromBotId,
      toBotName: receipt.fromBotName,
      text: "The draft has been filed.",
    },
  ],
};
const quiet = { id: "quiet", role: "user", seq: 1, blocks: [receipt] };
const unread = { id: "unread", role: "user", seq: 2, blocks: [{ ...receipt, markUnread: true }] };

describe("unreadDividerMessageId port", () => {
  it("sits above the first bot message after the read cursor, skipping the user's own", () => {
    expect(divider(thread, 0, null)).toBe("m3");
    expect(divider(thread, 3, null)).toBe("m4");
  });

  it("shows nothing when nothing was unread or only the user wrote since", () => {
    expect(divider(thread, null, null)).toBeNull();
    expect(divider(thread, 4, null)).toBeNull();
    expect(divider(thread.slice(0, 3), 0, null)).toBeNull();
  });

  it("starts at a peer receipt explicitly saved unread, skipping quiet receipts", () => {
    expect(divider([sent, quiet, unread], 0, null)).toBe("unread");
    expect(divider([sent, quiet], 0, null)).toBeNull();
  });

  it("starts at another member's message in a shared chat, never the viewer's own", () => {
    const shared: Candidate[] = [
      { id: "m0", role: "bot", seq: 0 },
      { id: "m1", role: "user", seq: 1, author: { id: "user-b", name: "Bea" } },
      { id: "m2", role: "user", seq: 2, author: { id: "user-a", name: "Ada" } },
      { id: "m3", role: "bot", seq: 3 },
    ];
    expect(divider(shared, 0, null, "user-a")).toBe("m1");
    expect(divider(shared, 0, null, "user-b")).toBe("m2");
    expect(divider(shared, 1, null, "user-b")).toBe("m2");
    expect(divider(shared, 1, null, "user-a")).toBe("m3");
  });

  it("shows nothing above the start of a chat never read", () => {
    expect(divider(thread, -1, null)).toBeNull();
    expect(divider(thread.slice(1), -1, null)).toBe("m3");
  });

  it("ignores rows without a seq, such as live progress", () => {
    expect(divider([{ id: "progress:run", role: "bot" }, ...thread], 2, null)).toBe("m3");
  });

  it("waits while an unloaded older page could hold the first unread message", () => {
    const latestPage = thread.slice(3);
    expect(divider(latestPage, 0, 3)).toBeNull();
    expect(divider(latestPage, 2, 3)).toBe("m3");
    expect(divider(latestPage, 2, null)).toBeNull();
  });

  it("marks a saved unread update after quiet traffic pushed the read position off the page", () => {
    const latestPage: Candidate[] = [
      { id: "quiet", role: "bot", seq: 80, blocks: [sent.blocks![0]] },
      { id: "unread", role: "user", seq: 81, blocks: [unread.blocks![0]] },
    ];
    expect(divider(latestPage, 1, 80)).toBe("unread");
  });

  it("places the divider above an unread bot reply ahead of the saved unread update", () => {
    const latestPage: Candidate[] = [
      { id: "reply", role: "bot", seq: 80, blocks: [{ kind: "text", text: "I filed it." }] },
      { id: "unread", role: "user", seq: 81, blocks: [unread.blocks![0]] },
    ];
    expect(divider(latestPage, 1, 80)).toBe("reply");
  });

  it("doesn't wait when the loaded page starts with a hidden message right after the cursor", () => {
    expect(divider([{ id: "m51", role: "bot", seq: 51 }], 49, 50)).toBe("m51");
  });

  it("reads an incomplete author as none, so only a saved receipt starts the divider", () => {
    const incomplete = [
      null,
      { id: "" },
      { id: "user-b" },
      { id: "user-b", name: 7 },
      { id: 7, name: "Bea" },
      { id: "user-b\u0000", name: "Bea" },
    ];
    for (const author of incomplete) {
      const message: Candidate = { id: "m1", role: "user", seq: 1, author, blocks: [] };
      expect(divider([{ id: "m0", role: "bot", seq: 0 }, message], 0, null, "user-a")).toBeNull();
      expect(
        divider(
          [
            { id: "m0", role: "bot", seq: 0 },
            { ...message, blocks: [unread.blocks![0]] },
          ],
          0,
          null,
          "user-a",
        ),
      ).toBe("m1");
    }
  });

  it("agrees with core on every read position, loaded page and viewer", () => {
    const shared: Candidate[] = [
      { id: "m0", role: "bot", seq: 0 },
      { id: "m1", role: "user", seq: 1, author: { id: "user-b", name: "Bea" } },
      { id: "m2", role: "user", seq: 2, author: { id: "user-a", name: "Ada" } },
      { id: "m3", role: "bot", seq: 3 },
      { id: "m4", role: "user", seq: 4, blocks: [receipt] },
      { id: "m5", role: "user", seq: 5, blocks: [{ ...receipt, markUnread: true }] },
      { id: "m6", role: "system", seq: 6 },
      { id: "progress:run", role: "bot" },
    ];
    const transcripts = [
      thread,
      shared,
      thread.slice(3),
      [sent, quiet, unread],
      shared.slice(2, 6),
    ];
    let shown = 0;
    for (const messages of transcripts) {
      for (let read = -1; read <= 8; read += 1) {
        for (let older = -1; older <= 8; older += 1) {
          for (const meId of [undefined, "", "user-a", "user-b"]) {
            if (divider(messages, read, older === -1 ? null : older, meId) !== null) shown += 1;
          }
        }
      }
    }
    // A sweep that asked nothing would pass the same way.
    expect(shown).toBeGreaterThan(100);
  });
});
