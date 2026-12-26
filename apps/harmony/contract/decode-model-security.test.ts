import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { pathToFileURL } from "node:url";
import { afterAll, describe, expect, it } from "vitest";
import type * as decodePort from "../entry/src/main/ets/contract/decode.ets";

const directory = mkdtempSync(path.join(tmpdir(), "harmony-model-decode-security-"));
afterAll(() => rmSync(directory, { force: true, recursive: true }));
const source = readFileSync(
  new URL("../entry/src/main/ets/contract/decode.ets", import.meta.url),
  "utf8",
);
writeFileSync(
  path.join(directory, "decode.ts"),
  source.replace(
    "import type { UploadLimits } from '../thread/attachments';",
    "interface UploadLimits { maxUploadSizeBytes?: number; maxAttachmentsPerMessage?: number }",
  ),
);
const decoder = (await import(
  pathToFileURL(path.join(directory, "decode.ts")).href
)) as typeof decodePort;

function entryWithSetupUrl(url: string): object {
  return {
    provider: "p",
    id: "m",
    label: "Model",
    signInSetup: { label: "Security settings", url },
  };
}

describe("Harmony model sign-in setup URLs", () => {
  it("accepts an HTTPS setup page", () => {
    expect(
      decoder.decodeModelCatalogEntry(entryWithSetupUrl("https://example.com/security")),
    ).toMatchObject({
      signInSetup: { label: "Security settings", url: "https://example.com/security" },
    });
  });

  it.each([
    "http://example.com/security",
    "javascript:alert(1)",
    "fake-provider://sign-in",
    "HTTPS://example.com/security",
    " https://example.com/security",
  ])("rejects a non-canonical or unsafe setup URL: %s", (url) => {
    expect(decoder.decodeModelCatalogEntry(entryWithSetupUrl(url))).toBeNull();
  });
});
