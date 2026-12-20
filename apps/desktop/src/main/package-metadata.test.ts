import { readFileSync } from "node:fs";
import path from "node:path";
import { describe, expect, it } from "vitest";
import { desktopCatalogTags } from "./locale-catalogs.js";

const packageJson = JSON.parse(
  readFileSync(path.resolve(import.meta.dirname, "../../package.json"), "utf8"),
) as {
  productName?: string;
  build?: {
    productName?: string;
    protocols?: { name: string; schemes: string[] }[];
    mac?: {
      extendInfo?: Record<string, string | string[]>;
      extraResources?: { from: string; to: string }[];
    };
  };
};

describe("desktop package metadata", () => {
  it("keeps the persisted Electron identity while branding the installer", () => {
    // Electron initializes its profile and encryption identity before the main script.
    expect(packageJson.productName).toBe("Rakazo");
    expect(packageJson.build?.productName).toBe("BotONE");
  });

  it("registers the rakazo:// protocol scheme for packaged installers", () => {
    expect(packageJson.build?.protocols).toContainEqual({
      name: "Rakazo",
      schemes: ["rakazo"],
    });
  });

  it("ships the macOS server bundle's address only when a release build wrote one", () => {
    expect(packageJson.build?.mac?.extraResources).toContainEqual({
      from: "build/server-bundle.json",
      to: "server-bundle.json",
    });
  });

  it("lets macOS match every desktop language even when only some have permission prompts", () => {
    const info = packageJson.build?.mac?.extendInfo;
    expect(info?.CFBundleDevelopmentRegion).toBe("en");
    expect(info?.CFBundleLocalizations).toEqual(
      expect.arrayContaining([
        "en",
        ...desktopCatalogTags.map((tag) =>
          tag === "zh-CN" ? "zh-Hans" : tag === "zh-TW" ? "zh-Hant" : tag,
        ),
      ]),
    );
  });

  it.each(["es", "pl"])("ships a %s version of every macOS permission prompt", (locale) => {
    const strings = readFileSync(
      path.resolve(import.meta.dirname, `../../assets/${locale}.lproj/InfoPlist.strings`),
      "utf8",
    );
    const prompts = Object.keys(packageJson.build?.mac?.extendInfo ?? {}).filter((key) =>
      key.endsWith("UsageDescription"),
    );
    expect(prompts.length).toBeGreaterThan(0);
    for (const key of prompts) expect(strings, key).toMatch(new RegExp(`^"${key}" = ".+";$`, "m"));
    expect(packageJson.build?.mac?.extraResources).toContainEqual({
      from: `assets/${locale}.lproj`,
      to: `${locale}.lproj`,
    });
  });
});
