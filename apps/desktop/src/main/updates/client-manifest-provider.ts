import { readFile } from "node:fs/promises";
import path from "node:path";
import { clientUpdateManifest } from "@rakazo/contracts/client-update-manifest";
import type { AppUpdater, UpdateInfo } from "electron-updater";
import { Provider } from "electron-updater";
import type { ProviderRuntimeOptions } from "electron-updater/out/providers/Provider.js";

type DesktopPlatform = "macos" | "windows";

export function readDesktopUpdate(
  manifest: unknown,
  platform: DesktopPlatform,
  installedVersion: string,
): UpdateInfo & { botoneSignature?: string } {
  const entry =
    platform === "macos"
      ? clientUpdateManifest.pick({ macos: true }).parse(manifest).macos
      : clientUpdateManifest.pick({ windows: true }).parse(manifest).windows;
  if (!entry) {
    return { version: installedVersion, files: [], path: "", sha512: "", releaseDate: "" };
  }
  const { url, sha512, size, version } = entry;
  return {
    version,
    files: [{ url, sha512, size }],
    path: url,
    sha512,
    releaseDate: "",
    ...("botoneSignature" in entry && typeof entry.botoneSignature === "string"
      ? { botoneSignature: entry.botoneSignature }
      : {}),
  };
}

/** Keep Electron's install flow and source the current platform entry from the shared manifest. */
export async function configureClientManifestFeed(
  updater: AppUpdater,
  appPath: string,
  platform: NodeJS.Platform,
  fetchManifest: (url: string, signal: AbortSignal) => Promise<Response>,
) {
  if (platform !== "darwin" && platform !== "win32") return;
  const { clientUpdateManifestUrl } = JSON.parse(
    await readFile(path.join(appPath, "package.json"), "utf8"),
  ) as { clientUpdateManifestUrl?: unknown };
  if (typeof clientUpdateManifestUrl !== "string") return;
  const url = clientUpdateManifestUrl;
  const key = platform === "darwin" ? "macos" : "windows";
  class ClientManifestProvider extends Provider<UpdateInfo> {
    constructor(_options: unknown, _updater: AppUpdater, runtimeOptions: ProviderRuntimeOptions) {
      super(runtimeOptions);
    }

    async getLatestVersion() {
      const response = await fetchManifest(url, AbortSignal.timeout(15_000));
      if (!response.ok && response.status !== 404) {
        throw new Error(`Could not check for updates (HTTP ${response.status}).`);
      }
      const manifest: unknown = response.status === 404 ? {} : await response.json();
      return readDesktopUpdate(manifest, key, updater.currentVersion.format());
    }

    resolveFiles(info: UpdateInfo) {
      return info.files.map((file) => ({ url: new URL(file.url), info: file }));
    }
  }

  updater.setFeedURL({ provider: "custom", updateProvider: ClientManifestProvider });
  updater.disableDifferentialDownload = true;
}
