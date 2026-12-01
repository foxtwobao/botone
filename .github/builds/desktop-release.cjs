// biome-ignore-all lint/suspicious/noUndeclaredEnvVars: CI packaging runs directly, outside Turbo.
const { build, version } = require("../../apps/desktop/package.json");
const { releaseIdentifier, releaseServer } = require("./release-config.mjs");

const {
  clientUpdateFallbackUrl,
  clientUpdateUrl,
  desktopReleaseVersion,
} = require("./client-update-config.mjs");
const platform = process.env.BOTONE_UPDATE_PLATFORM;
const windowsVerification =
  platform === "windows"
    ? [
        {
          from: "../../.github/builds/gitcode/windows-update-public.pem",
          to: "windows-update-public.pem",
        },
      ]
    : [];

module.exports = {
  ...build,
  productName: "BotONE",
  appId: releaseIdentifier(process.env.BOTONE_DESKTOP_APP_ID),
  extraMetadata: {
    ...build.extraMetadata,
    name: "botone",
    version: desktopReleaseVersion(process.env.BOTONE_RELEASE_VERSION || version),
    productName: "BotONE",
    defaultServerUrl: releaseServer(process.env.EXPO_PUBLIC_API_URL),
    startAtDefaultServer: true,
    ...(platform
      ? {
          clientUpdateManifestUrl: clientUpdateUrl,
          clientUpdateManifestFallbackUrl: clientUpdateFallbackUrl,
        }
      : {}),
  },
  // Independent downloads must never inherit the upstream automatic update channel.
  publish: platform ? { provider: "generic", url: clientUpdateUrl } : null,
  extraResources: [...build.extraResources, ...windowsVerification],
  forceCodeSigning: true,
  mac: {
    ...build.mac,
    hardenedRuntime: true,
    notarize: true,
    // These clients connect to the configured server; no upstream server bundle is shipped.
    extraResources: build.mac.extraResources.filter((item) => item.to !== "server-bundle.json"),
  },
};
