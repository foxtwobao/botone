import { readFileSync, writeFileSync } from "node:fs";
import { pathToFileURL } from "node:url";
import release from "../../botone-release.json" with { type: "json" };

export const mobileVersion = JSON.parse(
  readFileSync(new URL("../../apps/mobile/app.json", import.meta.url), "utf8"),
).expo.version;

export const clientUpdateUrl =
  "https://raw.gitcode.com/foxtwobao/botone/raw/main/latest.json?preview=0";
export const clientUpdateFallbackUrl =
  "https://api.gitcode.com/api/v5/repos/foxtwobao/botone/raw/latest.json?ref=main";

export function desktopReleaseVersion(value) {
  if (
    !/^(0|[1-9]\d{0,4})\.(0|[1-9]\d{0,4})\.(0|[1-9]\d{0,4})$/.test(value) ||
    value.split(".").some((part) => Number(part) > 65535)
  ) {
    throw new Error("The desktop release needs a stable major.minor.patch version.");
  }
  return value;
}

export const releaseVersion = desktopReleaseVersion(release.version);

export function androidVersionCode(version) {
  const parts = String(version).split(".");
  if (parts.length !== 3 || parts.some((part) => !/^(0|[1-9]\d*)$/.test(part))) {
    throw new Error("The mobile release needs a stable major.minor.patch version.");
  }
  const [major, minor, patch] = parts.map(Number);
  const code = major * 1_000_000 + minor * 1_000 + patch;
  if (minor >= 1000 || patch >= 1000 || code < 1 || code > 2_100_000_000) {
    throw new Error("Version exceeds the Android build number range.");
  }
  return code;
}

// Lazy so a pre-release app.json version cannot break unrelated desktop or tag imports.
export function mobileAndroidVersionCode() {
  return androidVersionCode(mobileVersion);
}

const [major, minor, patch] = releaseVersion.split(".").map(Number);
export const androidBuildNumber = major * 1000000 + minor * 1000 + patch;
if (minor >= 1000 || patch >= 1000 || androidBuildNumber < 1 || androidBuildNumber > 2100000000) {
  throw new Error("Version exceeds the Android build number range.");
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [platform, path, code, name] = process.argv.slice(2);
  if (platform === "android") {
    if (Number(code) !== mobileAndroidVersionCode() || name !== mobileVersion) {
      throw new Error("Built APK version differs from the configured mobile release.");
    }
  }
  const metadata = {
    version: platform === "android" ? mobileVersion : releaseVersion,
    ...(platform === "android" ? { versionCode: mobileAndroidVersionCode() } : {}),
  };
  writeFileSync(path, `${JSON.stringify(metadata)}\n`);
}
