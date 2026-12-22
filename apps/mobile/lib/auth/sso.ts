import { t } from "@lingui/core/macro";
import { SIGNUP_SURFACE_HEADER } from "@rakazo/contracts";
import { Platform } from "react-native";
import { authHeaders, currentApiBase, fetchMobileJson } from "../api/api";
import { clearSpace } from "../api/api-server";
import {
  currentSessionGeneration,
  replaceSessionTokenIfCurrent,
  rotateSessionTokenIfCurrent,
  tokenFromAuthResponse,
} from "../api/session";
import { authErrorText, authResponseErrorText, sessionSaveErrorText } from "../api/user-error";
import { hasSignedInBefore } from "./returning-user";

let inFlight = false;

export type InAppSignIn = (proxyUrl: string, providerOrigin: string) => Promise<string | null>;

/** Better Auth Expo proxy transfers the state cookie into the native auth browser. */
export async function continueWithSso(
  action: "sign-in" | "link" | "reauthenticate" = "sign-in",
  provider = "oidc",
  openInApp?: InAppSignIn,
): Promise<boolean> {
  if (inFlight) return false;
  inFlight = true;
  try {
    const apiBase = currentApiBase();
    const generation = currentSessionGeneration();
    const requireCurrentSession = () => {
      if (apiBase !== currentApiBase() || generation !== currentSessionGeneration())
        throw new Error(t`Could not continue`);
    };
    if (openInApp && (Platform.OS !== "android" || action !== "sign-in" || provider !== "oidc"))
      throw new Error(t`Could not continue`);
    // Only a redirect carrying this attempt's marker can finish the embedded login.
    const attempt = openInApp ? (await import("expo-modules-core")).uuid.v4() : null;
    const destination = new URL(action === "sign-in" ? "rakazo://sign-in" : "rakazo://account");
    if (attempt) destination.searchParams.set("attempt", attempt);
    const callbackURL = destination.href;
    const headers = action === "sign-in" ? {} : await authHeaders();
    requireCurrentSession();
    const previous = action === "reauthenticate" ? await sessionUser(apiBase, headers) : undefined;
    // The token the server replaces is the one these requests carry; a second read could differ.
    const previousToken = headers.authorization?.slice("Bearer ".length) ?? "";
    // With no account signed in on this device yet (a new install or a deleted account), the
    // provider asks for the username and password instead of reusing its remembered sign-in.
    const promptLogin = action === "sign-in" && !(await hasSignedInBefore());
    if (action === "reauthenticate" && !previousToken) throw new Error(t`Could not continue`);
    requireCurrentSession();
    const { response, body, invalidJson } = await fetchMobileJson<{ url?: string; code?: string }>(
      `${apiBase}/api/auth/${action === "link" ? "link-social" : "sign-in/social"}`,
      {
        method: "POST",
        headers: {
          "content-type": "application/json",
          origin: "rakazo://",
          "x-skip-oauth-proxy": "true",
          [SIGNUP_SURFACE_HEADER]: Platform.OS,
          ...headers,
        },
        body: JSON.stringify({
          provider,
          callbackURL,
          errorCallbackURL: callbackURL,
          disableRedirect: true,
          ...(action === "reauthenticate" ? { additionalData: { reauthenticate: true } } : {}),
          ...(promptLogin ? { additionalData: { promptLogin: true } } : {}),
        }),
      },
      {},
    );
    if (!response.ok || !body.url || invalidJson)
      throw new Error(authResponseErrorText(response.status, body, invalidJson));
    const authorization = new URL(body.url);
    if (authorization.protocol !== "https:" || !authorization.searchParams.get("state"))
      throw new Error(t`Could not continue`);
    const params = new URLSearchParams({ authorizationURL: authorization.href });
    const stateCookie = response.headers
      .get("set-cookie")
      ?.match(/(?:^|,\s*)(?:__Secure-)?better-auth\.oauth_state=([^;,]*)/)?.[1];
    if (stateCookie) {
      try {
        params.set("oauthState", decodeURIComponent(stateCookie));
      } catch {
        throw new Error(t`Could not continue`);
      }
    }
    requireCurrentSession();
    const proxyUrl = `${apiBase}/api/auth/expo-authorization-proxy?${params}`;
    const returned = openInApp
      ? await openInApp(proxyUrl, authorization.origin)
      : await openSystemBrowser(proxyUrl, callbackURL);
    if (!returned) return false;
    const callback = new URL(returned);
    if (
      callback.protocol !== "rakazo:" ||
      callback.host !== destination.host ||
      callback.username ||
      callback.password ||
      (attempt && callback.searchParams.get("attempt") !== attempt) ||
      (callback.pathname && callback.pathname !== "/")
    )
      throw new Error(t`Could not continue`);
    if (callback.searchParams.has("error"))
      throw new Error(
        authErrorText({ code: callback.searchParams.get("error") }, t`Could not continue`),
      );
    requireCurrentSession();
    if (action === "link") return true;
    const cookie = callback.searchParams.get("cookie");
    const token = cookie
      ? tokenFromAuthResponse(new Response(null, { headers: { "set-cookie": cookie } }), null)
      : "";
    if (!token) throw new Error(t`Sign-in did not return a session`);
    const user = await sessionUser(apiBase, { authorization: `Bearer ${token}` });
    if (!user || (action === "reauthenticate" && (!previous || previous !== user)))
      throw new Error(t`Could not continue`);
    requireCurrentSession();
    try {
      if (action === "sign-in" && !(await clearSpace()))
        throw new Error(t`Could not save your sign-in on this device. Try again.`);
      // The same account keeps its unsent messages and their cache, like a password change.
      if (action === "reauthenticate")
        return await rotateSessionTokenIfCurrent(generation, previousToken, token);
      return await replaceSessionTokenIfCurrent(generation, token);
    } catch (error) {
      throw new Error(sessionSaveErrorText(error));
    }
  } finally {
    inFlight = false;
  }
}

async function openSystemBrowser(url: string, callbackURL: string) {
  const { openAuthSessionAsync } = await import("expo-web-browser").catch(() => {
    throw new Error(t`Could not continue`);
  });
  const result = await openAuthSessionAsync(url, callbackURL);
  return result.type === "success" ? result.url : null;
}

async function sessionUser(apiBase: string, headers: Record<string, string>): Promise<string> {
  const { response, body, invalidJson } = await fetchMobileJson<{ user?: { id?: string } }>(
    `${apiBase}/api/auth/get-session`,
    { headers: { origin: "rakazo://", ...headers } },
    {},
  );
  if (!response.ok || typeof body?.user?.id !== "string" || invalidJson)
    throw new Error(authResponseErrorText(response.status, body, invalidJson));
  return body.user.id;
}
