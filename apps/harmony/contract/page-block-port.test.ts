// The thread's `page` block renders as a page card: its id, version and title reach the renderer
// as the contract sends them, and anything else stays the placeholder it always was.
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { MessageBlock } from "@rakazo/contracts";
import { afterAll, describe, expect, it } from "vitest";
import type * as blockViewPort from "../entry/src/main/ets/thread/block-view.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-page-block-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));
for (const each of ["block-view", "choice-answer", "approval-view"]) {
  writeFileSync(
    path.join(outDir, `${each}.ts`),
    readFileSync(path.join(appRoot, `entry/src/main/ets/thread/${each}.ets`), "utf8")
      .replace(/from '\.\/([a-z-]+)'/g, "from './$1.ts'")
      .replace(/Record<string, Object>/g, "Record<string, object>"),
  );
}
const view = (await import(
  pathToFileURL(path.join(outDir, "block-view.ts")).href
)) as typeof blockViewPort;

const pageBlock = { kind: "page", pageId: "page-1", version: 2, title: "Weekly dashboard" };

describe("thread page block", () => {
  it("is a contract block and renders as a page card", () => {
    expect(MessageBlock.safeParse(pageBlock).success).toBe(true);
    const rendered = view.blockView(pageBlock as never);
    expect(rendered.tier).toBe("full");
    expect(rendered.kind).toBe("page");
    expect(rendered.page).toEqual({ pageId: "page-1", version: 2, title: "Weekly dashboard" });
    expect(rendered.title).toBe("Weekly dashboard");
    expect(view.isQuietView(rendered)).toBe(false);
  });

  it("falls back to the placeholder for a block it cannot show", () => {
    for (const block of [
      { kind: "page", pageId: "page-1", version: 0, title: "x" },
      { kind: "page", pageId: "page-1", version: 1.2, title: "x" },
      { kind: "page", pageId: "page-1", version: 1, title: "x".repeat(201) },
      { kind: "page", pageId: "page-1", version: 2 },
      { kind: "page", version: 2, title: "x" },
      { kind: "page", pageId: "page-1", version: "2", title: "x" },
    ]) {
      expect(MessageBlock.safeParse(block).success).toBe(false);
      const rendered = view.blockView(block as never);
      expect(rendered.tier).toBe("placeholder");
      expect(rendered.page).toBeUndefined();
    }
  });

  it("leaves the other block kinds as they were", () => {
    expect(view.blockView({ kind: "text", text: "hi" }).tier).toBe("full");
    expect(view.blockView({ kind: "chart", text: "x" }).tier).toBe("placeholder");
    expect(view.blockView({ kind: "app", text: "x" }).tier).toBe("placeholder");
    expect(view.blockView({ kind: "unknown_kind", text: "x" }).tier).toBe("placeholder");
    expect(view.blockView({ ...pageBlock, extra: true }).page?.pageId).toBe("page-1");
  });
});
