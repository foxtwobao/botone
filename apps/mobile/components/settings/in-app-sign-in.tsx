import { useLingui } from "@lingui/react/macro";
import { useEffect, useRef, useState } from "react";
import type { TurboModule } from "react-native";
import { Modal, Text, TurboModuleRegistry, View } from "react-native";
import { SafeAreaView } from "react-native-safe-area-context";
import type { InAppSignIn } from "../../lib/auth/sso";
import { useMobileTokens } from "../../lib/native/native";
import { NativeActionButton } from "../native/native-action-button";

type Session = {
  WebView: typeof import("react-native-webview").WebView;
  proxyUrl: string;
  providerOrigin: string;
  resolve: (url: string | null) => void;
  reject: (error: Error) => void;
};

interface Networking extends TurboModule {
  clearCookies(callback: (cleared: boolean) => void): void;
}

export function useInAppSignIn(apiBase: string) {
  const { t } = useLingui();
  const tokens = useMobileTokens();
  const [session, setSession] = useState<Session | null>(null);
  const pending = useRef<Session | null>(null);
  const activeServer = useRef<string | null>(null);
  useEffect(() => {
    activeServer.current = apiBase;
    setSession(null);
    return () => {
      activeServer.current = null;
      pending.current?.resolve(null);
      pending.current = null;
    };
  }, [apiBase]);

  const open: InAppSignIn = async (proxyUrl, providerOrigin) => {
    if (new URL(proxyUrl).protocol !== "https:") throw new Error(t`Could not continue`);
    const { WebView } = await import("react-native-webview");
    if (activeServer.current !== apiBase) return null;
    return new Promise<string | null>((resolve, reject) => {
      pending.current = { WebView, proxyUrl, providerOrigin, resolve, reject };
      setSession(pending.current);
    }).finally(() => {
      // Android's incognito WebView clears the app cookie jar on entry only.
      TurboModuleRegistry.get<Networking>("Networking")?.clearCookies(() => {});
    });
  };
  if (!session) return { open, dialog: null };

  const { WebView, proxyUrl, providerOrigin } = session;
  const serverOrigin = new URL(proxyUrl).origin;
  function finish(result: string | null | Error) {
    if (!session || pending.current !== session) return;
    pending.current = null;
    setSession(null);
    if (result instanceof Error) session.reject(result);
    else session.resolve(result);
  }
  const cancel = () => finish(null);
  const fail = () => finish(new Error(t`Could not continue`));
  function navigate(url: string, topFrame: boolean) {
    if (url.startsWith("rakazo://")) {
      if (topFrame) finish(url);
      return false;
    }
    try {
      const target = new URL(url);
      if (
        target.protocol === "https:" &&
        (target.origin === serverOrigin || target.origin === providerOrigin)
      )
        return true;
    } catch {
      // The URL may contain credentials. Never include it in an error.
    }
    if (topFrame) fail();
    return false;
  }
  const dialog = (
    <Modal onRequestClose={cancel} animationType="slide">
      <SafeAreaView style={{ flex: 1, backgroundColor: tokens.background }}>
        <View style={{ flexDirection: "row", alignItems: "center", paddingHorizontal: 16 }}>
          <Text numberOfLines={1} style={{ flex: 1, color: tokens.foreground }}>
            {new URL(providerOrigin).host}
          </Text>
          <NativeActionButton label={t`Cancel`} prominence="quiet" onPress={cancel} />
        </View>
        <WebView
          source={{ uri: proxyUrl }}
          // WebView hands unlisted schemes to Android before the navigation handler sees them.
          originWhitelist={["*"]}
          onShouldStartLoadWithRequest={({ url, isTopFrame }) =>
            navigate(url, isTopFrame !== false)
          }
          onError={({ nativeEvent }) => {
            // On a slow JS thread Android may try loading the callback before the handler runs.
            if (nativeEvent.url.startsWith("rakazo://")) finish(nativeEvent.url);
            else fail();
          }}
          onHttpError={fail}
          onRenderProcessGone={fail}
          allowFileAccess={false}
          allowFileAccessFromFileURLs={false}
          allowUniversalAccessFromFileURLs={false}
          mixedContentMode="never"
          thirdPartyCookiesEnabled={false}
          incognito
          setSupportMultipleWindows={false}
          startInLoadingState
        />
      </SafeAreaView>
    </Modal>
  );
  return { open, dialog };
}
