import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { afterAll, describe, expect, it } from "vitest";
import type * as headersPort from "../entry/src/main/ets/features/models/connection/header-rows.ets";
import type * as searchPort from "../entry/src/main/ets/features/models/connection/model-search.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const sourceDir = path.join(appRoot, "entry/src/main/ets/features/models/connection");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-model-headers-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));
writeFileSync(
  path.join(outDir, "secret-mask.ts"),
  readFileSync(path.join(sourceDir, "secret-mask.ets"), "utf8"),
);
writeFileSync(
  path.join(outDir, "header-rows.ts"),
  readFileSync(path.join(sourceDir, "header-rows.ets"), "utf8").replace(
    "from './secret-mask'",
    "from './secret-mask.ts'",
  ),
);
writeFileSync(
  path.join(outDir, "model-search.ts"),
  readFileSync(path.join(sourceDir, "model-search.ets"), "utf8"),
);
const headers = (await import(
  pathToFileURL(path.join(outDir, "header-rows.ts")).href
)) as typeof headersPort;
const search = (await import(
  pathToFileURL(path.join(outDir, "model-search.ts")).href
)) as typeof searchPort;

describe("Harmony model header editing", () => {
  it("shows saved names as masked placeholders while omitting untouched secrets", () => {
    const rows = headers.visibleHeaderRows(null, ["X-Workspace", "X-Region"], true);
    expect(rows).toEqual([
      { name: "X-Workspace", value: "" },
      { name: "X-Region", value: "" },
    ]);
    expect(headers.savedHeaderPlaceholder(rows[0], ["X-Workspace"], true)).toBe(true);
    expect(headers.modelHeadersInput(null)).toBeNull();
  });

  it("serializes valid edits and refuses reserved, duplicate or blank rows", () => {
    expect(headers.modelHeadersInput([{ name: " X-Workspace ", value: "secret" }])).toEqual({
      "X-Workspace": "secret",
    });
    expect(headers.validHeaderRows([{ name: "Authorization", value: "secret" }])).toBe(false);
    expect(
      headers.validHeaderRows([
        { name: "X-Test", value: "one" },
        { name: " x-test ", value: "two" },
      ]),
    ).toBe(false);
    expect(() => headers.modelHeadersInput([{ name: "X-Test", value: "" }])).toThrow(
      "Invalid custom headers",
    );
  });

  it("masks submitted header values and uses fallback for unsafe short echoes", () => {
    expect(
      headers.sanitizeConnectionError("rejected workspace-secret", "Could not connect", "", [
        { name: "X-Workspace", value: "workspace-secret" },
      ]),
    ).toBe("rejected •••");
    expect(
      headers.sanitizeConnectionError("rejected tiny", "Could not connect", "", [
        { name: "X-Workspace", value: "tiny" },
      ]),
    ).toBe("Could not connect");
  });
});

describe("Harmony compatible model search", () => {
  it("matches labels and ids with all query terms, without mutating the source order", () => {
    const rows = ["model-a", "model-b", "model-c"];
    const labels = { "model-a": "Fast Vision", "model-b": "Fast Text" };
    expect(search.filterCompatibleModels(rows, labels, "fast vision")).toEqual(["model-a"]);
    expect(search.filterCompatibleModels(rows, labels, "MODEL-B")).toEqual(["model-b"]);
    expect(search.filterCompatibleModels(rows, labels, "missing")).toEqual([]);
    expect(rows).toEqual(["model-a", "model-b", "model-c"]);
  });
});
