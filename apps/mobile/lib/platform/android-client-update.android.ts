import { t } from "@lingui/core/macro";
import type { AndroidClientUpdate } from "@rakazo/contracts/client-update-manifest";
import {
  clientUpdateManifest,
  fetchClientUpdateManifest,
} from "@rakazo/contracts/client-update-manifest";
import { bestEffort } from "@rakazo/logging/best-effort";
import * as Application from "expo-application";
import Constants from "expo-constants";
import { Directory, File, Paths } from "expo-file-system";
import { requireOptionalNativeModule } from "expo-modules-core";
import { Alert, AppState, ToastAndroid } from "react-native";

const UPDATE_CHECK_INTERVAL = 60 * 60_000;
const UPDATE_CHECK_TIMEOUT = 10_000;
const UPDATE_DOWNLOAD_TIMEOUT = 5 * 60_000;

const androidManifest = clientUpdateManifest.pick({ android: true });

type Installer = {
  checkPermission(): Promise<boolean>;
  install(versionCode: number, size: number, sha256: string): Promise<void>;
};

async function install(update: AndroidClientUpdate, installer: Installer) {
  const directory = new Directory(Paths.cache, "client-updates");
  directory.create({ idempotent: true });
  const file = new File(directory, "update.apk");
  ToastAndroid.show(t`Downloading update…`, ToastAndroid.SHORT);
  try {
    if (file.exists) file.delete();
    await File.createDownloadTask(update.url, file, {
      signal: AbortSignal.timeout(UPDATE_DOWNLOAD_TIMEOUT),
    }).downloadAsync();
    await installer.install(update.versionCode, update.size, update.sha256);
  } catch (error) {
    if (file.exists) file.delete();
    throw error;
  }
}

export function watchAndroidClientUpdates(): () => void {
  const url = Constants.expoConfig?.extra?.androidUpdateUrl;
  if (typeof url !== "string") return () => {};
  const configuredFallback = Constants.expoConfig?.extra?.androidUpdateFallbackUrl;
  const fallbackUrl = typeof configuredFallback === "string" ? configuredFallback : undefined;
  const installer = requireOptionalNativeModule<Installer>("RakazoClientUpdate");
  const installed = Number(Application.nativeBuildVersion);
  if (!installer || !Number.isSafeInteger(installed) || installed <= 0) return () => {};

  const previousDownload = new File(Paths.cache, "client-updates", "update.apk");
  void bestEffort(
    "remove cached Android update",
    Promise.resolve().then(() => {
      if (previousDownload.exists) previousDownload.delete();
    }),
  );

  let closed = false;
  let busy = false;
  let lastCheck = 0;
  let lastOffered = 0;
  const check = async () => {
    if (
      busy ||
      AppState.currentState !== "active" ||
      Date.now() - lastCheck < UPDATE_CHECK_INTERVAL
    )
      return;
    lastCheck = Date.now();
    const manifest = await fetchClientUpdateManifest(
      (source) => fetch(source, { signal: AbortSignal.timeout(UPDATE_CHECK_TIMEOUT) }),
      url,
      fallbackUrl,
    );
    const { android: update } = androidManifest.parse(manifest);
    if (
      !update ||
      closed ||
      AppState.currentState !== "active" ||
      update.versionCode <= Math.max(installed, lastOffered)
    )
      return;

    const apply = () => {
      if (busy || closed) return;
      busy = true;
      void bestEffort(
        "install Android update",
        installer
          .checkPermission()
          .then((allowed) => {
            if (allowed) return install(update, installer);
            lastOffered = 0;
            lastCheck = 0;
          })
          .catch((error) => {
            Alert.alert(t`Could not install the update`, undefined, [
              { text: t`Later`, style: "cancel" },
              { text: t`Retry`, onPress: apply },
            ]);
            throw error;
          })
          .finally(() => {
            busy = false;
          }),
      );
    };
    lastOffered = update.versionCode;
    Alert.alert(t`Update available`, undefined, [
      { text: t`Later`, style: "cancel" },
      { text: t`Update`, onPress: apply },
    ]);
  };

  void bestEffort("check Android update", check());
  const subscription = AppState.addEventListener("change", (state) => {
    if (state === "active") void bestEffort("check Android update", check());
  });
  return () => {
    closed = true;
    subscription.remove();
  };
}
