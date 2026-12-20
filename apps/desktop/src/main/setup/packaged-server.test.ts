import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { resolvePackagedStartupTarget } from "./packaged-startup.js";
import { RAKAZO_CLOUD_URL } from "./setup-config.js";
import { readSetup, setupFilePath } from "./setup-store.js";

describe("startup target", () => {
  const defaultUrl = "https://app.example.com/";
  const envUrl = "http://127.0.0.1:4321";
  const packaged = { kind: "app", url: "https://app.example.com", source: "default" };
  const fixed = { ...packaged, source: "fixed" };
  const saved = { mode: "existing", serverUrl: "https://rakazo.example.com" } as const;
  let dir: string;
  function write(defaultServerUrl: unknown, startAtDefaultServer = false) {
    writeFileSync(
      path.join(dir, "package.json"),
      JSON.stringify({ defaultServerUrl, startAtDefaultServer }),
    );
  }
  const resolve = (input: Parameters<typeof resolvePackagedStartupTarget>[2] = {}) =>
    resolvePackagedStartupTarget(dir, dir, input);
  beforeEach(() => {
    dir = mkdtempSync(path.join(tmpdir(), "packaged-default-"));
  });
  afterEach(() => rmSync(dir, { recursive: true, force: true }));

  it("opens a packaged default on first launch and preserves explicit choices", async () => {
    write(defaultUrl);
    expect(await resolve()).toEqual(packaged);
    expect(await resolve({ saved })).toMatchObject({ source: "saved" });
    expect(await resolve({ saved, envUrl })).toMatchObject({ source: "env" });
    expect(await resolve({ forceSetup: true })).toEqual({ kind: "setup" });
  });

  it.each(["", "ftp://example.com", "https://user:secret@example.com", "http://example.com", 123])(
    "opens setup for an invalid packaged default instead of another server (%s)",
    async (url) => {
      write(url);
      expect(await resolve()).toEqual({ kind: "setup" });
    },
  );

  it("reads the packaged default from the app's package.json", async () => {
    write(defaultUrl, true);
    expect(await resolve()).toEqual(fixed);
    expect(await resolve({ saved })).toEqual(fixed);
    expect(await resolve({ saved, envUrl })).toMatchObject({ source: "env" });
    expect(await resolve({ saved, envUrl, forceSetup: true })).toEqual({ kind: "setup" });
  });

  it("re-runs setup for an unreadable saved file before any packaged default", async () => {
    expect(await resolve()).toEqual({ kind: "app", url: RAKAZO_CLOUD_URL, source: "cloud" });
    write(defaultUrl);
    writeFileSync(setupFilePath(dir), "{ not json");
    expect(await resolve({ saved: await readSetup(dir) })).toEqual({ kind: "setup" });
    expect(await resolve({ saved })).toMatchObject({ source: "saved" });
    expect(await resolve({ envUrl })).toMatchObject({ source: "env" });
  });

  it("starts at the packaged release server before an unreadable saved file", async () => {
    write(defaultUrl, true);
    writeFileSync(setupFilePath(dir), "{ not json");
    expect(await resolve({ saved: await readSetup(dir) })).toEqual(fixed);
  });

  it("rejects an insecure fixed server even when the address is allowed for local setup", async () => {
    write(envUrl, true);
    await expect(resolve({ saved })).rejects.toThrow(/HTTPS/);
  });
});
