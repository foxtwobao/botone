import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import {
  extendImageMark as upstreamExtend,
  imageMarkupMessage as upstreamMessage,
} from "@rakazo/contracts";
import { truncatePlainText, withSandboxedArtifactCsp as upstreamCsp } from "@rakazo/core";
import { afterAll, describe, expect, it } from "vitest";
import type * as rulesPort from "../entry/src/main/ets/features/artifacts/artifact-rules.ets";
import type * as markupPort from "../entry/src/main/ets/features/artifacts/image-markup-model.ets";
import type * as sandboxPort from "../entry/src/main/ets/features/web/sandboxed-html/sandbox.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-artifacts-port-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));

async function loadPort<T>(name: string, ...imports: string[]): Promise<T> {
  for (const each of [name, ...imports]) {
    const file = path.join(outDir, `${each}.ts`);
    mkdirSync(path.dirname(file), { recursive: true });
    writeFileSync(
      file,
      readFileSync(path.join(appRoot, `entry/src/main/ets/${each}.ets`), "utf8")
        .replace(/from '(\.[^']*?)'/g, "from '$1.ts'")
        .replace(/Record<string, Object>/g, "Record<string, object>"),
    );
  }
  return (await import(pathToFileURL(path.join(outDir, `${name}.ts`)).href)) as T;
}

const rules = await loadPort<typeof rulesPort>(
  "features/artifacts/artifact-rules",
  "thread/attachments",
);
const markup = await loadPort<typeof markupPort>("features/artifacts/image-markup-model");
const sandbox = await loadPort<typeof sandboxPort>("features/web/sandboxed-html/sandbox");

function artifact(id: string, over: Record<string, unknown> = {}) {
  return {
    id,
    botId: "bot-1",
    groupId: null,
    runId: "run-1",
    name: `${id}.txt`,
    description: null,
    mimeType: "text/plain",
    size: 1,
    version: 1,
    createdAt: "2026-01-01T00:00:00.000Z",
    versionCount: 1,
    ...over,
  };
}

describe("Harmony artifact rules", () => {
  it("keeps exactly 100k characters and never splits a surrogate pair", () => {
    const exact = "a".repeat(100_000);
    expect(rules.artifactTextPreview(exact)).toBe(exact);
    expect(rules.artifactTextPreview("")).toBe("");
    for (const text of [`${exact}x`, `${"a".repeat(99_999)}😀x`, `${"a".repeat(100_000)}😀`]) {
      expect(rules.artifactTextPreview(text)).toBe(`${truncatePlainText(text, 100_000)}\n…`);
    }
  });

  it("combines query and bot filters without repeating the server's source filter", () => {
    const items = [
      artifact("a", { name: "José.md", description: "Pricing" }),
      artifact("b", { botId: "bot-2", name: "Notes.txt" }),
      artifact("c", { runId: null, name: "José.md" }),
    ];
    expect(rules.filterArtifacts(items, "JOSÉ", "bot-1").map((item) => item.id)).toEqual([
      "a",
      "c",
    ]);
    expect(rules.filterArtifacts(items, "", "bot-2").map((item) => item.id)).toEqual(["b"]);
    expect(rules.filterArtifacts(items, "", "").map((item) => item.id)).toEqual(["a", "b", "c"]);
  });

  it("selects exact and numbered versions and builds a deduplicated media gallery", () => {
    const versions = [artifact("v2", { version: 2 }), artifact("v1", { version: 1 })];
    expect(rules.selectedArtifactVersion(versions, "v1", 0)?.id).toBe("v1");
    expect(rules.selectedArtifactVersion(versions, "", 2)?.id).toBe("v2");
    expect(rules.selectedArtifactVersion(versions, "deleted", 9)?.id).toBe("v2");
    const media = [
      artifact("image", { mimeType: "image/png" }),
      artifact("text"),
      artifact("image", { mimeType: "image/png" }),
      artifact("video", { mimeType: "video/mp4" }),
    ];
    expect(rules.mediaArtifactGallery(media).map((item) => item.id)).toEqual(["image", "video"]);
    const generation = new rules.LatestGeneration();
    const first = generation.next();
    const second = generation.next();
    expect(generation.isCurrent(first)).toBe(false);
    expect(generation.isCurrent(second)).toBe(true);
  });

  it("matches markup geometry, notes and undo behavior", () => {
    const model = new markup.ImageMarkupModel();
    model.start(markup.imageMarkPointAt(-5, 200, 100, 100));
    model.extend([0.5, 0.5]);
    expect(model.finish(true)).toBe(true);
    expect(model.marks[0]).toEqual(
      upstreamExtend({ kind: "stroke", points: [[0, 1]] }, [0.5, 0.5]),
    );
    model.setTool("box");
    model.start([0.2, 0.2]);
    model.extend([0.21, 0.21]);
    expect(model.finish(true)).toBe(false);
    model.start([0.2, 0.2]);
    model.extend([0.8, 0.7]);
    expect(model.finish(true)).toBe(true);
    model.setTool("pin");
    model.start([0.4, 0.3]);
    expect(model.finish(true)).toBe(true);
    model.setNote(0, "  Move this  ");
    model.setNote(2, "Pin here");
    expect(model.message).toBe(upstreamMessage(["  Move this  ", "", "Pin here"]));
    expect(model.rpcMarks()).toEqual([
      {
        kind: "stroke",
        points: [
          [0, 1],
          [0.5, 0.5],
        ],
      },
      { kind: "box", from: [0.2, 0.2], to: [0.8, 0.7] },
      { kind: "pin", at: [0.4, 0.3] },
    ]);
    model.undo();
    expect(model.marks.map((mark) => mark.kind)).toEqual(["stroke", "box"]);
  });
});

