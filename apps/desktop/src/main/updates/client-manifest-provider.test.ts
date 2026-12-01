import { expect, it } from "vitest";
import { readDesktopUpdate } from "./client-manifest-provider.js";

it("reads the requested platform from the shared manifest and preserves the Windows signature", () => {
  const file = {
    url: "https://example.com/update.exe",
    size: 100,
    sha512: `${"a".repeat(86)}==`,
  };
  const botoneSignature = `${"b".repeat(86)}==`;
  const manifest = {
    android: { versionCode: 42, url: "https://example.com/update.apk" },
    macos: { ...file, version: "1.2.3", url: "https://example.com/update.zip" },
    windows: { ...file, version: "1.2.4", botoneSignature },
  };

  expect(readDesktopUpdate(manifest, "windows", "1.2.0")).toMatchObject({
    version: "1.2.4",
    files: [file],
    botoneSignature,
  });
});

it("returns the installed version when that platform has not published a feed entry", () => {
  expect(readDesktopUpdate({ android: { versionCode: 42 } }, "macos", "1.2.0")).toMatchObject({
    version: "1.2.0",
    files: [],
  });
});
