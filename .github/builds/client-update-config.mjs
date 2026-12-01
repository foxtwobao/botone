import { writeFileSync } from "node:fs";
import { pathToFileURL } from "node:url";
import release from "../../botone-release.json" with { type: "json" };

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
const [major, minor, patch] = releaseVersion.split(".").map(Number);
export const androidBuildNumber = major * 1000000 + minor * 1000 + patch;
if (minor >= 1000 || patch >= 1000 || androidBuildNumber < 1 || androidBuildNumber > 2100000000) {
  throw new Error("Version exceeds the Android build number range.");
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [platform, path, code, name] = process.argv.slice(2);
  if (platform === "android" && (Number(code) !== androidBuildNumber || name !== releaseVersion)) {
    throw new Error("Built APK version differs from the configured release.");
  }
  const metadata = {
    version: releaseVersion,
    ...(platform === "android" ? { versionCode: androidBuildNumber } : {}),
  };
  writeFileSync(path, `${JSON.stringify(metadata)}\n`);
}
