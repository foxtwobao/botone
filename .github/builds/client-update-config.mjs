import { writeFileSync } from "node:fs";
import { pathToFileURL } from "node:url";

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

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [platform, path, ...values] = process.argv.slice(2);
  const metadata =
    platform === "android"
      ? { versionCode: Number(values[0]) }
      : { version: desktopReleaseVersion(values[0]) };
  writeFileSync(path, `${JSON.stringify(metadata)}\n`);
}