describe("Harmony sandbox document rules", () => {
  it("matches the shared CSP wrapper for hostile HTML without putting it in script", () => {
    for (const html of [
      "<p>plain</p>",
      "  <!DOCTYPE html><p>doctype</p>",
      `<script>const x = "</script><script>alert('x')";</script>`,
      `<img src="x" onerror="alert(&quot;x&quot;)">`,
    ]) {
      expect(sandbox.withSandboxedArtifactCsp(html)).toBe(upstreamCsp(html));
    }
  });

  it("blocks network, local-file and unknown resource schemes but keeps inline data", () => {
    for (const url of [
      "https://example.com",
      "http://127.0.0.1/a",
      "file:///etc/passwd",
      "content://contacts",
      "/relative",
    ]) {
      expect(sandbox.shouldBlockSandboxResource(url)).toBe(true);
    }
    for (const url of ["about:blank", "data:image/png;base64,AA==", "blob:preview"]) {
      expect(sandbox.shouldBlockSandboxResource(url)).toBe(false);
    }
  });

  it("allows the host's initial document once, then rejects every navigation escape", () => {
    const gate = new sandbox.SandboxNavigationGate();
    const initial = "data:text/html,%3Ch1%3EPreview%3C/h1%3E";
    expect(gate.shouldAllowNavigation("about:blank")).toBe(true);
    expect(gate.shouldAllowNavigation(initial)).toBe(false);
    expect(gate.shouldAllowNavigation("https://example.com")).toBe(false);

    gate.beginInitialDocument();
    expect(gate.shouldAllowNavigation(initial)).toBe(true);
    gate.pageBegin(initial);
    for (const url of [
      initial,
      "data:text/html,<script>document.body.textContent='ESCAPED-replace'</script>",
      "data:text/html,<script>document.body.textContent='ESCAPED-href'</script>",
      "data:text/html,<script>document.body.textContent='ESCAPED-meta'</script>",
      "about:blank",
      "about:srcdoc",
      "https://example.com",
      "javascript:document.body.textContent='ESCAPED-javascript'",
    ]) {
      expect(gate.shouldAllowNavigation(url)).toBe(false);
    }
  });

  it("permits a host reload without reopening navigation after that document starts", () => {
    const gate = new sandbox.SandboxNavigationGate();
    gate.beginInitialDocument();
    expect(gate.shouldAllowNavigation("about:blank")).toBe(true);
    gate.pageBegin("about:blank");
    expect(gate.shouldAllowNavigation("data:text/html,ESCAPED")).toBe(false);
    gate.beginInitialDocument();
    expect(gate.shouldAllowNavigation("data:text/html,fresh")).toBe(true);
    gate.pageBegin("data:text/html,fresh");
    expect(gate.shouldAllowNavigation("data:text/html,ESCAPED")).toBe(false);
  });
});
