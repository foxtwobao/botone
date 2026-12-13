import { readFileSync } from "node:fs";
import path from "node:path";

export function readPackagedServer(appPath: string) {
  let parsed: { defaultServerUrl?: unknown; startAtDefaultServer?: unknown };
  try {
    parsed = JSON.parse(readFileSync(path.join(appPath, "package.json"), "utf8")) as typeof parsed;
  } catch {
    // No manifest where this build looks for one (a development or test run): nothing baked in.
    return { defaultServerUrl: undefined, startAtDefaultServer: false };
  }
  return {
    defaultServerUrl: parsed.defaultServerUrl,
    startAtDefaultServer: parsed.startAtDefaultServer === true,
  };
}
